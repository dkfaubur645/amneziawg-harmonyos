/**
 * VpnExtensionBridge - the cross-process protocol between the GoBackend
 * (main process) and the VpnExtensionAbility (a separate process).
 *
 * Architecture (OfficeNetwork-verified pattern; the AmneziaWG port moves the
 * whole tunnel bring-up into the extension process):
 *
 *   - The tun fd returned by VpnConnection.create() is an fd of the EXTENSION
 *     process. An fd integer is only meaningful inside the process whose fd
 *     table it came from (the old TunnelHandoff comment claiming the fds
 *     "survive the process boundary like detachFd()" was wrong: on Android
 *     the VpnService is an in-process nested class, here it is not). So the
 *     extension creates the tunnel, runs awgTurnOn() itself and owns the
 *     whole libwg-go session; the main process only orchestrates and renders.
 *
 *   - The config travels as JSON in startVpnExtensionAbility(want.parameters)
 *     AND is persisted to preferences beforehand: after the system VPN
 *     authorization dialog the extension is restarted with a parameter-less
 *     want, so it recovers the config from the store (OfficeNetwork
 *     ServerStore pattern).
 *
 *   - State flows back through CommonEvents (a static class cannot cross the
 *     process boundary; emitter cannot either) - OfficeNetwork VpnEvents
 *     pattern - and statistics are pulled on demand (main process publishes
 *     STATS_QUERY, the extension answers with a STATS_REPLY carrying the
 *     awgGetConfig() dump).
 *
 * Only one VPN connection is supported system-wide at a time, mirroring
 * Android's single GoBackend.VpnService.
 */

import { vpnExtension } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { InetAddr } from '../config/InetAddresses';

// ============================================================================
// CommonEvents protocol
// ============================================================================

/** Event name published by the extension process (subscribed in main). */
export const VPN_STATE_EVENT: string = 'org.amnezia.awg.VPN_STATE';
/** Event name published by the main process (subscribed in the extension). */
export const VPN_STATS_QUERY_EVENT: string = 'org.amnezia.awg.VPN_STATS_QUERY';
/** Event name published by the extension process (subscribed in main). */
export const VPN_STATS_REPLY_EVENT: string = 'org.amnezia.awg.VPN_STATS_REPLY';

/** State codes carried by VPN_STATE_EVENT (OfficeNetwork VpnEvents pattern). */
export const CODE_TUNNEL_CREATING: number = 1;
export const CODE_TUNNEL_CREATED: number = 2;
export const CODE_GO_TURNING_ON: number = 3;
export const CODE_CONNECTED: number = 4;
export const CODE_DISCONNECTED: number = 5;
export const CODE_ERROR: number = 6;

/**
 * Payload of a state event, serialized as JSON into the event `data` field
 * (parameters only carry numbers/strings). `connectId` is the session epoch
 * assigned by the main process; stale sessions (a slow DISCONNECT from a torn
 * down run) are filtered by comparing it against the current epoch.
 */
export interface VpnStateEvent {
  code: number;
  detail: string;
  connectId: number;
  tunnelName: string;
  handle: number;
  tunFd: number;
}

/**
 * Parses an event `data` JSON blob; returns null on malformed input.
 */
export function parseStateEvent(raw: string): VpnStateEvent | null {
  if (raw.length === 0) return null;
  try {
    const obj = JSON.parse(raw) as Record<string, Object>;
    const code = obj['code'];
    const connectId = obj['connectId'];
    if (typeof code !== 'number') return null;
    return {
      code: code,
      detail: typeof obj['detail'] === 'string' ? (obj['detail'] as string) : '',
      connectId: typeof connectId === 'number' ? (connectId as number) : -1,
      tunnelName: typeof obj['tunnelName'] === 'string' ? (obj['tunnelName'] as string) : '',
      handle: typeof obj['handle'] === 'number' ? (obj['handle'] as number) : -1,
      tunFd: typeof obj['tunFd'] === 'number' ? (obj['tunFd'] as number) : -1
    };
  } catch {
    return null;
  }
}

// ============================================================================
// VpnConfig wire shape (plain interfaces: JSON.parse produces no class)
// ============================================================================

export interface NetAddressJson {
  address: string;
  family?: number;
}

export interface LinkAddressJson {
  address: NetAddressJson;
  prefixLength: number;
}

export interface RouteInfoJson {
  interface: string;
  destination: LinkAddressJson;
  gateway: NetAddressJson;
  hasGateway: boolean;
  isDefaultRoute: boolean;
}

