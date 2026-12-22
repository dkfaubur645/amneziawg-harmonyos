#!/bin/bash
# x86_64 libwg-go.so with GOOS=openharmony (no -tags netgo).
#
# Why this variant exists: the old build_wggo_ohos_x86.sh used GOOS=linux with
# -tags netgo, which (a) drops the fork's OHOS ifaddrs glue and (b) produces a
# STATIC_TLS / initial-exec library. Because libentry.so links libwg-go.so as a
# DT_NEEDED, the emulator's musl loader then fails with
#   "Error relocating libwg-go.so: setuid: initial-exec TLS resolves to dynamic
#    definition"
# and libentry.so never loads -> the whole NAPI module is unavailable and
# GoBackend.bringUp() throws UNABLE_TO_START_VPN before the extension starts.
#
# GOOS=openharmony (like the aarch64 path) uses the GD TLS model, so the library
# carries R_X86_64_TLSDESC relocations that the musl 1.2.5 loader resolves.
set -e
GOROOT=$HOME/sdk/go1.26.7-ohos
NDK=$HOME/ohos-native-linux/native
SRC=$HOME/awgbuild/libwg-go
OUT=/mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/out/x86_64

export PATH=$GOROOT/bin:$PATH
export GOTOOLCHAIN=local
export GOFLAGS=-mod=mod
export GOPROXY="https://mirrors.aliyun.com/goproxy/,https://goproxy.cn,direct"
export CC=$NDK/llvm/bin/clang
export CGO_ENABLED=1
export GOOS=openharmony
export GOARCH=amd64
export CGO_CFLAGS="--target=x86_64-linux-ohos --sysroot=$NDK/sysroot -D__MUSL__ -ftls-model=global-dynamic"
export CGO_LDFLAGS="--target=x86_64-linux-ohos --sysroot=$NDK/sysroot -Wl,-soname=libwg-go.so -Wl,--build-id=none -lhilog_ndk.z -lm"
# -X ipc.socketDirectory (see build_wggo_ohos.sh): OHOS /var/run is not writable
# by the app sandbox; use the el2 cache dir.
export GO_LDFLAGS="-X github.com/amnezia-vpn/amneziawg-go/v3/ipc.socketDirectory=/data/storage/el2/base/cache/amneziawg"

# stage source (same as build_wggo_ohos.sh): api-ohos.go + go.mod/go.sum +
# vendored amneziawg-go (replace target: tun/TUNGETIFF EACCES fix)
rm -rf $SRC && mkdir -p $SRC
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/api-ohos.go $SRC/
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/go.mod $SRC/
cp /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/go.sum $SRC/
cp -a /mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/libwg-go/vendor-src $SRC/
cd "$SRC"
mkdir -p "$OUT"
echo "=== go version ==="
go version
echo "=== building GOOS=openharmony GOARCH=amd64 ==="
go build -buildmode=c-shared -ldflags="$GO_LDFLAGS" -o "$OUT/libwg-go.so" . 2>&1 | tail -40
echo "=== result ==="
ls -la "$OUT"
