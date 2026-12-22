/**
 * ThemeManager - resolves the active UI theme and applies it to the window.
 *
 * The dark-theme setting in UserKnobs decides between the base and `dark`
 * color qualifier folders:
 *
 *   - `apply()` calls context.setColorMode() (ConfigurationConstant.ColorMode)
 *     so $r('app.color.*') resolves against resources/dark automatically, and
 *     tints the system bars to match.
 *
 * Call apply() from EntryAbility.onWindowStageCreate and again whenever the
 * user flips the switch in Settings.
 */

import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { UserKnobs } from './UserKnobs';
import { AppLog } from './AppLog';

const TAG = 'AmneziaWG/Theme';

const LIGHT_BAR_BG = '#FFF4F5F7';
const LIGHT_BAR_CONTENT = '#DD000000';
const DARK_BAR_BG = '#FF0E1116';
const DARK_BAR_CONTENT = '#E6FFFFFF';

export class ThemeManager {
  private static instance: ThemeManager | null = null;
  private context: common.UIAbilityContext | null = null;

  static getInstance(): ThemeManager {
    if (ThemeManager.instance === null) {
      ThemeManager.instance = new ThemeManager();
    }
    return ThemeManager.instance;
  }

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  /** Read the stored preference and apply the theme. */
  async apply(): Promise<void> {
    let dark = false;
    try {
      dark = await UserKnobs.getDarkTheme();
    } catch {
      // Preferences not initialized yet; fall back to light.
    }

    // Switch the resource qualifier ($r('app.color.*') -> base/dark).
    if (this.context !== null) {
      try {
        this.context.setColorMode(dark
          ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
          : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } catch (e) {
        AppLog.warn(TAG, 'setColorMode failed: ' + (e as Error).message);
      }
    }

    // Tint the system bars to match.
    try {
      const win = this.getMainWindow();
      if (win !== null) {
        await win.setWindowSystemBarProperties({
          statusBarColor: dark ? DARK_BAR_BG : LIGHT_BAR_BG,
          statusBarContentColor: dark ? DARK_BAR_CONTENT : LIGHT_BAR_CONTENT,
          navigationBarColor: dark ? DARK_BAR_BG : LIGHT_BAR_BG,
          navigationBarContentColor: dark ? DARK_BAR_CONTENT : LIGHT_BAR_CONTENT
        });
      }
    } catch (e) {
      AppLog.warn(TAG, 'Failed to apply window theme: ' + (e as Error).message);
    }
    AppLog.info(TAG, 'Theme applied: ' + (dark ? 'dark' : 'light'));
  }

  private getMainWindow(): window.Window | null {
    if (this.context === null) return null;
    try {
      return this.context.windowStage.getMainWindowSync();
    } catch {
      return null;
    }
  }
}