export interface VpnConfigJson {
  addresses: LinkAddressJson[];
  routes?: RouteInfoJson[];
  dnsAddresses?: string[];
  mtu?: number;
  isIPv4Accepted?: boolean;
  isIPv6Accepted?: boolean;
  isBlocking?: boolean;
  trustedApplications?: string[];
  blockedApplications?: string[];
}

/** JSON keys of the `parameters` field of the start/stop Want. */
export class VpnParam {
  static readonly CONFIG = 'awgConfig';
  static readonly CONNECT_ID = 'awgConnectId';
  static readonly TUNNEL_NAME = 'awgTunnelName';
  static readonly SETTINGS = 'awgSettings';
}

/**
 * Rebuilds a VpnConnection.create() config object from its JSON wire form.
 * Shared by the extension (want parameters) and the store recovery path.
 * (VpnConfig/LinkAddress/RouteInfo live in the vpnExtension namespace of
 * @kit.NetworkKit, not in the connection namespace.)
 */
export function buildVpnConfigFromJson(json: VpnConfigJson): vpnExtension.VpnConfig {
  const addresses: vpnExtension.LinkAddress[] = [];
  for (const link of json.addresses) {
    addresses.push({
      address: { address: link.address.address, family: link.address.family ?? 1 },
      prefixLength: link.prefixLength
    });
  }
  const routes: vpnExtension.RouteInfo[] = [];
  if (json.routes !== undefined) {
    for (const route of json.routes) {
      routes.push({
        interface: route.interface,
        destination: {
          address: { address: route.destination.address.address, family: route.destination.address.family ?? 1 },
          prefixLength: route.destination.prefixLength
        },
        gateway: { address: route.gateway.address, family: route.gateway.family ?? 1 },
        hasGateway: route.hasGateway,
        isDefaultRoute: route.isDefaultRoute
      });
    }
  }
  return {
    addresses: addresses,
    routes: routes,
    dnsAddresses: json.dnsAddresses ?? [],
    mtu: json.mtu ?? 1280,
    isIPv4Accepted: json.isIPv4Accepted ?? true,
    isIPv6Accepted: json.isIPv6Accepted ?? false,
    isBlocking: json.isBlocking ?? true,
    trustedApplications: json.trustedApplications ?? [],
    blockedApplications: json.blockedApplications ?? []
  };
}

// ============================================================================
// Preferences store (config recovery for the parameter-less restart)
// ============================================================================

const STORE_NAME = 'awg_vpn_store';
const KEY_CONFIG_JSON = 'vpnConfigJson';
const KEY_TUNNEL_NAME = 'tunnelName';
const KEY_CONNECT_ID = 'connectId';
const KEY_STATE_CODE = 'stateCode';
const KEY_SETTINGS = 'goSettings';

const DOMAIN: number = 0x0001;
const TAG: string = 'AmneziaWG/VpnBridge';

export class VpnConfigStore {
  private prefs: preferences.Preferences | null = null;

  /** Bind to a context; safe to call multiple times. */
  init(context: common.Context): void {
    if (this.prefs !== null) {
      return;
    }
    try {
      const options: preferences.Options = { name: STORE_NAME };
      this.prefs = preferences.getPreferencesSync(context, options);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'store init failed: %{public}s', JSON.stringify(err));
    }
  }

  /**
   * Persists the connect target BEFORE the extension is started: the system
   * restarts it with a parameter-less want after the VPN authorization dialog,
   * and the extension process then recovers the target from this store.
   * Flushed synchronously so the extension process reads the latest values.
   */
  saveConnectTarget(configJson: string, settings: string, tunnelName: string, connectId: number): void {
    if (this.prefs === null) return;
    try {
      this.prefs.putSync(KEY_CONFIG_JSON, configJson);
      this.prefs.putSync(KEY_SETTINGS, settings);
      this.prefs.putSync(KEY_TUNNEL_NAME, tunnelName);
      this.prefs.putSync(KEY_CONNECT_ID, connectId);
      this.prefs.flushSync();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'save connect target failed: %{public}s', JSON.stringify(err));
    }
  }

  /** Loads the persisted VpnConfig JSON; '' when nothing stored yet. */
  loadConfigJson(): string {
    if (this.prefs === null) return '';
    try {
      const raw: preferences.ValueType = this.prefs.getSync(KEY_CONFIG_JSON, '');
      return typeof raw === 'string' ? raw : '';
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'load config failed: %{public}s', JSON.stringify(err));
      return '';
    }
  }

  /** Loads the persisted tunnel name; '' when nothing stored yet. */
  loadTunnelName(): string {
    if (this.prefs === null) return '';
    try {
      const raw: preferences.ValueType = this.prefs.getSync(KEY_TUNNEL_NAME, '');
      return typeof raw === 'string' ? raw : '';
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'load tunnel name failed: %{public}s', JSON.stringify(err));
      return '';
    }
  }

  /**
   * Loads the persisted libwg-go settings string (the awg userspace config:
   * private key, peers, junk parameters). Only the main process can build it
   * (it holds the parsed Config), so it travels alongside the VpnConfig JSON.
   */
  loadSettings(): string {
    if (this.prefs === null) return '';
    try {
      const raw: preferences.ValueType = this.prefs.getSync(KEY_SETTINGS, '');
      return typeof raw === 'string' ? raw : '';
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'load settings failed: %{public}s', JSON.stringify(err));
      return '';
    }
  }

  /** Loads the persisted session epoch; -1 when unset. */
  loadConnectId(): number {
    if (this.prefs === null) return -1;
    try {
      const raw: preferences.ValueType = this.prefs.getSync(KEY_CONNECT_ID, -1);
      return typeof raw === 'number' ? raw : -1;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'load connectId failed: %{public}s', JSON.stringify(err));
      return -1;
    }
  }

  /** Remembers the last state code the extension reported (crash forensics). */
  saveStateCode(code: number): void {
    if (this.prefs === null) return;
    try {
      this.prefs.putSync(KEY_STATE_CODE, code);
      this.prefs.flushSync();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'save state code failed: %{public}s', JSON.stringify(err));
    }
  }

  /** Loads the last state code the extension reported; -1 when unset. */
  loadStateCode(): number {
    if (this.prefs === null) return -1;
    try {
      const raw: preferences.ValueType = this.prefs.getSync(KEY_STATE_CODE, -1);
      return typeof raw === 'number' ? raw : -1;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'load state code failed: %{public}s', JSON.stringify(err));
      return -1;
    }
  }
}

