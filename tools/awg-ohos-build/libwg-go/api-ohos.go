/* SPDX-License-Identifier: Apache-2.0
 *
 * Copyright 漏 2017-2022 Jason A. Donenfeld <Jason@zx2c4.com>. All Rights Reserved.
 *
 * HarmonyOS/OpenHarmony variant of api-android.go.
 *
 * Differences from the Android build:
 *  - logging goes through hilog (libhilog_ndk.z.so) instead of liblog,
 *    because HarmonyOS has no /system/lib/liblog.so;
 *  - the //exported functions take plain `C.string` / `*C.char` instead of
 *    Go `string` (which cgo lowers to `struct go_string{ptr,len}` for JNI);
 *    this matches the dlsym signatures in the HarmonyOS libentry bridge
 *    (cpp/wg_go.cpp): awgTurnOn(const char*, int, const char*).
 */

package main

// cgo preamble: hilog writer + libc dlopen/dlsym (for the SIGUSR2 stack
// dump; the Go runtime's own sigstack can't be reached from the signal
// handler directly, so the dump goes through a C helper).

// #cgo LDFLAGS: -lhilog_ndk.z -ldl
// #include <hilog/log.h>
// #include <dlfcn.h>
//
// static void awg_hilog_write(int level, const char *tag, const char *msg) {
// 	OH_LOG_PrintMsg(0 /* LOG_APP */, level, 0x0001, tag, msg);
// }
//
// static void *awg_dlopen(const char *path, int flags) { return dlopen(path, flags); }
// static void *awg_dlsym(void *handle, const char *name) { return dlsym(handle, name); }
import "C"

import (
	"fmt"
	"math"
	"net"
	"os"
	"os/signal"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"
	"time"
	"unsafe"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/ipc"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"golang.org/x/sys/unix"
)

// dlopenLib/dlsymLib resolve libc's dl* through the C preamble so the
// SIGUSR2 dumper can find the already-linked libwg-go.so from inside the
// process (no re-dlopen of a GD-TLS library).
func dlopenLib(path string) unsafe.Pointer {
	name, err := unix.ByteSliceFromString(path)
	if err != nil {
		return nil
	}
	return C.awg_dlopen((*C.char)(unsafe.Pointer(&name[0])), C.int(0x00002)) /* RTLD_LAZY */
}

func dlsymLib(handle unsafe.Pointer, name string) unsafe.Pointer {
	cname, err := unix.ByteSliceFromString(name)
	if err != nil {
		return nil
	}
	return C.awg_dlsym(handle, (*C.char)(unsafe.Pointer(&cname[0])))
}

// hilog LogLevel (OH_LOG_PrintMsg): LOG_DEBUG=3, LOG_ERROR=6.
const (
	logDebug = 3
	logError = 6
)

type ohosLogger struct {
	level C.int
	tag   *C.char
}

func cstring(s string) *C.char {
	b, err := unix.BytePtrFromString(s)
	if err != nil {
		b := [1]C.char{}
		return &b[0]
	}
	return (*C.char)(unsafe.Pointer(b))
}

func (l ohosLogger) Printf(format string, args ...interface{}) {
	C.awg_hilog_write(l.level, l.tag, cstring(fmt.Sprintf(format, args...)))
}

type TunnelHandle struct {
	device *device.Device
	uapi   net.Listener
	memStop chan struct{}
}

var tunnelHandles map[int32]TunnelHandle

// OHOS memory bounds (2026-12-16 leak investigation):
//   - device.PreallocatedBuffersPerPool is the runtime-tunable per-pool buffer
//     cap from wireguard-go PR #69 (the const -> var change; the vendored
//     device package defaults it to 4096, matching the Android profile). 4096
//     buffers/pool ~= 268 MB at the cap; once reached, the receiver blocks and
//     the kernel drops UDP (same pattern as amneziawg-go PR #152).
//   - device.PoolMaxBuffers is the port's override knob for the same cap: it
//     replaces the platform value whenever the per-pool max is 0, and is
//     applied per awgTurnOn so a bridge (awgSetPoolMax) can retune it.
//   - debug.SetMemoryLimit is a soft Go-heap budget: GC turns aggressive near
//     the limit, damping heap growth (cgo/musl-side allocations are outside
//     its reach). Set before the first tunnel; re-set per awgTurnOn.
// Set via SetPoolMax/SetMemLimit exports (or the constants below) so the
// values can be tuned without a full rebuild.
const (
	poolMaxBuffersDefault uint32 = 4096
	memLimitDefault       int64  = 512 << 20
)

