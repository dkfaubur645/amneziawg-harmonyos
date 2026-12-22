#!/bin/bash
# Build libwg-go.so for HarmonyOS with the ohos_golang_go compiler (go1.26.7.ohosv1r1).
#
# GOOS=openharmony native target of the ohos_golang_go fork:
#   - runtime/netstack cgo fixes for OHOS (interfaceTable via getifaddrs +
#     NDK factory-MAC fallback, environ via global symbol, no Fallocate);
#   - arm64 c-shared automatically uses the GD (general-dynamic) TLS model
#     -> a single R_AARCH64_TLSDESC relocation instead of initial-exec TLS
#     (musl >= 1.2.4 loaders resolve it; the OHOS musl 1.2.5 loader does).
#   - goosPrefersCgo()=true on openharmony, so the cgo DNS resolver is the
#     intended path; amneziawg-go's tunnel uses IP literals only, so
#     res_search is never called at runtime. (No -tags netgo: it would drop
#     the fork's OHOS ifaddrs glue, which lives in a !netgo-tagged file.)
#
# Usage: bash tmp_build_wggo_ohgo.sh [aarch64|x86_64]
set -e
ARCH=${1:-aarch64}

GOROOT=$HOME/sdk/go1.26.7-ohos
NDK=$HOME/ohos-native-linux/native
SRC=$HOME/awgbuild/libwg-go
OUT=/mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/out/$ARCH

case "$ARCH" in
  aarch64) TRIPLE=aarch64-linux-ohos; GOARCH=arm64 ;;
  x86_64)  TRIPLE=x86_64-linux-ohos;  GOARCH=amd64 ;;
  *) echo "bad arch"; exit 1 ;;
esac

echo "=== [1/3] env ==="
export PATH=$GOROOT/bin:$PATH
export GOTOOLCHAIN=local
export GOFLAGS=-mod=mod
export GOPROXY="https://mirrors.aliyun.com/goproxy/,https://goproxy.cn,direct"
go version
CC=$NDK/llvm/bin/clang
$CC --version | head -1

echo "=== [2/3] stage source ==="
rm -rf $SRC && mkdir -p $SRC
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/api-ohos.go $SRC/
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/go.mod $SRC/
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/go.sum $SRC/
# vendored amneziawg-go (replace target in go.mod): tun/TUNGETIFF EACCES fix
# + device/pools.go OHOS patch (PoolMaxBuffers cap knob + live counters).
# Staged from tools/awg-ohos-build (the working tree), not /mnt/d/AI/awg — the WSL
# side may lack the D: mount; keep the two copies in sync when vendoring.
if [ -d /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/vendor-src ]; then
  cp -a /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/vendor-src $SRC/
else
  cp -a $HOME/awgbuild/libwg-go/vendor-src $SRC/
fi
cd $SRC

echo "=== [3/3] build libwg-go.so (GOOS=openharmony) ==="
mkdir -p "$OUT"
export CC=$CC
export CGO_ENABLED=1
export GOOS=openharmony
export GOARCH=$GOARCH
export CGO_CFLAGS="--target=$TRIPLE --sysroot=$NDK/sysroot -D__MUSL__ -ftls-model=global-dynamic"
export CGO_LDFLAGS="--target=$TRIPLE --sysroot=$NDK/sysroot -Wl,-soname=libwg-go.so -Wl,--build-id=none -lhilog_ndk.z -lm"
# -X ipc.socketDirectory: the UAPI socket dir (Android Makefile equivalent).
# OHOS default /var/run/amneziawg is not writable by the app sandbox (mkdir
# EACCES); the app's el2 cache dir is. Path must stay < ~100 chars (UDS bind
# limit 107) - the extension process shares the app's el2 sandbox.
export GO_LDFLAGS="-X github.com/amnezia-vpn/amneziawg-go/v3/ipc.socketDirectory=/data/storage/el2/base/cache/amneziawg"
go build -buildmode=c-shared -ldflags="$GO_LDFLAGS" -o "$OUT/libwg-go.so" . 2>&1 | grep -vE 'DBG movTLSReg|DBG doelf' | tail -40
echo "=== result ==="
ls -la "$OUT"
file "$OUT/libwg-go.so" 2>/dev/null || true
