/**
 * ErrorMessages - maps exceptions to localized, human-readable messages.
 * Ported from ui/src/main/java/org/amnezia/awg/util/ErrorMessages.kt.
 *
 * Android used Resources.getString + R.string maps and Throwable introspection.
 * HarmonyOS uses resourceManager.getStringByNameSync and `instanceof` checks
 * over the ported exception classes (BadConfigException, BackendException)
 * plus plain Error fallbacks.
 *
 * Call `ErrorMessages.init(context)` once during app init.
 */

import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BadConfigException, BadConfigSection, BadConfigLocation, BadConfigReason } from '../config/Interface';
import { BackendException, BackendExceptionReason } from '../backend/Backend';
import { ParseException } from '../config/InetAddresses';
import { InetEndpoint } from '../config/InetEndpoint';
import { InetNetwork } from '../config/InetNetwork';

export class ErrorMessages {
  private static rm: resourceManager.ResourceManager | null = null;
  private static readonly DOMAIN: number = 0x0001;
  private static readonly TAG: string = 'AmneziaWG/ErrorMessages';

  static init(context: common.UIAbilityContext): void {
    ErrorMessages.rm = context.resourceManager;
  }

  private static res(): resourceManager.ResourceManager {
    if (ErrorMessages.rm === null) {
      throw new Error('ErrorMessages not initialized');
    }
    return ErrorMessages.rm;
  }

  /**
   * getStringByNameSync wrapper. The sync API is annotated @throws (401 /
   * 9001003 / 9001004 / 9001006), which makes the ArkTS linter demand
   * special handling at every call site; every key used here is a compile-time
   * constant present in base/zh_CN/en_US, so the failure mode is a programming
   * error - fall back to the key itself and keep the call sites clean.
   */
  private static str(rm: resourceManager.ResourceManager, name: string): string {
    try {
      return rm.getStringByNameSync(name);
    } catch (e) {
      hilog.warn(ErrorMessages.DOMAIN, ErrorMessages.TAG,
        'getStringByNameSync(%{public}s) failed: %{public}s', name, (e as Error).message);
      return name;
    }
  }

  /**
   * Localized message for a throwable (or null).
   */
  static get(throwable: Error | null): string {
    const rm = ErrorMessages.res();
    if (throwable === null) {
      return ErrorMessages.str(rm, 'unknown_error');
    }
    const rootCause = ErrorMessages.rootCause(throwable);

    if (rootCause instanceof BadConfigException) {
      const bce = rootCause;
      const reason = ErrorMessages.badConfigReason(rm, bce);
      const sectionName = ErrorMessages.sectionName(bce.section);
      let contextStr: string;
      if (bce.location === BadConfigLocation.TOP_LEVEL) {
        contextStr = ErrorMessages.str(rm, 'bad_config_context_top_level').replace('%s', sectionName);
      } else {
        contextStr = ErrorMessages.str(rm, 'bad_config_context')
          .replace('%1$s', sectionName)
          .replace('%2$s', ErrorMessages.locationName(bce.location));
      }
      const explanation = ErrorMessages.badConfigExplanation(rm, bce);
      const head = ErrorMessages.str(rm, 'bad_config_error')
        .replace('%1$s', reason)
        .replace('%2$s', contextStr);
      return head + explanation;
    }

    if (rootCause instanceof BackendException) {
      const be = rootCause;
      const template = ErrorMessages.str(rm, ErrorMessages.backendReasonString(be.reason));
      return ErrorMessages.formatArgs(template, be.format);
    }

    // Plain Error: use its message if present, else a generic wrapper.
    if (rootCause.message !== undefined && rootCause.message.length > 0) {
      return rootCause.message;
    }
    return ErrorMessages.str(rm, 'generic_error').replace('%s', rootCause.name);
  }

  // ------------------------------------------------------------------
  // BadConfigException helpers
  // ------------------------------------------------------------------

  private static badConfigReason(rm: resourceManager.ResourceManager, bce: BadConfigException): string {
    // KeyFormatException / ParseException are surfaced as plain Error with a
    // "KeyFormatException: <format> <type>" message in the ArkTS port; detect
    // them by message prefix.
    const cause = ErrorMessages.causeOfBadConfig(bce);
    if (cause !== null && cause.message.startsWith('KeyFormatException:')) {
      const detail = cause.message.substring('KeyFormatException:'.length).trim();
      // detail is "<format> <type>", e.g. "base64 length" or "hex contents".
      const parts = detail.split(' ');
      const format = parts.length > 0 ? parts[0] : 'base64';
      const type = parts.length > 1 ? parts[1] : 'length';
      if (type === 'length') {
        return ErrorMessages.str(rm, 'key_length_explanation_' + format).replace(/^:\s*/, '');
      }
      return ErrorMessages.str(rm, 'key_contents_error');
    }
    const parseCause = cause instanceof ParseException ? cause : null;
    if (parseCause !== null) {
      const pe = parseCause;
      const typeStr = ErrorMessages.str(rm, ErrorMessages.parseClassString(pe.parsingClass));
      return ErrorMessages.str(rm, 'parse_error_reason')
        .replace('%1$s', typeStr)
        .replace('%2$s', pe.parsingValue ?? '');
    }
    return ErrorMessages.str(rm, ErrorMessages.badConfigReasonString(bce.reason))
      .replace('%s', bce.format ?? '');
  }

