/**
 * VpnExtensionAbility - the HarmonyOS port of Android's GoBackend.VpnService.
 *
 * The VpnExtensionAbility runs in its own process (org.amnezia.awg:vpn) and
 * the tun fd returned by VpnConnection.create() is only valid THERE, so the
 * whole tunnel bring-up lives in this class (OfficeNetwork-verified pattern):
 *
 *   onCreate/onRequest(want) - recover the VpnConfig JSON (want parameters,
 *                              or the preferences store when the system
 *                              restarts the extension with a parameter-less
 *                              want after the VPN authorization dialog),
 *                              then create the VpnConnection.
 *   bringUp()               - create() -> protect the Go sockets ->
 *                              awgTurnOn() (all in this process) -> report
 *                              CODE_TUNNEL_CREATED / CODE_CONNECTED through
 *                              CommonEvents.
 *   onDestroy()             - awgTurnOff() + VpnConnection.destroy() +
 *                              CODE_DISCONNECTED.
 *
 * The main process (GoBackend.ets) orchestrates and renders; statistics are
 * pulled on demand: it publishes VPN_STATS_QUERY and this process answers
 * with VPN_STATS_REPLY carrying the awgGetConfig() dump.
 *
 * Config recovery: the main process persists the VpnConfig JSON to the
 * preferences store before every start (OfficeNetwork ServerStore pattern),
 * so a parameter-less restart (the system authorization dialog path, or an
 * always-on start) still has its config.
 */

