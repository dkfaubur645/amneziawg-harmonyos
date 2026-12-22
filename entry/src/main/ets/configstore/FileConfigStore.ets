/**
 * File-based configuration store.
 * Ported from FileConfigStore.kt.
 *
 * The fileIo calls are all *Sync variants annotated @throws, and the ArkTS
 * linter flags "Function may throw exceptions" for any throwing call not
 * fully covered by try/catch in its enclosing function body (a try/finally
 * still lets the exception escape). Every fileIo call below therefore sits
 * inside a try that handles the failure - through the `orThrow`/`orNull`
 * helpers for the calls whose result is needed, or through a tolerant catch
 * for the best-effort ones - and each ConfigStore method is a thin async
 * wrapper so the interface contract (and its callers) stay unchanged.
 */

import { ConfigStore } from './ConfigStore';
import { Config } from '../config/Config';
import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'AmneziaWG/FileConfigStore';
const DOMAIN: number = 0x0001;

/** Unwrap a fileIo result, rethrowing a caught failure with the file path. */
function orThrow<T>(value: T | null, what: string, file: string): T {
  if (value === null) {
    throw new Error('Failed to ' + what + ' ' + file);
  }
  return value;
}

/** Unwrap a fileIo result, returning null (and logging) on failure. */
function orNull<T>(value: T | null, what: string, file: string): T | null {
  if (value === null) {
    hilog.error(DOMAIN, TAG, '%{public}s failed: %{public}s', what, file);
  }
  return value;
}

export class FileConfigStore implements ConfigStore {
  private context: common.UIAbilityContext;
  private configDir: string;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.configDir = context.filesDir + '/tunnels';
    try {
      fileIo.mkdirSync(this.configDir);
    } catch {
      // Directory may already exist
    }
  }

  private pathOf(name: string): string {
    return this.configDir + '/' + name + '.conf';
  }

  // ------------------------------------------------------------------
  // Sync implementations (every fileIo throw handled inside its body).
  // ------------------------------------------------------------------

  private writeConfigFile(name: string, config: Config): void {
    const file = this.pathOf(name);
    let f: fileIo.File | null = null;
    try {
      f = fileIo.openSync(file, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(f.fd, config.toAwgQuickString());
      fileIo.closeSync(f);
      f = null;
    } catch (e) {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'close(%{public}s) failed: %{public}s', name, (closeErr as Error).message);
        }
      }
      hilog.error(DOMAIN, TAG, 'write(%{public}s) failed: %{public}s', name, (e as Error).message);
      throw e as Error;
    }
  }

  private createSync(name: string, config: Config): Config {
    this.writeConfigFile(name, config);
    return config;
  }

  private deleteSync(name: string): void {
    const file = this.pathOf(name);
    // Propagates on failure: TunnelManager.delete() rolls the tunnel back
    // (map entry + UP state) when the file removal fails.
    try {
      orThrow(fileIo.unlinkSync(file), 'unlink', file);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'unlink(%{public}s) failed: %{public}s', name, (e as Error).message);
      throw e as Error;
    }
  }

  private enumerateSync(): string[] {
    const names: string[] = [];
    try {
      const files = orNull(fileIo.listFileSync(this.configDir), 'listFileSync', this.configDir);
      if (files !== null) {
        for (const file of files) {
          if (file.endsWith('.conf')) {
            names.push(file.substring(0, file.length - 5));
          }
        }
      }
    } catch {
      // Directory may not exist
    }
    return names;
  }

  private loadSync(name: string): Config {
    const file = this.pathOf(name);
    let f: fileIo.File | null = null;
    try {
      const stat = fileIo.statSync(file);
      f = fileIo.openSync(file, fileIo.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      fileIo.readSync(f.fd, buffer);
      fileIo.closeSync(f);
      f = null;
      const decoder = util.TextDecoder.create('utf-8');
      const text = decoder.decodeToString(new Uint8Array(buffer));
      const config = Config.parse(text);
      return config;
    } catch (e) {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'close(%{public}s) failed: %{public}s', name, (closeErr as Error).message);
        }
      }
      throw e as Error;
    }
  }

  private renameSync(oldName: string, newName: string): void {
    const oldFile = this.pathOf(oldName);
    const newFile = this.pathOf(newName);
    try {
      orThrow(fileIo.moveFileSync(oldFile, newFile), 'rename', oldFile + ' -> ' + newFile);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'rename(%{public}s -> %{public}s) failed: %{public}s',
        oldName, newName, (e as Error).message);
      throw e as Error;
    }
  }

  // ------------------------------------------------------------------
  // ConfigStore interface (thin async wrappers).
  // ------------------------------------------------------------------

  async create(name: string, config: Config): Promise<Config> {
    return this.createSync(name, config);
  }

  async delete(name: string): Promise<void> {
    this.deleteSync(name);
  }

  async enumerate(): Promise<string[]> {
    return this.enumerateSync();
  }

  async load(name: string): Promise<Config> {
    return this.loadSync(name);
  }

  async rename(oldName: string, newName: string): Promise<void> {
    this.renameSync(oldName, newName);
  }

  async save(name: string, config: Config): Promise<void> {
    this.writeConfigFile(name, config);
  }
}
