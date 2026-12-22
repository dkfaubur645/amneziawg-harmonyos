#include "wg_go.h"

#include <dlfcn.h>

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <string>
#include <vector>
#include <unistd.h>

WgGo &WgGo::instance() {
  static WgGo inst;
  return inst;
}

void WgGo::setLastError(const char *fmt, ...) {
  char buf[512];
  va_list args;
  va_start(args, fmt);
  vsnprintf(buf, sizeof(buf), fmt, args);
  va_end(args);
  lastError_ = buf;
}

// ---------------------------------------------------------------------------
// Library discovery (2026-12-15: the extension process reported
// "libwg-go.so unavailable (dlopen/dlsym failed)" with no reason).
//
// The old load() tried exactly two candidates: the bare soname (which relies
// on the MUSL loader's default search path - not guaranteed to include the
// app's libs/<abi>/ dir in the VPN extension process) and the absolute
// /data/storage/el1/lib/libwg-go.so (which is NOT where the HAP's libs are
// unpacked - they live under /data/storage/el1/bundle/entry/libs/<abi>/).
// The real location is discovered at runtime from /proc/self/maps (the
// libentry.so path, which is in the same libs/<abi>/ dir) plus the known
// HarmonyOS bundle layout, so the bridge no longer depends on a search path
// the loader may or may not provide.
// ---------------------------------------------------------------------------

namespace {

const char *const kLibName = "libwg-go.so";

/** Appends `path` to `out` when it is not already listed. */
void addUnique(std::vector<std::string> &out, const std::string &path) {
  for (const auto &existing : out) {
    if (existing == path) {
      return;
  }
  }
  out.push_back(path);
}

/**
 * Scans /proc/self/maps for a mapping whose path ends with "/libentry.so" and
 * returns its directory. libentry.so is shipped in the same libs/<abi>/ dir as
 * libwg-go.so, so this locates the packaged library wherever the loader put
 * it (the HAP unpack dir on a real device, the build dir on an emulator).
 */
std::string libEntryDir() {
  FILE *f = fopen("/proc/self/maps", "re");
  if (f == nullptr) {
    return "";
  }
  char line[1024];
  std::string result;
  while (fgets(line, sizeof(line), f) != nullptr) {
    // A maps line looks like "<addr>-<addr> <flags> <off> <dev> <inode>
    // <path>"; the path is the last token and may carry a suffix (e.g. a
    // build-id comment), so match the basename with strncmp rather than
    // strcmp - the 2026-12-15 emulator run showed libEntryDir() coming back
    // empty because of the exact-match compare.
    const char *hit = strstr(line, "/libentry.so");
    if (hit == nullptr) {
      continue;
    }
    // The dir is everything before the final "/libentry.so".
    result = std::string(line, hit - line);
    break;
  }
  fclose(f);
  return result;
}

/**
 * Builds the ordered candidate list for libwg-go.so. `hintPath` (when
 * non-empty) is prepended as the highest-priority candidate: the ArkTS layer
 * passes the sandbox path (context.bundleCodeDir + "/libs/<abi>/libwg-go.so")
 * that the MUSL linker's app-namespace whitelist recognises.
 */
std::vector<std::string> candidatePaths(const std::string &hintPath) {
  std::vector<std::string> paths;
  // 0. The caller-supplied sandbox path (bundleCodeDir/libs/<abi>/...).
  if (!hintPath.empty()) {
    addUnique(paths, hintPath);
  }
  // 1. The bare soname: works when the loader's default search path includes
  //    the app lib dir (the main process resolves it this way).
  addUnique(paths, kLibName);
  // 2. The directory of the already-loaded libentry.so (same libs/<abi>/ dir).
  const std::string dir = libEntryDir();
  if (!dir.empty()) {
    addUnique(paths, dir + "/" + kLibName);
  }
  // 3. The known HarmonyOS bundle layout. The 2026-12-15 emulator run proved
  //    the HAP unpack dir is /data/storage/el1/bundle/libs/<abi>/ (the bare
  //    soname resolved to exactly this); bundle/entry/libs/ is kept as a
  //    fallback for other layouts.
  addUnique(paths, std::string("/data/storage/el1/bundle/libs/arm64/") + kLibName);
  addUnique(paths, std::string("/data/storage/el1/bundle/libs/x86_64/") + kLibName);
  addUnique(paths, std::string("/data/storage/el1/bundle/entry/libs/arm64-v8a/") + kLibName);
  addUnique(paths, std::string("/data/storage/el1/bundle/entry/libs/x86_64/") + kLibName);
  // 4. The documented fallback for sideloaded builds.
  addUnique(paths, std::string("/data/storage/el1/lib/") + kLibName);
  // 5. The per-module lib dir.
  addUnique(paths, std::string("/data/storage/el2/base/haps/entry/lib/") + kLibName);
  // 6. The on-disk bundle dir (before unpack).
  addUnique(paths, std::string("/data/app/el1/bundle/public/org.amnezia.awg/lib/arm64-v8a/") + kLibName);
  addUnique(paths, std::string("/data/app/el1/bundle/public/org.amnezia.awg/lib/x86_64/") + kLibName);
  // 7. The current working directory (dev/emulator runs).
  char cwd[256];
  if (getcwd(cwd, sizeof(cwd)) != nullptr) {
    addUnique(paths, std::string(cwd) + "/" + kLibName);
  }
  return paths;
}

/** dlopens `path`, recording the dlerror on failure; returns the handle. */
void *tryDlopen(const std::string &path, std::string &errOut) {
  errOut.clear();
  void *handle = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    const char *err = dlerror();
    errOut = (err != nullptr) ? err : "(unknown)";
  }
  return handle;
}

}  // namespace

