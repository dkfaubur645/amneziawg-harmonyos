/**
 * QuantityFormatter - human-readable byte counts and "time ago" strings.
 * Ported from ui/src/main/java/org/amnezia/awg/util/QuantityFormatter.kt.
 *
 * Android used ICU MeasureFormat/ListFormatter; HarmonyOS has neither, so the
 * duration parts are joined manually and the strings come from resources.
 */

import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

export class QuantityFormatter {
  private static context: common.UIAbilityContext | null = null;
  private static readonly DOMAIN: number = 0x0001;
  private static readonly TAG: string = 'AmneziaWG/QuantityFormatter';

  static init(context: common.UIAbilityContext): void {
    QuantityFormatter.context = context;
  }

  private static ctx(): common.UIAbilityContext {
    if (QuantityFormatter.context === null) {
      throw new Error('QuantityFormatter not initialized');
    }
    return QuantityFormatter.context;
  }

  /**
   * getStringByNameSync wrapper. The sync API is annotated @throws, which
   * makes the ArkTS linter demand special handling at every call site; every
   * key used here is a compile-time constant present in base/zh_CN/en_US, so
   * the failure mode is a programming error - fall back to the key itself.
   */
  private static str(name: string): string {
    try {
      return QuantityFormatter.ctx().resourceManager.getStringByNameSync(name);
    } catch (e) {
      hilog.warn(QuantityFormatter.DOMAIN, QuantityFormatter.TAG,
        'getStringByNameSync(%{public}s) failed: %{public}s', name, (e as Error).message);
      return name;
    }
  }

  /**
   * Format a byte count using the transfer_* resources
   * (%d B / %.2f KiB / %.2f MiB / %.2f GiB / %.2f TiB).
   */
  static async formatBytes(bytes: number): Promise<string> {
    const context = QuantityFormatter.ctx();
    const r = context.resourceManager;
    if (bytes < 1024) {
      return QuantityFormatter.str('transfer_bytes').replace('%d', bytes.toString());
    } else if (bytes < 1024 * 1024) {
      return QuantityFormatter.float(QuantityFormatter.str('transfer_kibibytes'), bytes / 1024.0);
    } else if (bytes < 1024 * 1024 * 1024) {
      return QuantityFormatter.float(QuantityFormatter.str('transfer_mibibytes'), bytes / (1024.0 * 1024.0));
    } else if (bytes < 1024 * 1024 * 1024 * 1024) {
      return QuantityFormatter.float(QuantityFormatter.str('transfer_gibibytes'), bytes / (1024.0 * 1024.0 * 1024.0));
    }
    return QuantityFormatter.float(QuantityFormatter.str('transfer_tibibytes'),
      bytes / (1024.0 * 1024.0 * 1024.0) / 1024.0);
  }

  /** Replace a single %.2f placeholder with a 2-decimal number. */
  private static float(template: string, value: number): string {
    return template.replace(/%\.\d+f/, value.toFixed(2));
  }

  /**
   * Format an epoch-millis timestamp as "Xd Xh Xm Xs ago" using the
   * latest_handshake_ago resource ("%s ago") and the unit resources
   * (time_days/time_hours/time_minutes/time_seconds, localized: "days"/"天"...).
   */
  static async formatEpochAgo(epochMillis: number): Promise<string> {
    const context = QuantityFormatter.ctx();
    let span = Math.floor((Date.now() - epochMillis) / 1000);
    if (span <= 0) {
      return QuantityFormatter.str('time_now');
    }
    const parts: string[] = [];
    if (span >= 24 * 60 * 60) {
      const v = Math.floor(span / (24 * 60 * 60));
      parts.push(v + ' ' + QuantityFormatter.unit('time_days', v === 1 ? 'day' : 'days'));
      span -= v * (24 * 60 * 60);
    }
    if (span >= 60 * 60) {
      const v = Math.floor(span / (60 * 60));
      parts.push(v + ' ' + QuantityFormatter.unit('time_hours', v === 1 ? 'hr' : 'hrs'));
      span -= v * (60 * 60);
    }
    if (span >= 60) {
      const v = Math.floor(span / 60);
      parts.push(v + ' ' + QuantityFormatter.unit('time_minutes', v === 1 ? 'min' : 'mins'));
      span -= v * 60;
    }
    if (span > 0) {
      parts.push(span + ' ' + QuantityFormatter.unit('time_seconds', span === 1 ? 'sec' : 'secs'));
    }
    const joined = parts.join(', ');
    const template = QuantityFormatter.str('latest_handshake_ago');
    return template.replace('%s', joined);
  }

  /**
   * Localized time-unit label; falls back to `fallback` when the resource is
   * missing (an older resource bundle) or fails to resolve.
   */
  private static unit(name: string, fallback: string): string {
    try {
      return QuantityFormatter.ctx().resourceManager.getStringByNameSync(name);
    } catch (e) {
      return fallback;
    }
  }
}