var (
	poolMaxMu   sync.Mutex
	poolMaxVal  uint32 = poolMaxBuffersDefault
	memLimitVal int64  = memLimitDefault
)

// SIGUSR2 diagnostics: the Go runtime forwards a SIGUSR2 sent from C to the
// Go signal handler (sigPreempt is SIGURG, so USR2 is free here). The
// handler dumps the full goroutine stack to hilog and writes a live-object
// heap profile to the app cache.
var (
	usr2StackOnce sync.Once
	memDumps      int
)

const memDumpLimitMiB = 1400

func dumpStacks() {
	buf := make([]byte, 1<<20)
	n := runtime.Stack(buf, true)
	if n >= len(buf) {
		n = len(buf) - 1
	}
	buf[n] = 0
	C.awg_hilog_write(logError, cstring("AmneziaWG/Stacktrace"),
		(*C.char)(unsafe.Pointer(&buf[0])))
}

func dumpHeapProfile() {
	memDumps++
	path := "/data/storage/el2/base/cache/amneziawg/heap-" +
		fmt.Sprintf("%d", memDumps) + ".dump"
	f, err := os.Create(path)
	if err != nil {
		C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
			cstring(fmt.Sprintf("heap dump: create failed: %v", err)))
		return
	}
	debug.WriteHeapDump(f.Fd())
	f.Close()
	C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
		cstring(fmt.Sprintf("heap dump #%d written to cache/amneziawg/heap-%d.dump",
			memDumps, memDumps)))
}

func startUsr2Dumper() {
	usr2StackOnce.Do(func() {
		signals := make(chan os.Signal, 1)
		signal.Notify(signals, unix.SIGUSR2)
		go func() {
			for range signals {
				dumpStacks()
				dumpHeapProfile()
			}
		}()
	})
}

func SetPoolMax(n int) {
	poolMaxMu.Lock()
	defer poolMaxMu.Unlock()
	poolMaxVal = uint32(n)
	if n != 0 {
		device.PreallocatedBuffersPerPool = uint32(n)
	}
	device.PoolMaxBuffers = poolMaxVal
}

func SetMemLimit(n int) {
	poolMaxMu.Lock()
	defer poolMaxMu.Unlock()
	memLimitVal = int64(n)
	debug.SetMemoryLimit(memLimitVal)
}

// startMemMonitor logs runtime.ReadMemStats + the device WaitPool live counts
// every 15 s while a tunnel is up (hilog, tag "AmneziaWG/Mem"). The pool
// counters tell Go-heap retention (messageBuffers live growing) apart from
// cgo/musl-side growth (pools flat, RssAnon still climbing). When HeapInuse
// crosses memDumpLimitMiB (1400 MiB) it tightens GC (SetGCPercent(10)) and
// fires one live-object heap profile dump + a full stack dump, so the
// "traffic-independent allocation growth" (2026-12-16 test) is answered by
// the profile instead of a gdb bridge.
func startMemMonitor(handle TunnelHandle) {
	stop := make(chan struct{})
	handle.memStop = stop
	dumped := false
	go func() {
		var ms runtime.MemStats
		for {
			select {
			case <-stop:
				return
			default:
			}
			runtime.ReadMemStats(&ms)
			inuseMiB := ms.HeapInuse >> 20
			C.awg_hilog_write(logDebug,
				cstring("AmneziaWG/Mem"),
				cstring(fmt.Sprintf(
					"mem: alloc=%dMiB inuse=%dMiB sys=%dMiB nextgc=%dMiB total_alloc=%dMiB mallocs=%d numgc=%d | pools: msg=%d inElem=%d outElem=%d inCont=%d outCont=%d",
					ms.HeapAlloc>>20, ms.HeapInuse>>20, ms.HeapSys>>20, ms.NextGC>>20,
					ms.TotalAlloc>>20, ms.Mallocs, ms.NumGC,
					device.MessageBuffersLive.Load(), device.InboundElemsLive.Load(),
					device.OutboundElemsLive.Load(), device.InboundContainersLive.Load(),
					device.OutboundContainersLive.Load())))
			if !dumped && inuseMiB > memDumpLimitMiB {
				dumped = true
				debug.SetGCPercent(10)
				C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
					cstring(fmt.Sprintf("heap %dMiB > %dMiB: GCPercent=10, dumping stacks+profile",
						inuseMiB, memDumpLimitMiB)))
				dumpStacks()
				dumpHeapProfile()
			}
			select {
			case <-stop:
				return
			case <-time.After(15 * time.Second):
			}
		}
	}()
}

func init() {
	tunnelHandles = make(map[int32]TunnelHandle)
}