import { VpnExtensionAbility, vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { WgGoNative, NativeHolder, wgGoSandboxPath } from '../native/NativeModule';
import {
  VpnParam,
  VpnConfigJson,
  VpnStateEvent,
  VpnConfigStore,
  buildVpnConfigFromJson,
  VPN_STATE_EVENT,
  VPN_STATS_QUERY_EVENT,
  VPN_STATS_REPLY_EVENT,
  CODE_TUNNEL_CREATING,
  CODE_TUNNEL_CREATED,
  CODE_GO_TURNING_ON,
  CODE_CONNECTED,
  CODE_DISCONNECTED,
  CODE_ERROR
} from '../backend/VpnExtensionBridge';

const DOMAIN: number = 0x0001;
const TAG = 'AmneziaWG/VpnExt';
/** Bundle name (AppScope/app.json5); the extension context is a loose
 * VpnExtensionContext without abilityInfo, so the events name it directly. */
const AMNEZIA_BUNDLE = 'org.amnezia.awg';

export default class AwgVpnExtensionAbility extends VpnExtensionAbility {
  private connection: vpnExtension.VpnConnection | null = null;
  private wg: WgGoNative | null = null;
  /** Extension-process handle of the running Go session. */
  private handle: number = -1;
  /** Extension-process tun fd of the running session. */
  private tunFd: number = -1;
  private tunnelName: string = '';
  /** libwg-go settings string (awg userspace config) for this session. */
  private goSettings: string = '';
  /** Session epoch assigned by the main process; echoed in every event. */
  private connectId: number = -1;
  /** True once bringUp() has been started (onCreate or onRequest). */
  private starting: boolean = false;
  /** true once bringUp() finished and the tunnel is up. */
  private up: boolean = false;
  /** True once onDestroy()'s teardown ran (guards double turnOff). */
  private tornDown: boolean = false;
  /** Subscription for the main process's stats queries. */
  private statsSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private statsSubscribed: boolean = false;

  onCreate(want: Want): void {
    hilog.info(DOMAIN, TAG, 'onCreate');
    this.connection = vpnExtension.createVpnConnection(this.context);
    this.ensureStatsSubscribed();
    this.setupTunnel(want);
  }

  /**
   * When the system finds this extension process already alive (it lingers
   * after a failed/aborted connect), the service routes
   * startVpnExtensionAbility as onStartCommand instead of re-running onCreate
   * — so the tunnel would never be created. onRequest() sets the connection
   * up exactly like onCreate() did.
   */
  onRequest(want: Want): void {
    hilog.info(DOMAIN, TAG, 'onRequest (extension process was already alive)');
    if (this.connection === null) {
      this.connection = vpnExtension.createVpnConnection(this.context);
    }
    this.ensureStatsSubscribed();
    this.setupTunnel(want);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onDestroy (up=%{public}s handle=%{public}d)', String(this.up), this.handle);
    this.tornDown = true;
    // Clear the starting guard: the process may be reused for the next
    // start (onRequest) - a stale guard would make every later setupTunnel()
    // bail with "already starting; skipping".
    this.starting = false;
    // Stop the Go session first (mirrors GoBackend.java's onDestroy: the
    // sockets die with the process, then the tunnel is destroyed).
    if (this.handle >= 0) {
      const wg = this.wg;
      if (wg !== null) {
        try {
          wg.turnOff(this.handle);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'awgTurnOff failed: %{public}s', (err as Error).message);
        }
      }
      this.handle = -1;
    }
    const conn = this.connection;
    this.connection = null;
    this.up = false;
    if (conn !== null) {
      conn.destroy().then(() => {
        hilog.info(DOMAIN, TAG, 'VPN destroy success');
      }).catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'VPN destroy failed: code=%{public}d message=%{public}s',
          err.code, err.message);
      });
    }
    // Tell the main process the session is gone (it normally drives the
    // transition itself via stopVpnExtensionAbility; this covers external
    // kills and always-on disconnects).
    this.publishState(CODE_DISCONNECTED, 'extension stopped', -1);
  }

  // ==========================================================================
  // Bring-up
  // ==========================================================================

  private setupTunnel(want: Want): void {
    if (this.starting) {
      // onCreate + onRequest both fire for a fresh start; the second call
      // would double-create the tunnel (2200003 on the second create).
      hilog.warn(DOMAIN, TAG, 'setupTunnel: already starting; skipping');
      return;
    }
    if (this.up) {
      // A bring-up request arrived while the tunnel is up (the main process
      // lost its bookkeeping - e.g. a spurious liveness watchdog reset - or
      // an always-on restart). Tear the session down first so create() does
      // not hit 2203002 "VPN exist already, please execute destroy first",
      // then fall through to a fresh setup.
      hilog.warn(DOMAIN, TAG, 'setupTunnel: request while up; tearing down first');
      this.teardownSession();
    }

    // 1. Recover the config: want parameters first, then the preferences
    //    store (the system restarts the extension with a parameter-less want
    //    after the VPN authorization dialog; OfficeNetwork ServerStore
    //    pattern).
    let configJson = this.parseConfigJsonFromWant(want);
    let settings = this.parseSettingsFromWant(want);
    let tunnelName = this.parseTunnelNameFromWant(want);
    const wantConnectId = this.parseConnectIdFromWant(want);
    if (wantConnectId >= 0) {
      this.connectId = wantConnectId;
    }
    if (configJson.length === 0) {
      const store = new VpnConfigStore();
      store.init(this.context);
      const storedConnectId = store.loadConnectId();
      if (storedConnectId >= 0) {
        this.connectId = storedConnectId;
      }
      configJson = store.loadConfigJson();
      settings = store.loadSettings();
      tunnelName = store.loadTunnelName();
      hilog.info(DOMAIN, TAG, 'want params missing, recovered config from store (%{public}d bytes)',
        configJson.length);
    }
    if (configJson.length === 0) {
      hilog.error(DOMAIN, TAG, 'no config in want or store; not creating a tunnel');
      this.starting = false;
      this.publishState(CODE_ERROR, 'no config available', this.connectId);
      return;
    }
    if (tunnelName.length === 0) {
      tunnelName = 'awg0';
    }
    this.tunnelName = tunnelName;
    this.goSettings = settings;
    this.starting = true;

    const config: vpnExtension.VpnConfig | null = this.parseVpnConfig(configJson);
    if (config === null) {
      this.starting = false;
      this.publishState(CODE_ERROR, 'failed to parse the VpnConfig', this.connectId);
      return;
    }

    // 2. Load the Go backend (libwg-go via libentry.so).
    const native = NativeHolder.load();
    if (native !== null) {
      this.wg = native.wgGo;
      // The MUSL linker's app-namespace whitelist only accepts libraries
      // under the bundle dir, so pass the sandbox path
      // (bundleCodeDir/libs/<abi>/libwg-go.so) as the first candidate -
      // the bare soname and /proc/self/maps discovery are fallbacks.
      const hint: string | null = wgGoSandboxPath(this.context);
      const loaded: boolean = this.wg.load(hint ?? undefined);
      // On failure the per-path load report (dlopen/dlsym results + dlerror
      // strings) is the field-diagnosis record.
      if (!loaded) {
        hilog.error(DOMAIN, TAG, 'wgGo.load() = false, report:\n%{public}s',
          this.wg.loadLoadError());
      }
    } else {
      hilog.error(DOMAIN, TAG, 'native module not loaded (libentry.so)');
    }

    this.bringUp(config);
  }

  private async bringUp(config: vpnExtension.VpnConfig): Promise<void> {
    const conn = this.connection;
    if (conn === null) {
      this.publishState(CODE_ERROR, 'no VpnConnection', this.connectId);
      return;
    }
    this.publishState(CODE_TUNNEL_CREATING, '', this.connectId);

    let fd: number;
    try {
      fd = await conn.create(config);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'VPN create failed: code=%{public}d message=%{public}s', e.code, e.message);
      this.starting = false;
      this.publishState(CODE_ERROR,
        `VPN create failed: code=${e.code} ${e.message}`, this.connectId);
      return;
    }
    this.tunFd = fd;
    hilog.info(DOMAIN, TAG, 'tun fd: %{public}d', fd);
    this.publishState(CODE_TUNNEL_CREATED, '', this.connectId, fd);

    // Protect the Go backend's sockets so their traffic bypasses the tunnel
    // (mirrors service.protect(awgGetSocketV4/V6)). OfficeNetwork protects
    // before create(); the Go sockets only exist after turnOn(), so they are
    // protected here instead - the netmanager service routes protect() calls
    // through the fwmark service regardless of the tunnel state.
    const wg = this.wg;
    if (wg === null) {
      hilog.error(DOMAIN, TAG, 'libwg-go unavailable; cannot turn the tunnel on');
      this.starting = false;
      this.publishState(CODE_ERROR, 'libwg-go unavailable', this.connectId, fd);
      return;
    }

    const settings = this.goSettings;
    hilog.info(DOMAIN, TAG, 'turnOn: if=%{public}s tunFd=%{public}d settings=%{public}d bytes',
      this.tunnelName, fd, settings.length);
    this.publishState(CODE_GO_TURNING_ON, '', this.connectId, fd);
    let handle = -1;
    try {
      handle = wg.turnOn(this.tunnelName, fd, settings);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'turnOn threw: %{public}s', (err as Error).message);
    }
    if (handle < 0) {
      // libwg-go logged the concrete reason (CreateUnmonitoredTUNFromFD /
      // IpcSet / device.Up) under the hilog tag AmneziaWG/<ifName>; surface
      // it through the CODE_ERROR detail for the main process/UI.
      let detail = 'awgTurnOn failed';
      try {
        const last = wg.lastError();
        if (last.length > 0) {
          detail = last;
        }
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'lastError failed: %{public}s', (err as Error).message);
      }
      hilog.error(DOMAIN, TAG, '%{public}s (see hilog AmneziaWG/%{public}s)',
        detail, this.tunnelName);
      this.starting = false;
      this.publishState(CODE_ERROR, detail, this.connectId, fd);
      return;
    }
    this.handle = handle;

    const sockV4 = wg.getSocketV4(handle);
    const sockV6 = wg.getSocketV6(handle);
    hilog.info(DOMAIN, TAG, 'socket v4=%{public}d v6=%{public}d', sockV4, sockV6);
    await this.protectSocket(sockV4);
    await this.protectSocket(sockV6);

    this.up = true;
    this.starting = false;
    hilog.info(DOMAIN, TAG, 'tunnel up: tunFd=%{public}d handle=%{public}d', fd, handle);
    this.publishState(CODE_CONNECTED, '', this.connectId, fd, handle);
  }

  /**
   * Tears a running session down (the Go handle + the VpnConnection) without
   * the ability being destroyed - used by setupTunnel() when a bring-up
   * request lands while the tunnel is already up (the main process lost its
   * bookkeeping). Mirrors onDestroy()'s teardown order: turnOff first, then
   * destroy. The CODE_DISCONNECTED publish stays in onDestroy() (a
   * process-restart teardown would make the main process tear down locally
   * and then see a late DISCONNECT for an already-DOWN tunnel).
   */
  private teardownSession(): void {
    this.up = false;
    this.starting = false;
    if (this.handle >= 0) {
      const wg = this.wg;
      if (wg !== null) {
        try {
          wg.turnOff(this.handle);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'teardown turnOff failed: %{public}s', (err as Error).message);
        }
      }
      this.handle = -1;
    }
    const conn = this.connection;
    this.connection = null;
    if (conn !== null) {
      conn.destroy().then(() => {
        hilog.info(DOMAIN, TAG, 'teardown: VPN destroy success');
      }).catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'teardown: VPN destroy failed: code=%{public}d message=%{public}s',
          err.code, err.message);
      });
    }
  }

  private async protectSocket(socketFd: number): Promise<void> {
    if (socketFd < 0) return;
    const conn = this.connection;
    if (conn === null) return;
    try {
      await conn.protect(socketFd);
      hilog.info(DOMAIN, TAG, 'protect fd=%{public}d ok', socketFd);
    } catch (err) {
      const e = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'protect fd=%{public}d failed: code=%{public}d message=%{public}s',
        socketFd, e.code, e.message);
    }
  }

  // ==========================================================================
  // Stats service (main process pulls awgGetConfig on demand)
  // ==========================================================================

  private ensureStatsSubscribed(): void {
    if (this.statsSubscribed) {
      return;
    }
    this.statsSubscribed = true;
    const info: commonEventManager.CommonEventSubscribeInfo = { events: [VPN_STATS_QUERY_EVENT] };
    commonEventManager.createSubscriber(info, (err: BusinessError, sub: commonEventManager.CommonEventSubscriber) => {
      if (err) {
        this.statsSubscribed = false;
        hilog.warn(DOMAIN, TAG, 'stats createSubscriber: %{public}s', JSON.stringify(err));
        return;
      }
      this.statsSubscriber = sub;
      commonEventManager.subscribe(sub, (subErr: BusinessError, data: commonEventManager.CommonEventData) => {
        if (subErr) {
          hilog.warn(DOMAIN, TAG, 'stats subscribe: %{public}s', JSON.stringify(subErr));
          return;
        }
        this.answerStatsQuery();
      });
      hilog.info(DOMAIN, TAG, 'stats query subscription armed');
    });
  }

  private answerStatsQuery(): void {
    let config = '';
    if (this.handle >= 0 && this.wg !== null) {
      try {
        config = this.wg.getConfig(this.handle);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'getConfig failed: %{public}s', (err as Error).message);
      }
    }
    if (config.length === 0) {
      // No session (or the native dump failed): the main process's stats
      // refresh skips empty dumps (cachedConfig keeps its last value), so
      // the reply is harmless - log it for the field record.
      hilog.debug(DOMAIN, TAG, 'stats query answered with an empty dump');
    }
    const options: commonEventManager.CommonEventPublishData = {
      bundleName: AMNEZIA_BUNDLE,
      code: 0,
      data: config,
      parameters: {}
    };
    commonEventManager.publish(VPN_STATS_REPLY_EVENT, options, (err: BusinessError) => {
      if (err) {
        hilog.warn(DOMAIN, TAG, 'publish stats reply failed: %{public}s', JSON.stringify(err));
      }
    });
  }

  // ==========================================================================
  // Event publishing
  // ==========================================================================

  /**
   * Publishes a state event (OfficeNetwork publishState pattern). The payload
   * is a VpnStateEvent JSON in the event `data` field (parameters only carry
   * numbers/strings, so the epoch travels inside the JSON too).
   */
  private publishState(code: number, detail: string, connectId: number = this.connectId,
    tunFd: number = this.tunFd, handle: number = this.handle): void {
    const event: VpnStateEvent = {
      code: code,
      detail: detail,
      connectId: connectId,
      tunnelName: this.tunnelName,
      handle: handle,
      tunFd: tunFd
    };
    const options: commonEventManager.CommonEventPublishData = {
      bundleName: AMNEZIA_BUNDLE,
      code: code,
      data: JSON.stringify(event),
      parameters: { 'connectId': connectId }
    };
    commonEventManager.publish(VPN_STATE_EVENT, options, (err: BusinessError) => {
      if (err) {
        hilog.warn(DOMAIN, TAG, 'publish state failed: %{public}s', JSON.stringify(err));
      }
    });
    // Remember the last code for crash forensics (best effort).
    const store = new VpnConfigStore();
    store.init(this.context);
    store.saveStateCode(code);
  }

  // ==========================================================================
  // Want parsing
  // ==========================================================================

  private parseConfigJsonFromWant(want: Want): string {
    const params = want.parameters;
    if (params === undefined) return '';
    const raw = params[VpnParam.CONFIG];
    if (typeof raw !== 'string') return '';
    return raw;
  }

  private parseSettingsFromWant(want: Want): string {
    const params = want.parameters;
    if (params === undefined) return '';
    const raw = params[VpnParam.SETTINGS];
    if (typeof raw !== 'string') return '';
    return raw;
  }

  private parseTunnelNameFromWant(want: Want): string {
    const params = want.parameters;
    if (params === undefined) return '';
    const raw = params[VpnParam.TUNNEL_NAME];
    if (typeof raw !== 'string') return '';
    return raw;
  }

  private parseConnectIdFromWant(want: Want): number {
    const params = want.parameters;
    if (params === undefined) return -1;
    const raw = params[VpnParam.CONNECT_ID];
    if (typeof raw === 'number') return raw;
    return -1;
  }

  private parseVpnConfig(json: string): vpnExtension.VpnConfig | null {
    try {
      const parsed = JSON.parse(json) as VpnConfigJson;
      return buildVpnConfigFromJson(parsed);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to parse the VpnConfig: %{public}s', (err as Error).message);
      return null;
    }
  }
}