  private static badConfigExplanation(rm: resourceManager.ResourceManager, bce: BadConfigException): string {
    const cause = ErrorMessages.causeOfBadConfig(bce);
    if (cause !== null && cause.message.startsWith('KeyFormatException:')) {
      const detail = cause.message.substring('KeyFormatException:'.length).trim();
      const parts = detail.split(' ');
      const format = parts.length > 0 ? parts[0] : 'base64';
      const type = parts.length > 1 ? parts[1] : 'length';
      if (type === 'length') {
        return ErrorMessages.str(rm, 'key_length_explanation_' + format);
      }
      return '';
    }
    const parseCause = cause instanceof ParseException ? cause : null;
    if (parseCause !== null) {
      const pe = parseCause;
      if (pe.message !== undefined && pe.message.length > 0) {
        return ': ' + pe.message;
      }
      return '';
    }
    if (bce.location === BadConfigLocation.LISTEN_PORT) {
      return ErrorMessages.str(rm, 'bad_config_explanation_udp_port');
    }
    if (bce.location === BadConfigLocation.MTU) {
      return ErrorMessages.str(rm, 'bad_config_explanation_positive_number');
    }
    if (bce.location === BadConfigLocation.PERSISTENT_KEEPALIVE) {
      return ErrorMessages.str(rm, 'bad_config_explanation_pka');
    }
    return '';
  }

  private static badConfigReasonString(reason: BadConfigReason): string {
    switch (reason) {
      case BadConfigReason.INVALID_KEY: return 'bad_config_reason_invalid_key';
      case BadConfigReason.INVALID_VALUE: return 'bad_config_reason_invalid_value';
      case BadConfigReason.MISSING_ATTRIBUTE: return 'bad_config_reason_missing_attribute';
      case BadConfigReason.MISSING_SECTION: return 'bad_config_reason_missing_section';
      case BadConfigReason.SYNTAX_ERROR: return 'bad_config_reason_syntax_error';
      case BadConfigReason.UNKNOWN_ATTRIBUTE: return 'bad_config_reason_unknown_attribute';
      case BadConfigReason.UNKNOWN_SECTION: return 'bad_config_reason_unknown_section';
      default: return 'bad_config_reason_invalid_value';
    }
  }

  private static sectionName(section: BadConfigSection): string {
    switch (section) {
      case BadConfigSection.CONFIG: return 'config';
      case BadConfigSection.INTERFACE: return 'interface';
      case BadConfigSection.PEER: return 'peer';
      default: return 'config';
    }
  }

  private static locationName(location: BadConfigLocation): string {
    switch (location) {
      case BadConfigLocation.PRIVATE_KEY: return 'PrivateKey';
      case BadConfigLocation.ADDRESS: return 'Address';
      case BadConfigLocation.DNS: return 'DNS';
      case BadConfigLocation.LISTEN_PORT: return 'ListenPort';
      case BadConfigLocation.MTU: return 'MTU';
      case BadConfigLocation.INCLUDED_APPLICATIONS: return 'IncludedApplications';
      case BadConfigLocation.JUNK_PACKET_COUNT: return 'Jc';
      case BadConfigLocation.JUNK_PACKET_MIN_SIZE: return 'Jmin';
      case BadConfigLocation.JUNK_PACKET_MAX_SIZE: return 'Jmax';
      case BadConfigLocation.INIT_PACKET_JUNK_SIZE: return 'S1';
      case BadConfigLocation.RESPONSE_PACKET_JUNK_SIZE: return 'S2';
      case BadConfigLocation.COOKIE_REPLY_PACKET_JUNK_SIZE: return 'S3';
      case BadConfigLocation.TRANSPORT_PACKET_JUNK_SIZE: return 'S4';
      case BadConfigLocation.INIT_PACKET_MAGIC_HEADER: return 'H1';
      case BadConfigLocation.RESPONSE_PACKET_MAGIC_HEADER: return 'H2';
      case BadConfigLocation.UNDERLOAD_PACKET_MAGIC_HEADER: return 'H3';
      case BadConfigLocation.TRANSPORT_PACKET_MAGIC_HEADER: return 'H4';
      case BadConfigLocation.SPECIAL_JUNK_I1: return 'I1';
      case BadConfigLocation.SPECIAL_JUNK_I2: return 'I2';
      case BadConfigLocation.SPECIAL_JUNK_I3: return 'I3';
      case BadConfigLocation.SPECIAL_JUNK_I4: return 'I4';
      case BadConfigLocation.SPECIAL_JUNK_I5: return 'I5';
      case BadConfigLocation.HEADER_PROTECTION_KEY: return 'HeaderProtectionKey';
      case BadConfigLocation.ALLOWED_IPS: return 'AllowedIPs';
      case BadConfigLocation.ENDPOINT: return 'Endpoint';
      case BadConfigLocation.PERSISTENT_KEEPALIVE: return 'PersistentKeepalive';
      case BadConfigLocation.PUBLIC_KEY: return 'PublicKey';
      case BadConfigLocation.PRE_SHARED_KEY: return 'PresharedKey';
      default: return 'TopLevel';
    }
  }

