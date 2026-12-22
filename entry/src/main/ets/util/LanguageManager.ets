/**
 * LanguageManager - resolves and applies the app-language preference.
 *
 * The Languages setting stores 'system' | 'zh' | 'en' in UserKnobs:
 *
 *   zh     -> 'zh-Hans' (simplified Chinese)
 *   en     -> 'en'
 *   system -> the device's own language, probed with i18n and narrowed to
 *             zh/en; anything else falls back to Chinese
 *
 * Applied from EntryAbility.onCreate (before the first frame) and whenever
 * the user changes the setting in Settings, which restarts the app so every
 * page re-resolves its resources.
 *
 * i18n.System.setAppPreferredLanguage() persists the choice in the app's
 * resource bundle, so it survives even before UserKnobs is initialized.
 */

import { i18n } from '@kit.LocalizationKit';
import { common } from '@kit.AbilityKit';
import { UserKnobs } from './UserKnobs';
import { AppLog } from './AppLog';

const TAG = 'AmneziaWG/Language';

export class LanguageManager {
  private static instance: LanguageManager | null = null;

  static getInstance(): LanguageManager {
    if (LanguageManager.instance === null) {
      LanguageManager.instance = new LanguageManager();
    }
    return LanguageManager.instance;
  }

  /**
   * The device's preferred languages, narrowed to zh/en. Returns 'zh-Hans',
   * 'zh-Hant' or 'en'; defaults to Chinese when the device list is empty or
   * contains neither.
   */
  static probeSystemLanguage(): string {
    try {
      const langs: Array<string> = i18n.System.getSystemLanguages();
      for (let i = 0; i < langs.length; i++) {
        const lower: string = langs[i].toLowerCase();
        if (lower.startsWith('zh')) {
          return (lower.startsWith('zh-hant') || lower === 'zh-tw' || lower === 'zh-hk'
            || lower === 'zh-mo') ? 'zh-Hant' : 'zh-Hans';
        }
        if (lower.startsWith('en')) {
          return 'en';
        }
      }
    } catch (e) {
      AppLog.warn(TAG, 'probeSystemLanguage failed: ' + (e as Error).message);
    }
    // Nothing zh/en found: Chinese is the app's default language.
    return 'zh-Hans';
  }

  /** Maps the stored preference ('system' | 'zh' | 'en') onto a tag. */
  static tagOf(pref: string): string {
    if (pref === 'zh') return 'zh-Hans';
    if (pref === 'en') return 'en';
    return LanguageManager.probeSystemLanguage();
  }

  /** The language persisted in the resource bundle ('en' / 'zh-Hans' / ...),
   *  or '' when it cannot be read. This is the source of truth for a cold
   *  start that happens before UserKnobs is initialized. */
  static storedTag(): string {
    try {
      return i18n.System.getAppPreferredLanguage();
    } catch {
      return '';
    }
  }

  /** Preference behind a stored tag: 'en' / 'zh' / '' (other/empty). */
  private static prefOfTag(tag: string): string {
    const lower: string = tag.toLowerCase();
    if (lower.startsWith('en')) return 'en';
    if (lower.startsWith('zh')) return 'zh';
    return '';
  }

  /**
   * Read the preference, resolve the tag and apply it (best effort).
   *
   * Cold-start ordering: EntryAbility.onCreate() runs before
   * AmneziaApp.init(), so the preferences store is not open yet and
   * UserKnobs.getAppLanguage() throws. The i18n app-preferred-language
   * setting (written by the previous apply) is then the source of truth -
   * with 'system' as the last resort (it resolves to the device language).
   */
  async apply(context?: common.UIAbilityContext): Promise<void> {
    let pref = '';
    try {
      pref = await UserKnobs.getAppLanguage();
    } catch {
      const stored: string = LanguageManager.storedTag();
      pref = LanguageManager.prefOfTag(stored);
      if (pref.length === 0) {
        // Nothing stored either (very first launch): follow the device.
        pref = 'system';
      }
    }
    const tag: string = LanguageManager.tagOf(pref);
    try {
      i18n.System.setAppPreferredLanguage(tag);
      AppLog.info(TAG, 'App language applied: ' + pref + ' -> ' + tag);
    } catch (e) {
      AppLog.warn(TAG, 'Failed to apply app language: ' + (e as Error).message);
    }
    // When called while the ability is already running (the Settings flow,
    // before restartApp), the resource bundle still resolves against the OLD
    // language until the next cold start. Push the new configuration onto the
    // running process so the relaunch path does not depend on the bundle.
    if (context !== undefined) {
      LanguageManager.applyToContext(context, tag);
    }
  }

  /** Pushes the resolved tag onto a running context (best effort). */
  private static applyToContext(context: common.UIAbilityContext, tag: string): void {
    try {
      const rm = context.resourceManager;
      if (rm === undefined || rm === null) {
        return;
      }
      const config = rm.getConfigurationSync();
      // Configuration carries the language in `locale` (e.g. "zh-Hans-CN").
      config.locale = tag;
      const overridden = rm.getOverrideResourceManager(config);
      AppLog.info(TAG, 'applyToContext: override locale ' + overridden.getConfigurationSync().locale);
    } catch (e) {
      AppLog.warn(TAG, 'applyToContext threw: ' + (e as Error).message);
    }
  }
}