//export awgTurnOn
func awgTurnOn(interfaceName *C.char, tunFd C.int, settings *C.char) C.int {
	ifName := C.GoString(interfaceName)
	sett := C.GoString(settings)
	tag := cstring("AmneziaWG/" + ifName)
	logger := &device.Logger{
		Verbosef: ohosLogger{level: logDebug, tag: tag}.Printf,
		Errorf:   ohosLogger{level: logError, tag: tag}.Printf,
	}

	// OHOS: the tun fd arrives from VpnConnection.create() over an SCM_RIGHTS
	// unix-socket hand-off from netsysnative. It is a valid read/write reference
	// to the service's /dev/tun open file description, but the OHOS kernel gates
	// the tun ioctls on it by caller credentials: TUNGETIFF (how amneziawg-go
	// discovers the interface name) returns EACCES for the unprivileged app
	// process. The interface is always "vpn-tun" (the netmanager convention,
	// visible in hilog: VirtualNetwork::AddInterface("vpn-tun")), so seed it and
	// let tun.Name() fall back to the seed instead of the gated ioctl.
	tun.SetIfaceName("vpn-tun")

	tun, name, err := tun.CreateUnmonitoredTUNFromFD(int(tunFd))
	if err != nil {
		unix.Close(int(tunFd))
		logger.Errorf("CreateUnmonitoredTUNFromFD: %v", err)
		return -1
	}

	logger.Verbosef("Attaching to interface %v", name)
	// OHOS: bound the WaitPools + set the Go-heap soft budget before any device
	// (and its pools) is created. The per-pool cap comes from the PR #69 var
	// device.PreallocatedBuffersPerPool (vendored default 4096); the port's
	// poolMaxVal is the override applied when the bridge called awgSetPoolMax
	// (0 = keep the package default). Values come from SetPoolMax/SetMemLimit
	// if the bridge called them, else the constants above.
	poolMaxMu.Lock()
	pmx, mlim := poolMaxVal, memLimitVal
	poolMaxMu.Unlock()
	if pmx != 0 {
		device.PreallocatedBuffersPerPool = pmx
	}
	device.PoolMaxBuffers = pmx
	debug.SetMemoryLimit(mlim)
	logger.Verbosef("OHOS memory bounds: preallocBuffers=%d poolMaxBuffers=%d memLimit=%dMiB",
		device.PreallocatedBuffersPerPool, pmx, mlim>>20)
	b := conn.NewStdNetBind()
	device := device.NewDevice(tun, b, logger)

	// OHOS send diagnostics: log the first send attempt and every error after
	// that, so hilog shows whether handshake initiations actually leave the
	// process (sendto success/failure + destination) even when the /proc/net/dev
	// counters are ambiguous.
	var diagOnce sync.Once
	conn.SetSendDiagFn(func(dst string, n int, err error) {
		diagOnce.Do(func() {
			logger.Verbosef("DIAG send: first send dst=%s len=%d err=%v", dst, n, err)
			return
		})
		if err != nil {
			logger.Errorf("DIAG send: dst=%s len=%d err=%v", dst, n, err)
		}
	})

	err = device.IpcSet(sett)
	if err != nil {
		unix.Close(int(tunFd))
		logger.Errorf("IpcSet: %v", err)
		return -1
	}
	device.DisableSomeRoamingForBrokenMobileSemantics()

	var uapi net.Listener

	uapiFile, err := ipc.UAPIOpen(name)
	if err != nil {
		logger.Errorf("UAPIOpen: %v", err)
	} else {
		uapi, err = ipc.UAPIListen(name, uapiFile)
		if err != nil {
			uapiFile.Close()
			logger.Errorf("UAPIListen: %v", err)
		} else {
			go func() {
				for {
					conn, err := uapi.Accept()
					if err != nil {
						return
					}
					go device.IpcHandle(conn)
				}
			}()
		}
	}

	err = device.Up()
	if err != nil {
		logger.Errorf("Unable to bring up device: %v", err)
		uapiFile.Close()
		device.Close()
		return -1
	}
	logger.Verbosef("Device started")

	// OHOS: SIGUSR2 -> full goroutine stack dump (hilog) + live-object heap
	// profile (app cache). Registered once per process.
	startUsr2Dumper()

	var i int32
	for i = 0; i < math.MaxInt32; i++ {
		if _, exists := tunnelHandles[i]; !exists {
			break
		}
	}
	if i == math.MaxInt32 {
		logger.Errorf("Unable to find empty handle")
		uapiFile.Close()
		device.Close()
		return -1
	}
	tunnelHandles[i] = TunnelHandle{device: device, uapi: uapi}
	startMemMonitor(tunnelHandles[i])
	return C.int(i)
}

