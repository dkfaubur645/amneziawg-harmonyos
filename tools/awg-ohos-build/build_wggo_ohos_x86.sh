#!/bin/bash
# x86_64 variant: GOOS=linux with the ohos go fork (openharmony is arm64-only
# in the fork's platform matrix; go/build maps openharmony->linux files anyway).
set -e
GOROOT=$HOME/sdk/go1.26.7-ohos
NDK=$HOME/ohos-native-linux/native
SRC=$HOME/awgbuild/libwg-go
OUT=/mnt/d/AI/awg/amneziawg-harmonyos/tools/awg-ohos-build/out/x86_64

export PATH=$GOROOT/bin:$PATH
export GOTOOLCHAIN=local GOFLAGS=-mod=mod
export GOPROXY="https://mirrors.aliyun.com/goproxy/,https://goproxy.cn,direct"
export CC=$NDK/llvm/bin/clang CGO_ENABLED=1
export GOOS=linux GOARCH=amd64
export CGO_CFLAGS="--target=x86_64-linux-ohos --sysroot=$NDK/sysroot -D__MUSL__ -ftls-model=global-dynamic"
export CGO_LDFLAGS="--target=x86_64-linux-ohos --sysroot=$NDK/sysroot -Wl,-soname=libwg-go.so -Wl,--build-id=none -lhilog_ndk.z -lm"
cd $SRC
go build -buildmode=c-shared -tags netgo -o "$OUT/libwg-go.so" . 2>&1 | head -30
echo "rc=$?"
ls -la "$OUT"
file "$OUT/libwg-go.so" 2>/dev/null || true
