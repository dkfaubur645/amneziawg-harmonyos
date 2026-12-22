/**
 * EntryAbility - main entry point for the HarmonyOS app.
 * Ported from the Android manifest's MainActivity + Application.kt.
 */

import { UIAbility, AbilityConstant, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AmneziaApp } from '../AmneziaApp';
import { ThemeManager } from '../util/ThemeManager';
import { LanguageManager } from '../util/LanguageManager';
import { UserKnobs } from '../util/UserKnobs';

const TAG = 'AmneziaWG/EntryAbility';

export default class EntryAbility extends UIAbility {
  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    hilog.info(0x0000, TAG, 'Ability onCreate');
    // Apply the stored app language (zh/en/system) before the first frame.
    // The preferences store is opened here first: AmneziaApp.init() runs
    // later (it also initializes the tunnel manager and native module), and
    // without this the language lookup below would always hit the
    // "not initialized" fallback and resolve to 'system' - which is exactly
    // what kept the UI on Chinese after a language change.
    try {
      await UserKnobs.init(this.context);
    } catch (e) {
      hilog.warn(0x0000, TAG, 'UserKnobs early init failed: %{public}s', (e as Error).message);
    }
    await LanguageManager.getInstance().apply(this.context);
    // Consume the one-shot relaunch flag (set by Settings.applyLanguage right
    // before restartApp/startAbility) so it never lingers: the restartApp
    // path restarts the process, and onWindowStageCreate below loads the
    // content fresh anyway. The flag's real work is the hot-launch variant
    // (onNewWant). Consuming it here also keeps the flag from triggering a
    // spurious reload on the NEXT relaunch.
    await this.consumeRelaunchFlag();
    const app = AmneziaApp.getInstance();
    ThemeManager.getInstance().setContext(this.context);
    try {
      await app.init(this.context);
    } catch (e) {
      hilog.error(0x0000, TAG, 'Failed to init: %{public}s', (e as Error).message);
    }
  }

  /**
   * Hot relaunch (startAbility against the same singleton ability while the
   * process is still alive - the restartApp fallback): the running instance
   * delivers its content here. Re-apply the language (the resource bundle
   * was switched while this instance was running) and, when the relaunch
   * flag was set, reload the content on the reused window stage. A plain
   * hot launch (tapping the launcher icon over a backgrounded app) carries
   * no flag and keeps its page stack.
   */
  async onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    hilog.info(0x0000, TAG, 'onNewWant');
    await LanguageManager.getInstance().apply(this.context);
    if (await this.consumeRelaunchFlag()) {
      this.reloadContent();
    }
  }

  /** Reads and clears the one-shot relaunch flag (false when the store is
   *  not initialized yet - a cold start before init would then simply miss
   *  a relaunch that was requested before the first frame, which cannot
   *  happen in practice: the flag is only set from a running Settings page). */
  private async consumeRelaunchFlag(): Promise<boolean> {
    try {
      const requested = await UserKnobs.getRelaunchRequested();
      if (requested) {
        await UserKnobs.setRelaunchRequested(false);
      }
      return requested;
    } catch (e) {
      return false;
    }
  }

  /** (Re)load the Index page into this ability's window stage. */
  private reloadContent(): void {
    const stage = this.windowStage;
    if (stage === null) {
      hilog.warn(0x0000, TAG, 'reloadContent: no window stage');
      return;
    }
    stage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'Failed to load content: %{public}d', err.code);
      }
    });
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(0x0000, TAG, 'WindowStageCreate');
    this.windowStage = windowStage;
    // Apply the stored theme (dark/light) before the first frame renders, so
    // the start window and pages match the setting.
    ThemeManager.getInstance().apply();
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'Failed to load content: %{public}d', err.code);
      }
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, 'WindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x0000, TAG, 'Foreground');
  }

  onBackground(): void {
    hilog.info(0x0000, TAG, 'Background');
  }

  /** The window stage captured in onWindowStageCreate, used by onNewWant. */
  private windowStage: window.WindowStage | null = null;
}
