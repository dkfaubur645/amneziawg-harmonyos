/**
 * NAPI bindings: the `wgGo` namespace on the module exports.
 *
 * Called from init.cpp (Init). Each *NapiInit attaches its namespace object.
 */

#include "napi/native_api.h"
#include "wg_go.h"

#include <string>
#include <vector>

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

static std::string napiGetString(napi_env env, napi_value value) {
  size_t len = 0;
  napi_get_value_string_utf8(env, value, nullptr, 0, &len);
  // The OHOS header declares `char* buf`, so a char buffer (not a std::string
  // buffer, whose data() is const-qualified) is required.
  std::vector<char> buf(len + 1, '\0');
  napi_get_value_string_utf8(env, value, buf.data(), len + 1, &len);
  return std::string(buf.data(), len);
}

// ---------------------------------------------------------------------------
// wgGo namespace
// ---------------------------------------------------------------------------

static napi_value WgLoad(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  const std::string hint = (argc >= 1) ? napiGetString(env, argv[0]) : std::string();
  napi_value result;
  napi_get_boolean(env, WgGo::instance().load(hint.c_str()), &result);
  return result;
}

static napi_value WgTurnOn(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value argv[3];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  const std::string ifName = (argc >= 1) ? napiGetString(env, argv[0]) : std::string();
  int32_t tunFd = 0;
  if (argc >= 2) {
    napi_get_value_int32(env, argv[1], &tunFd);
  }
  const std::string settings = (argc >= 3) ? napiGetString(env, argv[2]) : std::string();
  const int handle = WgGo::instance().turnOn(ifName, tunFd, settings);
  napi_value result;
  napi_create_int32(env, handle, &result);
  return result;
}

static napi_value WgTurnOff(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t handle = 0;
  if (argc >= 1) {
    napi_get_value_int32(env, argv[0], &handle);
  }
  WgGo::instance().turnOff(handle);
  napi_value result;
  napi_get_undefined(env, &result);
  return result;
}

static napi_value WgGetConfig(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t handle = 0;
  if (argc >= 1) {
    napi_get_value_int32(env, argv[0], &handle);
  }
  const std::string config = WgGo::instance().getConfig(handle);
  napi_value result;
  napi_create_string_utf8(env, config.c_str(), config.size(), &result);
  return result;
}

static napi_value WgGetSocket(napi_env env, napi_callback_info info, bool v6) {
  size_t argc = 1;
  napi_value argv[1];
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t handle = 0;
  if (argc >= 1) {
    napi_get_value_int32(env, argv[0], &handle);
  }
  const int fd = v6 ? WgGo::instance().getSocketV6(handle)
                    : WgGo::instance().getSocketV4(handle);
  napi_value result;
  napi_create_int32(env, fd, &result);
  return result;
}

static napi_value WgGetSocketV4(napi_env env, napi_callback_info info) {
  return WgGetSocket(env, info, false);
}

static napi_value WgGetSocketV6(napi_env env, napi_callback_info info) {
  return WgGetSocket(env, info, true);
}

static napi_value WgVersion(napi_env env, napi_callback_info info) {
  const std::string v = WgGo::instance().version();
  napi_value result;
  napi_create_string_utf8(env, v.c_str(), v.size(), &result);
  return result;
}

static napi_value WgLastError(napi_env env, napi_callback_info info) {
  const std::string e = WgGo::instance().lastError();
  napi_value result;
  napi_create_string_utf8(env, e.c_str(), e.size(), &result);
  return result;
}

static napi_value WgLoadLoadError(napi_env env, napi_callback_info info) {
  const std::string report = WgGo::instance().loadLoadError();
  napi_value result;
  napi_create_string_utf8(env, report.c_str(), report.size(), &result);
  return result;
}

extern "C" napi_value WgGoNapiInit(napi_env env, napi_value exports) {
  napi_property_descriptor descs[] = {
      {"load", nullptr, WgLoad, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"turnOn", nullptr, WgTurnOn, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"turnOff", nullptr, WgTurnOff, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getConfig", nullptr, WgGetConfig, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getSocketV4", nullptr, WgGetSocketV4, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getSocketV6", nullptr, WgGetSocketV6, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"version", nullptr, WgVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"lastError", nullptr, WgLastError, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"loadLoadError", nullptr, WgLoadLoadError, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_value ns;
  napi_create_object(env, &ns);
  napi_define_properties(env, ns, sizeof(descs) / sizeof(descs[0]), descs);
  napi_set_named_property(env, exports, "wgGo", ns);
  return exports;
}
