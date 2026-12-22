/**
 * Type declarations for the native NAPI module (libentry.so).
 *
 * The module exports one namespace:
 *   wgGo      - libwg-go bridge (see cpp/wg_go.cpp)
 *
 * ArkTS Stage mode has no `require()`; the NAPI module is loaded with the
 * static ESM import `import libentry from 'libentry.so'` (the CMake target
 * "entry" is shipped as libs/<abi>/libentry.so and registered with
 * nm_modname "libentry"). The import is wrapped in try/catch so a load
 * failure (e.g. a missing native lib on an emulator) degrades gracefully.
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import libentry from 'libentry.so';

export interface WgGoNative {
  /**
   * dlopen libwg-go.so. `hintPath` (optional) is the sandbox path
   * (context.bundleCodeDir + "/libs/<abi>/libwg-go.so") tried first - the
   * MUSL linker's app-namespace whitelist recognises it. Omit it to fall
   * back to the soname / /proc/self/maps discovery.
   */
  load(hintPath?: string): boolean;
  turnOn(ifName: string, tunFd: number, settings: string): number;
  turnOff(handle: number): void;
  getConfig(handle: number): string;
  getSocketV4(handle: number): number;
  getSocketV6(handle: number): number;
  version(): string;
  /** Last failure detail from libwg-go (empty when none since turnOn). */
  lastError(): string;
  /** Per-path report of the last load() attempt (dlopen/dlsym results and
   * dlerror strings); empty until load() has run. */
  loadLoadError(): string;
}

export interface AmneziaNative {
  wgGo: WgGoNative;
}

/**
 * Holder for the loaded native module. The ESM import is attempted once at
 * first use; the result (module or null) is cached so consumers share the
 * same instance and a failure is not retried on every call.
 */
export class NativeHolder {
  static native: AmneziaNative | null = null;
  static loaded: boolean = false;
  static readonly DOMAIN: number = 0x0001;
  static readonly TAG: string = 'AmneziaWG/NativeModule';

  static load(): AmneziaNative | null {
    if (NativeHolder.loaded) {
      return NativeHolder.native;
    }
    NativeHolder.loaded = true;
    try {
      const mod = libentry as AmneziaNative;
      // The namespaces are plain objects (napi_create_object), so the sanity
      // check is on their members, not on typeof mod.wgGo.
      if (mod !== null && mod !== undefined && mod.wgGo !== null && mod.wgGo !== undefined) {
        NativeHolder.native = mod;
        hilog.info(NativeHolder.DOMAIN, NativeHolder.TAG,
          'Loaded native module (libentry.so)');
        return mod;
      }
      hilog.warn(NativeHolder.DOMAIN, NativeHolder.TAG,
        'Native module loaded but has no wgGo namespace: %{public}s', String(mod));
    } catch (e) {
      hilog.warn(NativeHolder.DOMAIN, NativeHolder.TAG,
        'Native module load failed: %{public}s', (e as Error).message);
    }
    return null;
  }
}

/**
 * Builds the sandbox path of libwg-go.so for a given context.
 *
 * The MUSL linker isolates dlopen by namespace: an app process may only load
 * libraries under its own bundle dir (/data/storage/el1/bundle) plus the
 * system-open ones; an absolute path outside that whitelist is rejected with
 * "check ns accessible failed" (see the HarmonyOS "integrate third-party
 * dlls" guide). context.bundleCodeDir is the sandbox view of the bundle dir,
 * and the HAP's native libs unpack to <bundleCodeDir>/libs/<abi>/ - so this
 * is exactly the path the linker's app-namespace accepts. Both the main
 * process (UIAbilityContext) and the VPN extension process
 * (VpnExtensionContext) expose bundleCodeDir, so the same helper works in
 * either process.
 *
 * deviceInfo.abiList is a comma-separated list (e.g. "x86_64,arm64"); the
 * unpack dir uses the OHOS ABI names (arm64 / x86_64), and the 2026-12-15
 * emulator run showed the libs landing in libs/arm64/. We try each listed ABI
 * in order and return the first existing <bundleCodeDir>/libs/<abi>/libwg-go.so.
 *
 * Returns null when the context, the ABI list, or the file is unavailable
 * (the caller then falls back to the soname / /proc/self/maps discovery in
 * native load()).
 */
export function wgGoSandboxPath(context: common.Context | null): string | null {
  if (context === null || context === undefined) {
    return null;
  }
  const base: string = context.bundleCodeDir;
  if (base.length === 0) {
    return null;
  }
  let abiListRaw: string;
  try {
    abiListRaw = deviceInfo.abiList;
  } catch (e) {
    return null;
  }
  if (abiListRaw.length === 0) {
    return null;
  }
  const abis: string[] = abiListRaw.split(',');
  for (const abi of abis) {
    const trimmed: string = abi.trim();
    if (trimmed.length === 0) {
      continue;
    }
    const candidate: string = base + '/libs/' + trimmed + '/libwg-go.so';
    try {
      if (fileIo.accessSync(candidate)) {
        return candidate;
      }
    } catch (e) {
      // accessSync throws when the file does not exist; try the next ABI.
    }
  }
  // Nothing existed on disk: return the first ABI's path anyway so the
  // native report shows what was tried (the dlopen dlerror will say ENOENT).
  return base + '/libs/' + abis[0].trim() + '/libwg-go.so';
}
