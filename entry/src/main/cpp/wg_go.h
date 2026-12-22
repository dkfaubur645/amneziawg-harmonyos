/**
 * libwg-go bridge.
 *
 * Port of the JNI side of GoBackend.java. The Go library exports C symbols
 * (see wg-go/cmd/wg-go in the AmneziaWG tree); this module dlopen()s
 * libwg-go.so and forwards the calls:
 *
 *   awgTurnOn(ifName, tunFd, settings) -> handle   (int)
 *   awgTurnOff(handle)                            (void)
 *   awgGetConfig(handle)             -> string
 *   awgGetSocketV4(handle)           -> int fd
 *   awgGetSocketV6(handle)           -> int fd
 *   awgVersion()                     -> string
 *
 * If the library is not present (e.g. dev machine, emulator without the
 * bundled .so), the functions fall back to harmless stubs so the ArkTS layer
 * can still be exercised.
 */

#ifndef AMNEZIA_WG_GO_H
#define AMNEZIA_WG_GO_H

#include <string>

class WgGo {
public:
  static WgGo &instance();

  /** Try to dlopen libwg-go.so. Returns true on success. */
  bool load();

  /**
   * load() with a caller-supplied hint path (highest priority). The ArkTS
   * layer passes context.bundleCodeDir + "/libs/<abi>/libwg-go.so" - the
   * sandbox path the MUSL linker's app-namespace whitelist recognises (the
   * 2026-12-15 investigation showed the bare soname and /proc/self/maps
   * discovery both work only when the loader search path happens to include
   * the unpack dir; the VPN extension process is a separate sandbox where it
   * may not). An empty hint falls back to the discovered candidates.
   */
  bool load(const char *hintPath);

  bool isLoaded() const { return loaded_; }

  /** Per-path report of the last load() attempt (dlopen/dlsym results and
   *  dlerror strings); empty until load() has run. */
  std::string loadLoadError() const { return loadError_; }

  int turnOn(const std::string &ifName, int tunFd, const std::string &settings);
  void turnOff(int handle);
  std::string getConfig(int handle);
  int getSocketV4(int handle);
  int getSocketV6(int handle);
  std::string version();
  /** Last failure detail logged by libwg-go (hilog tag AmneziaWG/<ifName>);
   * empty when nothing failed since the last turnOn(). */
  std::string lastError() const { return lastError_; }

private:
  WgGo() = default;

  /** Records the turnOn() failure detail for lastError(). */
  void setLastError(const char *fmt, ...);

  bool loaded_ = false;
  std::string lastError_;
  std::string loadError_;
  int (*symTurnOn_)(const char *, int, const char *) = nullptr;
  void (*symTurnOff_)(int) = nullptr;
  char *(*symGetConfig_)(int) = nullptr;
  int (*symGetSocketV4_)(int) = nullptr;
  int (*symGetSocketV6_)(int) = nullptr;
  char *(*symVersion_)(void) = nullptr;
};

#endif  // AMNEZIA_WG_GO_H
