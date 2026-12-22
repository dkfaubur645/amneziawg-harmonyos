cmake_minimum_required(VERSION 3.5.0)
project(amneziawg)

# ----------------------------------------------------------------------------
# AmneziaWG for HarmonyOS - native module.
#
# One NAPI module is built:
#   libentry.so  - "libentry": libwg-go bridge (wgGo namespace).
#
# (root_shell.cpp - the persistent `su` root shell of the kernel backend -
# was dropped with the userspace-only pivot; the AwgQuickBackend that would
# consume it is not wired up. Re-add it here when the root backend returns.)
#   libwg-go.so  - the Go c-shared backend, shipped in libs/<abi>/ (built by
#                  the Go toolchain; see tools/awg-ohos-build/libwg-go and the
#                  "libwg-go 编译" chapter of README.md).
#
# libwg-go.so is linked into libentry.so as a DT_NEEDED dependency (the
# official "integrate a third-party so" approach) rather than dlopen'd: the Go
# runtime accesses its thread-local storage with initial-exec (%fs:-direct)
# TLS, and musl's loader rejects an initial-exec TLS reference that resolves to
# a dynamic definition when the library is dlopen'd ("Error relocating
# libwg-go.so: setuid: initial-exec TLS resolves to dynamic definition").
# Linking it as a dependency makes the loader bring it up at process start (the
# static-TLS path) instead of through dlopen, so the bridge resolves the awg*
# symbols via dlsym(RTLD_DEFAULT, ...) without ever dlopen'ing libwg-go.so.
# wg_go.cpp keeps the dlopen path as a fallback for processes where the
# dependency is not preloaded.
# ----------------------------------------------------------------------------

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

include_directories(${NATIVERENDER_ROOT_PATH}
                    ${NATIVERENDER_ROOT_PATH}/include)

add_library(entry SHARED
            init.cpp
            napi_init.cpp
            wg_go.cpp)

# libwg-go.so ships in entry/libs/<OHOS_ARCH>/ (OHOS_ARCH = arm64 / x86_64).
# Linking it records a DT_NEEDED so the loader loads it with libentry.so.
target_link_libraries(entry PUBLIC
                    libace_napi.z.so
                    libhilog_ndk.z.so
                    dl
                    ${NATIVERENDER_ROOT_PATH}/../../../libs/${OHOS_ARCH}/libwg-go.so)