bool WgGo::load() {
  return load("");
}

bool WgGo::load(const char *hintPath) {
  if (loaded_) {
    return true;
  }
  // The symbols are the //exported C ABI functions of api-ohos.go
  // (awgTurnOn *C.char, C.int, *C.char -> C.int etc.), so they cast to the
  // plain function types below. They must NOT be cast to function pointers:
  // dlsym() returns the function's address, and calling it through a
  // "void *(...)"-typed pointer clobbers the integer return value (Go's
  // C.int handle / -1 error code) - the bug that made every awgTurnOn()
  // report failure with no Go-side log.
  auto resolveSymbols = [this](void *handle) {
    symTurnOn_ = reinterpret_cast<int (*)(const char *, int, const char *)>(
        dlsym(handle, "awgTurnOn"));
    symTurnOff_ = reinterpret_cast<void (*)(int)>(dlsym(handle, "awgTurnOff"));
    symGetConfig_ = reinterpret_cast<char *(*)(int)>(dlsym(handle, "awgGetConfig"));
    symGetSocketV4_ = reinterpret_cast<int (*)(int)>(dlsym(handle, "awgGetSocketV4"));
    symGetSocketV6_ = reinterpret_cast<int (*)(int)>(dlsym(handle, "awgGetSocketV6"));
    symVersion_ = reinterpret_cast<char *(*)(void)>(dlsym(handle, "awgVersion"));
    return symTurnOn_ != nullptr && symTurnOff_ != nullptr &&
           symGetConfig_ != nullptr && symVersion_ != nullptr;
  };

  loadError_.clear();

  // 0. Prefer the already-linked dependency (CMake links libwg-go.so into
  //    libentry.so as a DT_NEEDED, so the loader has it up at process start
  //    and its awg* exports are in the global symbol scope). dlsym(RTLD_DEFAULT,
  //    ...) resolves them WITHOUT dlopen'ing libwg-go.so - which is the whole
  //    point: the Go runtime's initial-exec (%fs:-direct) TLS reference is only
  //    rejected by musl when the library goes through dlopen ("initial-exec TLS
  //    resolves to dynamic definition"); resolving the symbols from the
  //    preloaded dependency never triggers that check.
  if (resolveSymbols(RTLD_DEFAULT)) {
    loaded_ = true;
    loadError_ += "  [linked (RTLD_DEFAULT)]\n";
    return true;
  }

  // Fallback: dlopen libwg-go.so from the candidate paths (processes where the
  // dependency was not preloaded, e.g. an older libentry.so or a dev run).
  const std::string hint = (hintPath != nullptr) ? std::string(hintPath) : std::string();
  for (const auto &path : candidatePaths(hint)) {
    std::string err;
    void *handle = tryDlopen(path, err);
    if (handle == nullptr) {
      loadError_ += "  [dlopen " + path + "] " + err + "\n";
      continue;
    }
    if (resolveSymbols(handle)) {
      loaded_ = true;
      loadError_ += "  [loaded " + path + "]\n";
      return true;
    }
    // The library opened but an exported symbol is missing: keep the handle
    // (do NOT dlclose - the symbols may resolve lazily) and remember why.
    loadError_ += "  [dlsym " + path + "] awg* symbols missing\n";
  }
  if (loadError_.empty()) {
    loadError_ = "  (no candidate paths)\n";
  }
  return false;
}

int WgGo::turnOn(const std::string &ifName, int tunFd, const std::string &settings) {
  if (!loaded_ || symTurnOn_ == nullptr) {
    // Surface the per-path load report so the ArkTS layer can show WHY the
    // library did not load (the 2026-12-15 phone log reported only the generic
    // "dlopen/dlsym failed" with no reason).
    lastError_ = "libwg-go.so unavailable (dlopen/dlsym failed):\n" + loadError_;
    return -1;
  }
  const int handle = symTurnOn_(ifName.c_str(), tunFd, settings.c_str());
  if (handle < 0) {
    // awgTurnOn() returned -1: the failure reason was logged by libwg-go
    // itself (hilog tag AmneziaWG/<ifName>, level ERROR); mirror it here so
    // the ArkTS layer can surface it through the CODE_ERROR event detail.
    setLastError("awgTurnOn returned -1 (see hilog AmneziaWG/%s)", ifName.c_str());
  }
  return handle;
}

void WgGo::turnOff(int handle) {
  if (loaded_ && symTurnOff_ != nullptr) {
    symTurnOff_(handle);
  }
}

std::string WgGo::getConfig(int handle) {
  if (!loaded_ || symGetConfig_ == nullptr) {
    return "";
  }
  char *s = symGetConfig_(handle);
  if (s == nullptr) {
    return "";
  }
  std::string out(s);
  free(s);
  return out;
}

int WgGo::getSocketV4(int handle) {
  if (loaded_ && symGetSocketV4_ != nullptr) {
    return symGetSocketV4_(handle);
  }
  return -1;
}

int WgGo::getSocketV6(int handle) {
  if (loaded_ && symGetSocketV6_ != nullptr) {
    return symGetSocketV6_(handle);
  }
  return -1;
}

std::string WgGo::version() {
  if (!loaded_ || symVersion_ == nullptr) {
    return "unknown";
  }
  char *s = symVersion_();
  if (s == nullptr) {
    return "unknown";
  }
  std::string out(s);
  free(s);
  return out;
}
