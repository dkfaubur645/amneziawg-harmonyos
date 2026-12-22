/**
 * NAPI module registration for the AmneziaWG entry module.
 *
 * Exports a single object with one namespace:
 *   wgGo      - libwg-go bridge: tunnel on/off, config dump, version (wg_go.cpp)
 *
 * The modname matches the CMake target ("entry"), so the library is built as
 * libs/<abi>/libentry.so and ArkTS loads it with
 * `import libentry from 'libentry.so'` (native/NativeModule.ets).
 */

#include "napi/native_api.h"

extern "C" napi_value WgGoNapiInit(napi_env env, napi_value exports);

static napi_value Init(napi_env env, napi_value exports) {
  WgGoNapiInit(env, exports);
  return exports;
}

static napi_module g_amneziaModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "entry",
    .nm_priv = ((void *)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterAmneziaModule(void) {
  napi_module_register(&g_amneziaModule);
}