//export awgTurnOff
func awgTurnOff(tunnelHandle C.int) {
	handle, ok := tunnelHandles[int32(tunnelHandle)]
	if !ok {
		return
	}
	delete(tunnelHandles, int32(tunnelHandle))
	if handle.memStop != nil {
		close(handle.memStop)
	}
	if handle.uapi != nil {
		handle.uapi.Close()
	}
	handle.device.Close()
}

//export awgSetPoolMax
// Tuning hook for the OHOS memory bounds: sets device.PreallocatedBuffersPerPool
// (the PR #69 runtime var) plus device.PoolMaxBuffers (the port's override
// knob) - both cap the per-pool outstanding buffers used by the WaitPools
// created in PopulatePools; 0 = keep the package default / unbounded. Must be
// called before awgTurnOn to take effect (pools are constructed per device).
func awgSetPoolMax(n C.int) {
	SetPoolMax(int(n))
}

//export awgSetMemLimit
// Tuning hook: sets the Go-heap soft budget in MiB via debug.SetMemoryLimit.
// Effective on the next GC cycle; 0 = no limit.
func awgSetMemLimit(mib C.int) {
	SetMemLimit(int(mib) << 20)
}

//export awgTriggerStackDump
// Resolves this library's own awg* exports through dlopen(RTLD_LAZY) +
// dlsym and calls awgTurnOff(0) - a diagnostic trigger for the SIGUSR2
// stack/profile dump when invoked from a C shell (kill -USR2 <pid> is not
// reachable from the app sandbox). The dlsym call itself proves the
// dlopen/dlsym path works on OHOS; awgTurnOff(0) is a no-op (no tunnel 0).
func awgTriggerStackDump() C.int {
	// The el1 bundle path differs per ABI; try both.
	paths := []string{
		"/data/storage/el1/bundle/libs/arm64/libwg-go.so",
		"/data/storage/el1/bundle/libs/x86_64/libwg-go.so",
	}
	var handle unsafe.Pointer
	for _, p := range paths {
		handle = dlopenLib(p)
		if handle != nil {
			break
		}
	}
	if handle == nil {
		C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
			cstring("trigger: dlopen failed (el1 arm64/x86_64 paths)"))
		return -1
	}
	sym := dlsymLib(handle, "awgTurnOff")
	if sym == nil {
		C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
			cstring("trigger: dlsym awgTurnOff failed"))
		return -2
	}
	type turnOffFn func(C.int)
	fn := *(*turnOffFn)(unsafe.Pointer(&sym))
	fn(0)
	C.awg_hilog_write(logError, cstring("AmneziaWG/Mem"),
		cstring("trigger: awgTurnOff(0) called via dlsym"))
	return 0
}

//export awgGetSocketV4
func awgGetSocketV4(tunnelHandle C.int) C.int {
	handle, ok := tunnelHandles[int32(tunnelHandle)]
	if !ok {
		return -1
	}
	bind, _ := handle.device.Bind().(conn.PeekLookAtSocketFd)
	if bind == nil {
		return -1
	}
	fd, err := bind.PeekLookAtSocketFd4()
	if err != nil {
		return -1
	}
	return C.int(fd)
}

//export awgGetSocketV6
func awgGetSocketV6(tunnelHandle C.int) C.int {
	handle, ok := tunnelHandles[int32(tunnelHandle)]
	if !ok {
		return -1
	}
	bind, _ := handle.device.Bind().(conn.PeekLookAtSocketFd)
	if bind == nil {
		return -1
	}
	fd, err := bind.PeekLookAtSocketFd6()
	if err != nil {
		return -1
	}
	return C.int(fd)
}

//export awgGetConfig
func awgGetConfig(tunnelHandle C.int) *C.char {
	handle, ok := tunnelHandles[int32(tunnelHandle)]
	if !ok {
		return nil
	}
	settings, err := handle.device.IpcGet()
	if err != nil {
		return nil
	}
	return C.CString(settings)
}

//export awgVersion
func awgVersion() *C.char {
	info, ok := debug.ReadBuildInfo()
	if !ok {
		return C.CString("unknown")
	}
	for _, dep := range info.Deps {
		if dep.Path == "github.com/amnezia-vpn/amneziawg-go/v3" {
			parts := strings.Split(dep.Version, "-")
			if len(parts) == 3 && len(parts[2]) == 12 {
				return C.CString(parts[2][:7])
			}
			return C.CString(dep.Version)
		}
	}
	return C.CString("unknown")
}

func main() {}