  // ------------------------------------------------------------------
  // Backend reason maps
  // ------------------------------------------------------------------

  private static backendReasonString(reason: BackendExceptionReason): string {
    switch (reason) {
      case BackendExceptionReason.UNKNOWN_KERNEL_MODULE_NAME: return 'module_version_error';
      case BackendExceptionReason.AWG_QUICK_CONFIG_ERROR_CODE: return 'tunnel_config_error';
      case BackendExceptionReason.TUNNEL_MISSING_CONFIG: return 'no_config_error';
      case BackendExceptionReason.VPN_NOT_AUTHORIZED: return 'vpn_not_authorized_error';
      case BackendExceptionReason.UNABLE_TO_START_VPN: return 'vpn_start_error';
      case BackendExceptionReason.TUN_CREATION_ERROR: return 'tun_create_error';
      case BackendExceptionReason.GO_ACTIVATION_ERROR_CODE: return 'tunnel_on_error';
      case BackendExceptionReason.DNS_RESOLUTION_FAILURE: return 'tunnel_dns_failure';
      default: return 'unknown_error';
    }
  }

  private static parseClassString(parsingClass: string | null): string {
    if (parsingClass === null) {
      return 'parse_error_generic';
    }
    if (parsingClass === 'InetEndpoint') return 'parse_error_inet_endpoint';
    if (parsingClass === 'InetNetwork') return 'parse_error_inet_network';
    if (parsingClass === 'Number') return 'parse_error_integer';
    return 'parse_error_inet_address';
  }

  // ------------------------------------------------------------------
  // Misc
  // ------------------------------------------------------------------

  /**
   * Fill a resource template with positional args. Supports %s, %d, %.2f and
   * Java-style %1$s / %2$s indices (args consumed in order of first appearance).
   */
  private static formatArgs(template: string, args: (string | number)[]): string {
    let out = template;
    // Handle indexed placeholders first (%1$s, %2$d, ...).
    if (/%\d+\$[sdf]/.test(out)) {
      // Replace each indexed placeholder with the arg at (index-1).
      out = out.replace(/%\d+\$[sdf]/g, (match: string) => {
        const idx = parseInt(match.substring(1, match.indexOf('$')), 10) - 1;
        return (idx >= 0 && idx < args.length) ? String(args[idx]) : match;
      });
      return out;
    }
    // Otherwise consume args in order for each simple placeholder.
    let i = 0;
    out = out.replace(/%(\.\d+)?[sdf]/g, (match: string) => {
      if (i < args.length) {
        const a = args[i++];
        if (match.indexOf('.2f') >= 0 || match.indexOf('.1f') >= 0) {
          return Number(a).toFixed(2);
        }
        return String(a);
      }
      return match;
    });
    return out;
  }

  /**
   * The `.cause` of an error, if any. Errors carry `cause?: Error` but ArkTS
   * rejects intersection types and unknown casts, so the value is read through
   * a record and narrowed with instanceof. Overloads accept the exception
   * classes (structural typing is not supported in ArkTS).
   */
  private static causeOf(e: Error): Error | null {
    const raw = (e as object as Record<string, Object>)['cause'];
    if (raw instanceof Error) {
      return raw;
    }
    return null;
  }

  private static causeOfBadConfig(e: BadConfigException): Error | null {
    const raw = (e as object as Record<string, Object>)['cause'];
    if (raw instanceof Error) {
      return raw;
    }
    return null;
  }

  private static rootCause(throwable: Error): Error {
    let cause = throwable;
    while (true) {
      if (cause instanceof BadConfigException || cause instanceof BackendException) {
        break;
      }
      const next = ErrorMessages.causeOf(cause);
      if (next === null) {
        break;
      }
      cause = next;
    }
    return cause;
  }
}