/**
 * Settings page.
 * Ported from SettingsActivity.kt.
 */

import { bundleManager, Want } from '@kit.AbilityKit';
import { UserKnobs } from '../util/UserKnobs';
import { AmneziaApp } from '../AmneziaApp';
import { ThemeManager } from '../util/ThemeManager';
import { LanguageManager } from '../util/LanguageManager';
import { PageHeader, PAGE_PADDING, CARD_RADIUS } from '../components/ThemeChrome';
import { AppLog } from '../util/AppLog';
import { GoBackend } from '../backend/GoBackend';

const LANG_TAG: string = 'AmneziaWG/Settings';

@Entry
@Component
struct Settings {
  @State darkTheme: boolean = false;
  @State appLanguage: string = 'system';
  @State developerMode: boolean = false;
  @State versionName: string = '';

  aboutToAppear(): void {
    this.loadPreferences();
    this.loadVersion();
  }

  private async loadPreferences(): Promise<void> {
    this.darkTheme = await UserKnobs.getDarkTheme();
    this.appLanguage = await UserKnobs.getAppLanguage();
    this.developerMode = await UserKnobs.getDeveloperMode();
  }

  private async loadVersion(): Promise<void> {
    // App version from the bundle info (AppScope/app.json5); the backend's
    // version overrides it when available (mirrors Android showing the app
    // version + awg version).
    try {
      const info = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch {
      // Keep the current value.
    }
    try {
      const backend = AmneziaApp.getInstance().getBackend();
      if (backend !== null) {
        const version = backend.getVersion();
        if (version !== null && version.length > 0 && version !== 'unknown') {
          this.versionName = version;
        }
      }
    } catch {
      // Keep the default.
    }
  }

  private applyTheme(value: boolean): void {
    this.darkTheme = value;
    UserKnobs.setDarkTheme(value);
    ThemeManager.getInstance().apply();
  }

  /**
   * Developer mode: stops the running VPN extension on the spot (the same
   * action the tunnel detail page exposes via long-press on the Connect
   * button). Used to verify the bring-down path directly.
   */
  private stopExtensionNow(): void {
    const backend = AmneziaApp.getInstance().getBackend();
    if (backend instanceof GoBackend) {
      backend.stopDebugExtension().catch((e: Error) => {
        AppLog.error('AmneziaWG/Settings', 'Developer stop failed: ' + e.message);
      });
      AppLog.warn('AmneziaWG/Settings', 'Developer stop: VPN extension stopped');
      try {
        this.getUIContext().getPromptAction().showToast({ message: $r('app.string.debug_stop_toast') });
      } catch (e) {
        AppLog.warn('AmneziaWG/Settings', 'Toast failed: ' + (e as Error).message);
      }
    }
  }

  /** Persists the language choice, applies it to the resource bundle and
   *  restarts the app so every page re-resolves its resources.
   *
   *  Restart flow: mark a "relaunch" flag in the app's preferences, then
   *  restartApp() - the same UIAbility is reused as the destination window,
   *  so there is no second instance to race. EntryAbility consumes the flag
   *  (onCreate for the process-restart path, onNewWant for the hot-launch
   *  fallback) and reloads its content in the new language. The previous
   *  flow (startAbility + a blind 400ms terminateSelf) raced the new
   *  instance's onCreate: when the terminate landed while the new instance
   *  was still coming up, the process was torn down with it - the visible
   *  "flash" of the app closing. */
  private async applyLanguage(language: string): Promise<void> {
    this.appLanguage = language;
    try {
      await UserKnobs.setAppLanguage(language);
      // Apply immediately: the resource bundle is re-resolved on the next
      // cold start, and the running process gets the new configuration
      // pushed onto it (best effort) so the relaunch does not depend on it.
      const context = AmneziaApp.getInstance().getContext();
      await LanguageManager.getInstance().apply(context ?? undefined);
      if (context === null) {
        AppLog.warn(LANG_TAG, 'applyLanguage: no context, restart skipped');
        return;
      }
      await UserKnobs.setRelaunchRequested(true);
      const want: Want = {
        bundleName: context.abilityInfo.bundleName,
        abilityName: 'EntryAbility'
      };
      await context.restartApp(want);
      AppLog.info(LANG_TAG, 'applyLanguage: restartApp (' + language + ')');
    } catch (e) {
      AppLog.warn(LANG_TAG, 'applyLanguage failed: ' + (e as Error).message);
      // Fallback (restartApp can throw 801/16000065 on an older OS or a
      // non-focused ability): plain startAbility - the running instance
      // receives onNewWant and reloads its content with the new language.
      // Worst case the language applies on the next cold start.
      try {
        const context = AmneziaApp.getInstance().getContext();
        if (context !== null) {
          await UserKnobs.setRelaunchRequested(true);
          const want: Want = {
            bundleName: context.abilityInfo.bundleName,
            abilityName: 'EntryAbility'
          };
          await context.startAbility(want);
          AppLog.info(LANG_TAG, 'applyLanguage: startAbility fallback (' + language + ')');
        }
      } catch (e2) {
        AppLog.warn(LANG_TAG, 'applyLanguage fallback failed: ' + (e2 as Error).message);
      }
    }
  }

  private languageLabel(): ResourceStr {
    if (this.appLanguage === 'zh') return $r('app.string.language_zh');
    if (this.appLanguage === 'en') return $r('app.string.language_en');
    return $r('app.string.language_system');
  }

  /** Language picker (system default / Chinese / English). */
  private showLanguagePicker(): void {
    const options: string[] = ['system', 'zh', 'en'];
    this.getUIContext().getPromptAction().showActionMenu({
      title: this.languageLabel(),
      buttons: [
        { text: $r('app.string.language_system'), color: $r('app.color.text_primary') },
        { text: $r('app.string.language_zh'), color: $r('app.color.text_primary') },
        { text: $r('app.string.language_en'), color: $r('app.color.text_primary') }
      ]
    }).then((result) => {
      const choice: string | undefined = options[result.index];
      if (choice !== undefined && choice !== this.appLanguage) {
        this.applyLanguage(choice);
      }
    }).catch(() => {
      // dismissed
    });
  }

  build() {
    Column() {
      // Title bar
      PageHeader({
        title: $r('app.string.settings'),
        onBack: () => {
          this.getUIContext().getRouter().back();
        }
      })

      Scroll() {
        Column({ space: 14 }) {
          // Appearance card
          Column() {
            Text($r('app.string.section_appearance'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .padding({ left: 4, bottom: 6 })

            Column() {
              SettingToggle({
                label: $r('app.string.dark_theme'),
                description: $r('app.string.dark_theme_hint'),
                value: this.darkTheme,
                onChange: (value: boolean) => {
                  this.applyTheme(value);
                }
              })
            }
            .width('100%')
            .borderRadius(CARD_RADIUS)
            .backgroundColor($r('app.color.surface'))
          }

          // Developer card: the mode toggle (always visible, so turning it
          // off can never hide it) plus the "stop extension" debug action
          // (also reachable by long-pressing the Connect button on the
          // tunnel detail page).
          Column() {
            Text($r('app.string.section_developer'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .padding({ left: 4, bottom: 6 })

            Column() {
              SettingToggle({
                label: $r('app.string.developer_mode'),
                description: $r('app.string.developer_mode_hint'),
                value: this.developerMode,
                onChange: (value: boolean) => {
                  this.developerMode = value;
                  UserKnobs.setDeveloperMode(value);
                }
              })

              if (this.developerMode) {
                Divider()
                  .color($r('app.color.divider'))
                  .margin({ left: 16, right: 16 })

                SettingItem({
                  label: $r('app.string.stop_extension'),
                  description: $r('app.string.stop_extension_hint'),
                  hasDescription: true,
                  onItemClick: () => {
                    this.stopExtensionNow();
                  }
                })
              }
            }
            .width('100%')
            .borderRadius(CARD_RADIUS)
            .backgroundColor($r('app.color.surface'))
          }

          // Language card
          Column() {
            Text($r('app.string.section_language'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .padding({ left: 4, bottom: 6 })

            Column() {
              SettingItem({
                label: $r('app.string.language'),
                description: $r('app.string.language_hint'),
                hasDescription: true,
                value: this.languageLabel(),
                hasValue: true,
                onItemClick: () => {
                  this.showLanguagePicker();
                }
              })
            }
            .width('100%')
            .borderRadius(CARD_RADIUS)
            .backgroundColor($r('app.color.surface'))
          }

          // About card
          Column() {
            Text($r('app.string.section_about'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .padding({ left: 4, bottom: 6 })

            Column() {
              SettingItem({
                label: $r('app.string.version'),
                value: this.versionName,
                hasValue: true
              })

              Divider()
                .color($r('app.color.divider'))
                .margin({ left: 16, right: 16 })

              SettingItem({
                label: $r('app.string.log_viewer'),
                onItemClick: () => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/LogViewer' });
                }
              })
            }
            .width('100%')
            .borderRadius(CARD_RADIUS)
            .backgroundColor($r('app.color.surface'))
          }
        }
        .width('100%')
        .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 4, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }
}

@ComponentV2
struct SettingToggle {
  @Param label: ResourceStr = '';
  @Param description: ResourceStr = '';
  @Param value: boolean = false;
  @Param onChange: (value: boolean) => void = () => {};

  build() {
    Row() {
      Column() {
        Text(this.label)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))

        Text(this.description)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: this.value })
        .selectedColor($r('app.color.primary'))
        .onChange((isOn: boolean) => {
          this.onChange(isOn);
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
  }
}

@ComponentV2
struct SettingItem {
  @Param label: ResourceStr = '';
  @Param description: ResourceStr = '';
  @Param hasDescription: boolean = false;
  /** @Param (not a plain member): a plain member keeps the value captured at
   *  creation - the 2026-12-17 bug where the language label stayed on
   *  "System default" after loadPreferences() updated the state. */
  @Param value: ResourceStr = '';
  @Param hasValue: boolean = false;
  @Param onItemClick: () => void = () => {};

  build() {
    Row() {
      Column() {
        Text(this.label)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))

        if (this.hasDescription) {
          Text(this.description)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .margin({ top: 2 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.hasValue) {
        Text(this.value)
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      } else {
        Text('›')
          .fontSize(20)
          .fontColor($r('app.color.text_hint'))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .onClick(() => {
      this.onItemClick();
    })
  }
}
