/**
 * UserKnobs - preferences-based settings store.
 * Ported from UserKnobs.kt / PreferencesPreferenceDataStore.kt.
 */

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const PREF_NAME = 'settings';
const DOMAIN: number = 0x0001;
const TAG: string = 'AmneziaWG/UserKnobs';

export class UserKnobs {
  private static prefs: preferences.Preferences | null = null;
  /** Context captured by init() so accessors can lazily initialize before
   *  the full AmneziaApp.init() finishes (2026-12-17: onCreate ran
   *  LanguageManager.apply() before UserKnobs was initialized, so every
   *  cold start read 'system' instead of the stored appLanguage). */
  private static context: common.UIAbilityContext | null = null;

  static async init(context: common.UIAbilityContext): Promise<void> {
    UserKnobs.context = context;
    await UserKnobs.ensurePrefs();
  }

  /** Opens the preferences store (idempotent). */
  private static async ensurePrefs(): Promise<void> {
    if (UserKnobs.prefs !== null) {
      return;
    }
    const context = UserKnobs.context;
    if (context === null) {
      throw new Error('UserKnobs not initialized');
    }
    try {
      UserKnobs.prefs = await preferences.getPreferences(context, PREF_NAME);
    } catch (e) {
      // A missing/corrupt preferences file means every accessor below falls
      // back to its default (and logs), so the app still comes up.
      hilog.warn(DOMAIN, TAG, 'getPreferences(%{public}s) failed: %{public}s',
        PREF_NAME, (e as Error).message);
    }
  }

  private static async getPrefs(): Promise<preferences.Preferences> {
    if (UserKnobs.prefs === null) {
      await UserKnobs.ensurePrefs();
    }
    if (UserKnobs.prefs === null) {
      throw new Error('UserKnobs not initialized');
    }
    return UserKnobs.prefs;
  }

  // ------------------------------------------------------------------
  // Throw-annotation wrappers.
  //
  // preferences.getPreferences / get / put / flush are all annotated
  // @throws (401 / 15500000), which makes the ArkTS linter demand special
  // handling at every call site. A corrupted preferences file is the only
  // realistic failure, and every key has a sensible default, so each accessor
  // falls back to that default and logs instead of propagating.
  // ------------------------------------------------------------------

  private static async getBool(key: string, defValue: boolean): Promise<boolean> {
    try {
      const prefs = await UserKnobs.getPrefs();
      return (await prefs.get(key, defValue)) as boolean;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'get(%{public}s) failed: %{public}s', key, (e as Error).message);
      return defValue;
    }
  }

  private static async setBool(key: string, value: boolean): Promise<void> {
    try {
      const prefs = await UserKnobs.getPrefs();
      await prefs.put(key, value);
      await prefs.flush();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'put(%{public}s) failed: %{public}s', key, (e as Error).message);
    }
  }

  private static async getStr(key: string, defValue: string): Promise<string> {
    try {
      const prefs = await UserKnobs.getPrefs();
      return (await prefs.get(key, defValue)) as string;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'get(%{public}s) failed: %{public}s', key, (e as Error).message);
      return defValue;
    }
  }

  private static async setStr(key: string, value: string): Promise<void> {
    try {
      const prefs = await UserKnobs.getPrefs();
      await prefs.put(key, value);
      await prefs.flush();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'put(%{public}s) failed: %{public}s', key, (e as Error).message);
    }
  }

  static async getDarkTheme(): Promise<boolean> {
    return UserKnobs.getBool('darkTheme', false);
  }

  static async setDarkTheme(value: boolean): Promise<void> {
    await UserKnobs.setBool('darkTheme', value);
  }

  static async getLastUsedTunnel(): Promise<string | null> {
    return (await UserKnobs.getStr('lastUsedTunnel', '')) || null;
  }

  static async setLastUsedTunnel(name: string | null): Promise<void> {
    await UserKnobs.setStr('lastUsedTunnel', name ?? '');
  }

  // ------------------------------------------------------------------
  // Developer options
  // ------------------------------------------------------------------

  /**
   * Developer mode: exposes the long-press "stop the VPN extension" debug
   * hook on the tunnel detail page (the hook itself fires regardless; this
   * only controls the Settings toggle + the confirmation toast).
   */
  static async getDeveloperMode(): Promise<boolean> {
    return UserKnobs.getBool('developerMode', false);
  }

  static async setDeveloperMode(value: boolean): Promise<void> {
    await UserKnobs.setBool('developerMode', value);
  }

  // ------------------------------------------------------------------
  // App language: 'system' | 'zh' | 'en'
  // ------------------------------------------------------------------

  /** Stored app-language preference ('system' by default). */
  static async getAppLanguage(): Promise<string> {
    const raw = await UserKnobs.getStr('appLanguage', 'system');
    return raw.length > 0 ? raw : 'system';
  }

  static async setAppLanguage(language: string): Promise<void> {
    await UserKnobs.setStr('appLanguage', language);
  }

  /**
   * One-shot flag set by the language setting right before it relaunches the
   * app (Settings.applyLanguage). The relaunched EntryAbility consumes it
   * (onCreate / onNewWant) and reloads its content in the new language, so
   * the process never has to race a blind terminateSelf() against the new
   * instance's startup (which crashed the app when the terminate landed
   * mid-creation).
   */
  static async getRelaunchRequested(): Promise<boolean> {
    return UserKnobs.getBool('relaunchRequested', false);
  }

  static async setRelaunchRequested(value: boolean): Promise<void> {
    await UserKnobs.setBool('relaunchRequested', value);
  }
}