/** Singleton store shared by the extension and (read-only) the main process. */
export const vpnConfigStore: VpnConfigStore = new VpnConfigStore();

// ============================================================================
// In-process handoff (main process only)
// ============================================================================

/** What the extension reports back after VpnConnection.create() resolves. */
export interface VpnCreateResult {
  fd: number;
  error: string | null;
}

/**
 * The main-process side of the bring-up: filled from the CODE_TUNNEL_CREATED /
 * CODE_CONNECTED / CODE_ERROR events while establishVpnTunnel() waits.
 */
export class TunnelHandoff {
  /** Set once the extension reported the tun fd (create() resolved). */
  static createResult: VpnCreateResult | null = null;
  /** Set once the extension reported awgTurnOn() success. */
  static turnOnHandle: number = -1;
  private static waiters: (() => void)[] = [];

  /**
   * Resolves once the extension has reported the create() result. Resolves
   * immediately if the result already arrived (the event can land before the
   * main process starts waiting).
   */
  static waitForCreate(): Promise<VpnCreateResult> {
    if (TunnelHandoff.createResult !== null) {
      return Promise.resolve(TunnelHandoff.createResult);
    }
    return new Promise<VpnCreateResult>((resolve) => {
      TunnelHandoff.waiters.push(() => {
        resolve(TunnelHandoff.createResult!);
      });
    });
  }

  /** Called from the CODE_TUNNEL_CREATED event handler. */
  static reportCreate(result: VpnCreateResult): void {
    TunnelHandoff.createResult = result;
    const waiters = TunnelHandoff.waiters;
    TunnelHandoff.waiters = [];
    for (const waiter of waiters) {
      waiter();
    }
  }

  static reset(): void {
    TunnelHandoff.createResult = null;
    TunnelHandoff.turnOnHandle = -1;
    TunnelHandoff.waiters = [];
  }
}

/**
 * Parses a "addr/prefix" string into a LinkAddress (family 1 = IPv4,
 * 2 = IPv6). The family comes from InetAddr.parseIPv4/parseIPv6 (the same
 * parsers the config layer uses).
 */
export function parseLinkAddress(network: string): vpnExtension.LinkAddress | null {
  const slash = network.lastIndexOf('/');
  let addr: string;
  let prefix: number;
  if (slash >= 0) {
    addr = network.substring(0, slash);
    prefix = parseInt(network.substring(slash + 1), 10);
    if (isNaN(prefix)) return null;
  } else {
    addr = network;
    prefix = -1;
  }
  const addr4 = InetAddr.parseIPv4(addr);
  if (addr4 !== null) {
    return {
      address: { address: addr, family: 1 },
      prefixLength: prefix >= 0 ? prefix : 32
    };
  }
  const addr6 = InetAddr.parseIPv6(addr);
  if (addr6 !== null) {
    return {
      address: { address: addr, family: 2 },
      prefixLength: prefix >= 0 ? prefix : 128
    };
  }
  return null;
}
