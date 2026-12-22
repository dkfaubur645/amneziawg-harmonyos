/**
 * GoBackend - Userspace AmneziaWG implementation using the libwg-go NAPI bridge.
 * Ported from GoBackend.java (+ the top-level org.amnezia.awg.GoBackend JNI class).
 *
 * Process split (HarmonyOS): the VpnExtensionAbility runs in a separate
 * process (org.amnezia.awg:vpn) and the tun fd it gets from
 * VpnConnection.create() is only valid THERE. So the extension owns the whole
 * bring-up (create -> protect -> awgTurnOn), this main-process class owns the
 * orchestration:
 *
 *   setState(UP)    resolve endpoints -> build the VpnConfig JSON -> persist
 *                   it to the preferences store -> arm the CommonEvent
 *                   subscription -> startVpnExtensionAbility(want) -> wait for
 *                   the CODE_TUNNEL_CREATED / CODE_CONNECTED / CODE_ERROR
 *                   events (VPN_START_TIMEOUT_MS watchdog).
 *   setState(DOWN)  stop bookkeeping + stopVpnExtensionAbility; the
 *                   extension's onDestroy runs awgTurnOff + destroy().
 *   Statistics      awgGetConfig() lives in the extension process, so the
 *                   config dump is pulled on demand: publish VPN_STATS_QUERY
 *                   and parse the VPN_STATS_REPLY. The handshake status job
 *                   polls the same way and caches the result; getStatistics()
 *                   parses the cache synchronously.
 *
 * The native calls (awgTurnOn/awgTurnOff/awgGetConfig/awgGetSocketV4/V6/
 * awgVersion) live in the `wgGo` namespace of libentry.so (see
 * native/NativeModule.ets and cpp/wg_go.cpp); the main process still uses
 * them for the version string.
 */

import {
  Backend,
  Tunnel,
  TunnelState,
  Statistics,
  StatusCallback,
  BackendException,
  BackendExceptionReason
} from './Backend';
import { Config } from '../config/Config';
import { Key } from '../crypto/Key';
import { InetEndpoint } from '../config/InetEndpoint';
import { WgGoNative, NativeHolder, wgGoSandboxPath } from '../native/NativeModule';
import {
  VpnConfigJson,
  VpnStateEvent,
  VpnCreateResult,
  LinkAddressJson,
  RouteInfoJson,
  TunnelHandoff,
  parseLinkAddress,
  parseStateEvent,
  vpnConfigStore,
  VPN_STATE_EVENT,
  VPN_STATS_QUERY_EVENT,
  VPN_STATS_REPLY_EVENT,
  CODE_TUNNEL_CREATING,
  CODE_TUNNEL_CREATED,
  CODE_GO_TURNING_ON,
  CODE_CONNECTED,
  CODE_DISCONNECTED,
  CODE_ERROR
} from './VpnExtensionBridge';
import { AmneziaApp } from '../AmneziaApp';
import { AppLog } from '../util/AppLog';
import { connection, vpnExtension } from '@kit.NetworkKit';
// Forces the compiler to load native/vpnExtensionExt.d.ts (the ambient shadow
// declaration that adds the system-only updateVpnAuthorizedState export to
// @ohos.net.vpnExtension). The paired vpnExtensionExt.js makes hvigor resolve
// the import to a real file so the bundler can resolve an OhmUrl for it.
import '../native/vpnExtensionExt';
import { common, Want } from '@kit.AbilityKit';
import { BusinessError, commonEventManager, settings } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';
import util from '@ohos.util';

/** Endpoint-resolution attempts per host before giving up (the Android
 *  retry loop slept 1 s between attempts). */
const DNS_RESOLUTION_RETRIES = 10;
/** Delay between endpoint-resolution retries (ms). */
const DNS_RESOLUTION_RETRY_DELAY_MS = 1000;
/** Upper bound on the 2203002 "VPN exist already" retry: the lingering
 *  extension is stopped and the establishment retried once; a second 2203002
 *  means the stop did not take effect and another retry would just spin. */
const ESTABLISH_RETRY_MAX = 1;
const TAG = 'AmneziaWG/GoBackend';
const DOMAIN: number = 0x0001;
/** Timeout for the extension to bring the tunnel up (create + turnOn). */
const VPN_START_TIMEOUT_MS = 30000;
/** Timeout for stopVpnExtensionAbility (the extension may kill this process). */
const VPN_STOP_TIMEOUT_MS = 5000;
/** Timeout for a single statistics pull (STATS_REPLY). */
const STATS_TIMEOUT_MS = 5000;
/** Delay between the CONNECTED event and the first handshake poll. */
const STATUS_POLL_INTERVAL_MS = 1000;
/** Interval of the liveness/memory watchdog once the tunnel is UP. */
const WATCHDOG_INTERVAL_MS = 15000;
/** Interval of the background config pull while the tunnel is connected
 *  (2026-01-XX bug fix: the handshake job stops pulling once the tunnel is
 *  confirmed, freezing cachedConfig at the ~0 B handshake snapshot; the
 *  statistics page then always shows 0 B). */
const STATS_REFRESH_INTERVAL_MS = 3000;
/** Consecutive missed liveness ticks before the extension is considered
 *  dead. (2026-12-17: the main process can fail to see the :vpn process in
 *  /proc - a spurious dead verdict - so the first miss only logs and the
 *  DOWN transition only fires after WATCHDOG_FAILURE_THRESHOLD consecutive
 *  misses.) */
const WATCHDOG_FAILURE_THRESHOLD = 3;
/** Consecutive DOWN verdicts with the extension still findable in /proc:
 *  each means a previous DOWN was a spurious verdict (the tunnel was alive
 *  all along), so the watchdog re-arms itself instead of freezing the
 *  session (2026-12-17: after a spurious DOWN the user had to manually
 *  disconnect/reconnect because bringUp() refused with "Tunnel already
 *  up"). */
const WATCHDOG_SPURIOUS_RESET_MAX = 3;
/** Extension-process RSS (KiB) above which the liveness watchdog tears the
 *  tunnel down proactively
 *  (2026-12-16: the ext leaks ~20 MB/s while the tunnel runs and the system
 *  LowMemoryKills it after ~5-6 min; 3.5 GB leaves headroom below the kill). */
const EXT_MEMORY_LIMIT_KIB = 3500000;

/** Result of a stats pull (parsed VPN_STATS_REPLY). */
class StatsPullResult {
  config: string | null = null;
  error: string | null = null;
}

/** Outcome of the establishVpnTunnel() race (typed for ArkTS object literals). */
interface CreateOutcome {
  kind: string;
  result: VpnCreateResult | null;
}

export class GoBackend implements Backend {
  /** Resolvers parked while establishVpnTunnel() waits for a terminal event. */
  private static doneResolvers: (() => void)[] = [];
  private wg: WgGoNative | null = null;
  private currentConfig: Config | null = null;
  private currentTunnel: Tunnel | null = null;
  /** Extension-process handle of the running tunnel (from CODE_CONNECTED). */
  private currentTunnelHandle: number = -1;
  /** Extension-process tun fd (from CODE_TUNNEL_CREATED); diagnostics. */
  private currentTunFd: number = -1;
  /** Last pulled awgGetConfig() dump (sync getters parse this). */
  private cachedConfig: string | null = null;
  /** Session epoch; echoed by the extension in every state event. */
  private connectId: number = 0;
  /** Error detail of the in-flight bring-up (set by CODE_ERROR). */
  private bringUpError: string | null = null;
  /** Guards concurrent setState()/refresh() calls. */
  private actionInFlight: boolean = false;
  /** true once the VpnExtensionAbility has been started for the tunnel. */
  private vpnExtensionRunning: boolean = false;
  /** Status job (handshake polling through stats pulls). */
  private statusTimer: number | null = null;
  private statusCallback: StatusCallback | null = null;
  private statusRunning: boolean = false;
  /** The bring-up promise in flight, if any: a concurrent setStateInternal()
 *  awaits it instead of being silently dropped (see setStateInternal). */
  private actionPromise: Promise<void> | null = null;
  /** Background config refresh after the handshake (feeds cachedConfig so
   *  getStatistics() sees live rx/tx; see STATS_REFRESH_INTERVAL_MS). */
  private statsTimer: number | null = null;
  private statsRefreshRunning: boolean = false;
  /** True once the current connection's handshake was confirmed. */
  private handshakeConfirmed: boolean = false;
  /** Liveness/memory watchdog (runs while the tunnel is UP). */
  private watchdogTimer: number | null = null;
  /** Consecutive failed stats pulls (ext death detection). */
  private watchdogFailures: number = 0;
  /** Consecutive spurious-DOWN resets (see WATCHDOG_SPURIOUS_RESET_MAX). */
  private watchdogSpuriousResets: number = 0;

  // CommonEvent plumbing.
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private subscribed: boolean = false;
  /** Waiters parked by the post-create "waiting for CODE_CONNECTED" phase. */
  private terminalWaiters: (() => void)[] = [];
  private statsSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private statsSubscribed: boolean = false;
  private statsWaiters: (() => void)[] = [];
  private lastStatsReply: StatsPullResult | null = null;

  constructor() {
    const native = NativeHolder.load();
    if (native !== null) {
      this.wg = native.wgGo;
      // Pass the sandbox path (bundleCodeDir/libs/<abi>/libwg-go.so) as the
      // first dlopen candidate - the MUSL linker's app-namespace whitelist
      // only accepts libraries under the bundle dir. The main process mostly
      // needs the version string here; the tunnel is brought up in the VPN
      // extension process, which passes the same hint.
      const app = AmneziaApp.getInstance();
      const hint: string | null = app !== null ? wgGoSandboxPath(app.getContext()) : null;
      this.wg.load(hint ?? undefined);
    }
  }

  private native(): WgGoNative | null {
    if (this.wg === null) {
      this.wg = NativeHolder.load()?.wgGo ?? null;
    }
    return this.wg;
  }

  getRunningTunnelNames(): string[] {
    if (this.currentTunnel !== null) {
      return [this.currentTunnel.getName()];
    }
    return [];
  }

  getState(tunnel: Tunnel): TunnelState {
    return this.currentTunnel === tunnel ? TunnelState.UP : TunnelState.DOWN;
  }

  getStatistics(tunnel: Tunnel): Statistics {
    const stats = new Statistics();
    if (tunnel !== this.currentTunnel || this.currentTunnelHandle === -1) {
      return stats;
    }
    const config = this.cachedConfig;
    if (config === null || config === '') return stats;

    let key: Key | null = null;
    let rx = 0;
    let tx = 0;
    let latestHandshakeMSec = 0;

    const lines = config.split('\n');
    for (const line of lines) {
      if (line.startsWith('public_key=')) {
        if (key !== null) {
          stats.add(key.toHex(), rx, tx, latestHandshakeMSec);
        }
        rx = 0;
        tx = 0;
        latestHandshakeMSec = 0;
        try {
          key = Key.fromHex(line.substring(11));
        } catch (e) {
          key = null;
        }
      } else if (line.startsWith('rx_bytes=')) {
        if (key === null) continue;
        try {
          rx = parseInt(line.substring(9), 10);
        } catch {
          rx = 0;
        }
      } else if (line.startsWith('tx_bytes=')) {
        if (key === null) continue;
        try {
          tx = parseInt(line.substring(9), 10);
        } catch {
          tx = 0;
        }
      } else if (line.startsWith('last_handshake_time_sec=')) {
        if (key === null) continue;
        try {
          latestHandshakeMSec += parseInt(line.substring(24), 10) * 1000;
        } catch {
          latestHandshakeMSec = 0;
        }
      } else if (line.startsWith('last_handshake_time_nsec=')) {
        if (key === null) continue;
        try {
          latestHandshakeMSec += Math.floor(parseInt(line.substring(25), 10) / 1000000);
        } catch {
          latestHandshakeMSec = 0;
        }
      }
    }
    if (key !== null) {
      stats.add(key.toHex(), rx, tx, latestHandshakeMSec);
    }
    return stats;
  }

  /** Parses last_handshake_time_sec from a config dump (status job). */
  private static parseLastHandshake(config: string): number {
    const lines = config.split('\n');
    for (const line of lines) {
      if (line.startsWith('last_handshake_time_sec=')) {
        try {
          return parseInt(line.substring(24), 10);
        } catch {
          return -2;
        }
      }
    }
    return -1;
  }

  setStatusCallback(callback: StatusCallback | null): void {
    this.statusCallback = callback;
  }

  private launchStatusJob(): void {
    this.stopStatusJob();
    this.statusRunning = true;
    this.handshakeConfirmed = false;
    const poll = (): void => {
      if (!this.statusRunning) return;
      this.pullConfigAsync().then((config: string | null) => {
        if (!this.statusRunning) return;
        if (config === null) {
          // Pull failed or timed out: retry shortly.
          this.statusTimer = setTimeout(poll, STATUS_POLL_INTERVAL_MS);
          return;
        }
        this.cachedConfig = config;
        const lastHandshake = GoBackend.parseLastHandshake(config);
        // 0 means no handshake yet; -1/-2 mean parse/exec error: wait and retry.
        if (lastHandshake <= 0) {
          this.statusTimer = setTimeout(poll, STATUS_POLL_INTERVAL_MS);
          return;
        }
        // Positive handshake time indicates a successful connection.
        if (this.statusCallback !== null) {
          this.statusCallback.onStatusChanged(true);
        }
        this.statusRunning = false;
        this.handshakeConfirmed = true;
        // Handshake confirmed: keep pulling the config at a lower rate so the
        // statistics page sees live rx/tx (the liveness watchdog below only
        // reads /proc), and start the memory watchdog (2026-12-16: the ext
        // leaks memory while the tunnel runs and the system LowMemoryKills
        // it after ~5-6 min).
        this.startStatsRefresh();
        this.startLivenessPolling();
      });
    };
    this.statusTimer = setTimeout(poll, STATUS_POLL_INTERVAL_MS);
  }

  private stopStatusJob(): void {
    this.statusRunning = false;
    if (this.statusTimer !== null) {
      clearTimeout(this.statusTimer);
      this.statusTimer = null;
    }
  }

  // ==========================================================================
  // Background config refresh (feeds getStatistics() after the handshake)
  // ==========================================================================

  /**
   * Pulls awgGetConfig() every STATS_REFRESH_INTERVAL_MS while the tunnel is
   * connected, refreshing cachedConfig. Without this the last handshake-job
   * pull freezes rx/tx at ~0 and the statistics page always shows 0 B.
   * Deliberately does NOT touch the liveness watchdog's failure counters: a
   * failed pull here is not ext-death evidence (the watchdog checks /proc).
   */
  private startStatsRefresh(): void {
    this.stopStatsRefresh();
    if (this.currentTunnel === null || !this.vpnExtensionRunning) return;
    this.statsRefreshRunning = true;
    const tick = (): void => {
      if (!this.statsRefreshRunning) return;
      if (this.currentTunnel === null || !this.vpnExtensionRunning || !this.handshakeConfirmed) {
        return;
      }
      this.pullConfigAsync().then((config: string | null) => {
        if (!this.statsRefreshRunning) return;
        if (config !== null && config !== '') {
          this.cachedConfig = config;
        }
        this.statsTimer = setTimeout(tick, STATS_REFRESH_INTERVAL_MS);
      });
    };
    this.statsTimer = setTimeout(tick, STATS_REFRESH_INTERVAL_MS);
  }

  private stopStatsRefresh(): void {
    this.statsRefreshRunning = false;
    if (this.statsTimer !== null) {
      clearTimeout(this.statsTimer);
      this.statsTimer = null;
    }
  }

  // ==========================================================================
  // Liveness + memory watchdog (runs while the tunnel is UP)
  // ==========================================================================

  /**
   * After the handshake job confirms the tunnel, watch the extension process
   * every WATCHDOG_INTERVAL_MS:
   *
   *  - liveness: the :vpn process must be findable in /proc. The system kills
   *    it under memory pressure (SWAP_FULL / LowMemoryKill, observed
   *    2026-12-16) and neither the CommonEvent state channel nor the tunnel
   *    reports it (the app stays stuck on "Connected" with a dead tunnel).
   *    A missing process for WATCHDOG_FAILURE_THRESHOLD consecutive ticks
   *    means the extension died: mark the tunnel DOWN.
   *  - memory: read RssAnon of the :vpn process from /proc and tear the
   *    tunnel down proactively once it crosses EXT_MEMORY_LIMIT_KIB (the
   *    leak runs at ~20 MB/s, so this fires well before the system kill).
   *
   * The liveness check is process-based on purpose: the stats-pull path
   * (CommonEvent publish/subscribe) can wedge after an app restart (the
   * reply subscription stops being served), so a pull-based check would
   * never fire.
   */
  private startLivenessPolling(): void {
    this.stopLivenessPolling();
    this.watchdogFailures = 0;
    this.watchdogSpuriousResets = 0;
    hilog.info(DOMAIN, TAG, 'Liveness watchdog armed');
    const tick = (): void => {
      if (this.currentTunnel === null || !this.vpnExtensionRunning) return;
      const pid = this.findVpnExtensionPid();
      if (pid <= 0) {
        this.watchdogFailures++;
        if (this.watchdogFailures >= WATCHDOG_FAILURE_THRESHOLD) {
          this.onExtensionDead('process missing x%{public}d', this.watchdogFailures);
          return;
        }
      } else {
        this.watchdogFailures = 0;
        // Memory check on the same cadence.
        let rssKib = -1;
        try {
          const f = fileIo.openSync('/proc/' + pid + '/status', fileIo.OpenMode.READ_ONLY);
          const buf = new ArrayBuffer(8192);
          const n = fileIo.readSync(f.fd, buf);
          fileIo.closeSync(f);
          if (n > 0) {
            const text = util.TextDecoder.create().decodeToString(new Uint8Array(buf, 0, n));
            const m = text.match(/RssAnon:\s+(\d+)\s+kB/);
            if (m !== null) rssKib = parseInt(m[1]);
          }
        } catch {
          // /proc read failed; the limit check below simply skips this tick.
        }
        if (rssKib > 0) {
          if (rssKib >= EXT_MEMORY_LIMIT_KIB) {
            hilog.warn(DOMAIN, TAG,
              'Memory watchdog: ext RSS %{public}d KiB >= %{public}d KiB; tearing down',
              rssKib, EXT_MEMORY_LIMIT_KIB);
            this.onExtensionDead('memory limit (%{public}d KiB)', rssKib);
            return;
          }
        }
      }
      this.watchdogTimer = setTimeout(tick, WATCHDOG_INTERVAL_MS);
    };
    this.watchdogTimer = setTimeout(tick, WATCHDOG_INTERVAL_MS);
  }

  private stopLivenessPolling(): void {
    if (this.watchdogTimer !== null) {
      clearTimeout(this.watchdogTimer);
      this.watchdogTimer = null;
    }
  }

  /**
   * Finds the org.amnezia.awg:vpn process via /proc (no shell needed).
   *
   * The comm field is TASK_COMM_LEN-limited to 15 characters, so a process
   * name like "org.amnezia.awg:vpn" (19 chars) is truncated to "org.amnezia"
   * - which no longer contains the ":vpn" suffix and collides with the main
   * process's own comm. 2026-12-17 field test: the strict
   * comm === 'amnezia.awg:vpn' match never matched, every liveness tick
   * produced a spurious "process missing" verdict, and after
   * WATCHDOG_FAILURE_THRESHOLD ticks the still-connected tunnel was marked
   * DOWN (the pre-#31 auto-reconnect masked this by bringing it back up).
   * The match therefore accepts any comm starting with ":vpn" (the suffix
   * survives the 15-char truncation) or the truncated "org.amnezia" prefix.
   * A false positive (finding the main process) is safe: the verdict only
   * matters when the tunnel is believed UP, and the main process never
   * matches the memory-limit path any better.
   */
  private findVpnExtensionPid(): number {
    try {
      const entries = fileIo.listFileSync('/proc');
      for (const name of entries) {
        if (!/^\d+$/.test(name)) continue;
        try {
          const f = fileIo.openSync('/proc/' + name + '/comm', fileIo.OpenMode.READ_ONLY);
          const buf = new ArrayBuffer(64);
          const n = fileIo.readSync(f.fd, buf);
          fileIo.closeSync(f);
          if (n > 0) {
            const comm = util.TextDecoder.create()
              .decodeToString(new Uint8Array(buf, 0, n)).trim();
            if (GoBackend.isVpnProcessComm(comm)) {
              return parseInt(name);
            }
          }
        } catch (e) {
          // vanished between listing and open: skip
        }
      }
    } catch (e) {
      // /proc listing failed: treat as not found.
    }
    return -1;
  }

  /** Matches a /proc comm value against the known forms of the VPN
   *  extension process name (see findVpnExtensionPid). */
  private static isVpnProcessComm(comm: string): boolean {
    return comm.endsWith(':vpn') || comm.startsWith('org.amnezia');
  }

  /**
   * True when the :vpn process is findable in /proc right now (2026-12-17:
   * the liveness tick can produce a spurious "process missing" verdict when
   * the main process cannot see the extension in /proc; bringUp() asks this
   * before starting a new extension so a spurious verdict cannot collide
   * with a live session - 2203002 "VPN exist already").
   */
  private isVpnExtensionAlive(): boolean {
    return this.findVpnExtensionPid() > 0;
  }

  /**
   * The extension died (or crossed the memory limit): tear the session down
   * locally - the system killed the process without any DISCONNECTED event -
   * and mark the tunnel DOWN. (Reconnect bookkeeping was removed with the
   * auto-reconnect feature; bringing the tunnel back up is a manual action.)
   *
   * If the very next bringUp() finds the :vpn process still alive (a
   * spurious verdict - the comm match can misfire, /proc can be flaky), the
   * session was never dead: instead of refusing the bring-up with "Tunnel
   * already up", the backend re-arms the liveness watchdog and lets the
   * pending UP transition finish.
   */
  private onExtensionDead(reason: string, arg: number): void {
    hilog.warn(DOMAIN, TAG, 'Liveness: extension dead (%{public}s); marking DOWN', reason, arg);
    this.stopLivenessPolling();
    this.stopStatusJob();
    this.stopStatsRefresh();
    this.handshakeConfirmed = false;
    const tunnel = this.currentTunnel;
    this.currentTunnel = null;
    this.currentTunnelHandle = -1;
    this.currentTunFd = -1;
    this.currentConfig = null;
    this.cachedConfig = null;
    this.vpnExtensionRunning = false;
    TunnelHandoff.reset();
    if (tunnel !== null) {
      tunnel.onStateChange(TunnelState.DOWN);
      const manager = AmneziaApp.getInstance().getTunnelManager();
      if (manager !== null) {
        manager.notifyTunnelsChanged();
      }
      if (this.statusCallback !== null) {
        this.statusCallback.onStatusChanged(false);
      }
    }
  }

  getVersion(): string {
    const wg = this.native();
    return wg !== null ? wg.version() : 'unknown';
  }

  async setState(tunnel: Tunnel, state: TunnelState, config: Config | null): Promise<TunnelState> {
    const originalState = this.getState(tunnel);
    if (state === TunnelState.TOGGLE) {
      state = originalState === TunnelState.UP ? TunnelState.DOWN : TunnelState.UP;
    }
    if (state === originalState && tunnel === this.currentTunnel && config === this.currentConfig) {
      return originalState;
    }
    if (state === TunnelState.UP) {
      const originalConfig = this.currentConfig;
      const originalTunnel = this.currentTunnel;
      if (this.currentTunnel !== null) {
        await this.setStateInternal(this.currentTunnel, null, TunnelState.DOWN);
      }
      try {
        await this.setStateInternal(tunnel, config, state);
      } catch (e) {
        if (originalTunnel !== null) {
          await this.setStateInternal(originalTunnel, originalConfig, TunnelState.UP);
        }
        throw e as Error;
      }
    } else if (state === TunnelState.DOWN && tunnel === this.currentTunnel) {
      await this.setStateInternal(tunnel, null, TunnelState.DOWN);
    }
    return this.getState(tunnel);
  }

  private async setStateInternal(tunnel: Tunnel, config: Config | null, state: TunnelState): Promise<void> {
    hilog.info(DOMAIN, TAG, 'Bringing tunnel %{public}s %{public}d', tunnel.getName(), state);
    // Serialize concurrent state changes instead of dropping the second one
    // silently: when another action is in flight, wait for it to settle, then
    // re-check whether this transition is still needed (the awaited action may
    // have produced exactly this state - e.g. a manual toggle racing another
    // state change).
    if (this.actionInFlight) {
      hilog.info(DOMAIN, TAG, 'setStateInternal: another action is in flight; waiting for it');
      const inFlight = this.actionPromise;
      if (inFlight !== null) {
        try {
          await inFlight;
        } catch {
          // The in-flight action failed; the state re-check below decides.
        }
      }
      if (state === TunnelState.UP && tunnel === this.currentTunnel) {
        hilog.info(DOMAIN, TAG, 'setStateInternal: tunnel %{public}s already up after the wait',
          tunnel.getName());
        return;
      }
      if (state === TunnelState.DOWN && tunnel !== this.currentTunnel) {
        hilog.info(DOMAIN, TAG, 'setStateInternal: tunnel %{public}s already down after the wait',
          tunnel.getName());
        return;
      }
    }
    this.actionInFlight = true;
    const promise = this.runStateAction(tunnel, config, state);
    this.actionPromise = promise;
    try {
      await promise;
    } finally {
      this.actionInFlight = false;
      if (this.actionPromise === promise) {
        this.actionPromise = null;
      }
    }
  }

  /** The actual up/down transition (the body of setStateInternal, split out so
   *  the in-flight promise can be tracked separately from the wait logic). */
  private async runStateAction(tunnel: Tunnel, config: Config | null, state: TunnelState): Promise<void> {
    try {
      if (state === TunnelState.UP) {
        await this.bringUp(tunnel, config);
      } else {
        await this.bringDown();
      }
    } catch (e) {
      const err = e as Error;
      hilog.error(DOMAIN, TAG, 'setStateInternal(%{public}s/%{public}d) threw: %{public}s',
        tunnel.getName(), state, err !== undefined && err !== null ? String(err.message) : String(err));
      throw e as Error;
    }
    tunnel.onStateChange(state);
  }

  // ==========================================================================
  // Bring-up (main-process orchestration)
  // ==========================================================================

  private async bringUp(tunnel: Tunnel, config: Config | null): Promise<void> {
    if (config === null) {
      throw new BackendException(BackendExceptionReason.TUNNEL_MISSING_CONFIG);
    }
    if (this.currentTunnelHandle !== -1) {
      // The handle is set but the bookkeeping was torn down by a DOWN
      // verdict: either the user is re-connecting a live session (no-op) or
      // the previous DOWN was spurious. Probe /proc: a findable :vpn process
      // after a DOWN verdict means the verdict was wrong, so re-arm the
      // watchdog and let the pending UP transition finish instead of
      // freezing the session ("Tunnel already up" would require a manual
      // disconnect/reconnect to recover). Bounded by
      // WATCHDOG_SPURIOUS_RESET_MAX to avoid a reconnect storm.
      if (this.isVpnExtensionAlive() && this.watchdogSpuriousResets < WATCHDOG_SPURIOUS_RESET_MAX) {
        this.watchdogSpuriousResets++;
        hilog.warn(DOMAIN, TAG,
          'bringUp: DOWN verdict was spurious (:vpn still alive); re-arming the watchdog (%{public}d/%{public}d)',
          this.watchdogSpuriousResets, WATCHDOG_SPURIOUS_RESET_MAX);
        this.startLivenessPolling();
        return;
      }
      hilog.warn(DOMAIN, TAG, 'Tunnel already up');
      return;
    }

    // Pre-resolve endpoint hostnames so they are cached when building the
    // userspace string the extension turns on with.
    try {
      await this.resolveEndpoints(config);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'bringUp: endpoint resolution failed: %{public}s', (e as Error).message);
      throw e as Error;
    }
    const wg = this.native();
    if (wg === null) {
      hilog.error(DOMAIN, TAG, 'bringUp: native() returned null (this.wg was %{public}s)',
        this.wg !== null ? 'set' : 'null');
      throw new BackendException(BackendExceptionReason.UNABLE_TO_START_VPN);
    }

    try {
      await this.establishVpnTunnel(tunnel, config);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'bringUp: tunnel establishment failed: %{public}s', (e as Error).message);
      throw e as Error;
    }

    this.currentTunnel = tunnel;
    this.currentConfig = config;
    // The handle arrives with the CODE_CONNECTED event; the bring-up waits
    // for it, so it is set by the time establishVpnTunnel() resolves.
    this.launchStatusJob();
  }

  /**
   * Establishes the VPN tunnel through the extension process:
   *
   * 1. Builds the VpnConfig (addresses, DNS, routes, MTU, excluded/included
   *    applications) from the Config and serializes it to JSON.
   * 2. Persists it to the preferences store (OfficeNetwork ServerStore
   *    pattern): after the system VPN authorization dialog the extension is
   *    restarted with a parameter-less want and recovers the config from the
   *    store.
   * 3. Arms the CommonEvent subscriptions and hands the JSON to the
   *    VpnExtensionAbility through want.parameters.
   * 4. Starts the extension (the system shows the authorization dialog on
   *    first use) and waits for CODE_TUNNEL_CREATED (fd), CODE_CONNECTED
   *    (awgTurnOn done) or CODE_ERROR, capped by VPN_START_TIMEOUT_MS.
   *
   * @throws BackendException(UNABLE_TO_START_VPN / TUN_CREATION_ERROR /
   *         GO_ACTIVATION_ERROR_CODE) on the respective failure.
   */
  private async establishVpnTunnel(tunnel: Tunnel, config: Config, retry: number = 0): Promise<void> {
    const app = AmneziaApp.getInstance();
    const bundleName = app.getBundleName();
    if (bundleName.length === 0) {
      hilog.error(DOMAIN, TAG, 'No bundleName available to start the VPN extension');
      throw new BackendException(BackendExceptionReason.UNABLE_TO_START_VPN);
    }

    const vpnConfig = this.buildVpnConfig(config);
    const configJson = JSON.stringify(vpnConfig);
    const settings = config.toAwgUserspaceString();
    this.connectId++;
    this.bringUpError = null;

    // Persist the connect target BEFORE starting the extension (see above).
    const context = app.getContext();
    if (context !== null) {
      vpnConfigStore.init(context);
      vpnConfigStore.saveConnectTarget(configJson, settings, tunnel.getName(), this.connectId);
    }

    TunnelHandoff.reset();
    this.ensureSubscribed();

    // 2026-12-17: the liveness watchdog can produce a spurious "process
    // missing" verdict (the main process cannot always see the :vpn process
    // in /proc) and mark a LIVE session DOWN. Before starting the extension,
    // verify the old :vpn process is really gone; when it is still alive, stop
    // it so create() does not fail with 2203002 "VPN exist already, please
    // execute destroy first" (that failure froze the extension into
    // "already starting; skipping" for every later request).
    if (this.isVpnExtensionAlive()) {
      hilog.warn(DOMAIN, TAG,
        'establishVpnTunnel: :vpn still alive; stopping it before a fresh start');
      await this.stopVpnExtension();
    }

    const want: Want = {
      deviceId: '',
      bundleName: bundleName,
      abilityName: 'AwgVpnExtensionAbility',
      parameters: {
        awgConfig: configJson,
        awgSettings: settings,
        awgConnectId: this.connectId,
        awgTunnelName: tunnel.getName()
      }
    };

    // Pre-authorize the extension the way the system vpndialog would: on a
    // full device the dialog shows the VPN permission sheet and calls
    // updateVpnAuthorizedState(bundleName) to set the settingsdata flag
    // (vpnext_mode=1) that the netmanager service checks before starting the
    // extension. This emulator image ships com.ohos.settingsdata but no
    // vpndialog, so without this the start request dead-ends at
    // "connectAbility failed" (no dialog to answer). On real devices the
    // flag is already set (or the dialog path takes over) and this call is
    // a harmless no-op upsert.
    //
    // Both routes write the same settingsdata record and are verified on the
    // real phone (2026-12-15): the platform hook below (a shadow-declared
    // system-only export of @ohos.net.vpnExtension) and the SDK-sanctioned
    // settings.setValue(context, name, value, DOMAIN_SHARED) API in the
    // async-callback form.
    try {
      // System-only export of the net.vpnExtension module (not in the public
      // d.ts); the shadow declaration in native/vpnExtensionExt.d.ts makes
      // it visible and the namespace object carries it at runtime.
      vpnExtension.updateVpnAuthorizedState(bundleName);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'updateVpnAuthorizedState failed: %{public}s', (err as Error).message);
    }
    if (context !== null) {
      this.writeVpnAuthorizedSetting(context, bundleName);
    }

    hilog.info(DOMAIN, TAG, 'Starting the VPN extension (connectId=%{public}d)', this.connectId);
    try {
      await vpnExtension.startVpnExtensionAbility(want);
    } catch (err) {
      const e = err as BusinessError;
      TunnelHandoff.reset();
      hilog.error(DOMAIN, TAG, 'startVpnExtensionAbility failed: code=%{public}d message=%{public}s',
        e.code, e.message);
      throw new BackendException(BackendExceptionReason.UNABLE_TO_START_VPN);
    }
    this.vpnExtensionRunning = true;

    // Wait for a terminal event: CODE_TUNNEL_CREATED feeds the create
    // waiters; CODE_CONNECTED / CODE_ERROR resolve the done promise. The
    // resolver is idempotent and re-armed by the CODE_CONNECTED / CODE_ERROR
    // handlers: race1 clears doneResolvers after the race, and without the
    // re-arm the post-create wait would never be woken (observed 2026-12-16:
    // CODE_CONNECTED arrived with resolvers=0 and race2 timed out at 30 s).
    const createPromise = TunnelHandoff.waitForCreate();
    let doneArmed = false;
    let doneSettled = false;
    const armDone = (): void => {
      if (doneArmed || doneSettled) return;
      doneArmed = true;
      GoBackend.doneResolvers.push(() => {
        doneSettled = true;
        resolveDone(true);
      });
    };
    let resolveDone!: (v: boolean) => void;
    const donePromise = new Promise<boolean>((resolve) => {
      resolveDone = resolve;
    });
    armDone();
    let timeoutHandle: number | null = null;
    const timeout = new Promise<boolean>((resolve) => {
      timeoutHandle = setTimeout(() => resolve(false), VPN_START_TIMEOUT_MS);
    });
    const outcome = await Promise.race([
      createPromise.then((r): CreateOutcome => ({ kind: 'create', result: r })),
      donePromise.then((done: boolean): CreateOutcome => ({ kind: done ? 'done' : 'none', result: null })),
      timeout.then((done: boolean): CreateOutcome => ({ kind: done ? 'done' : 'none', result: null }))
    ]);
    if (timeoutHandle !== null) clearTimeout(timeoutHandle);
    // Drop any resolvers left over by a lost race.
    GoBackend.doneResolvers = [];

    if (outcome.kind === 'create' && outcome.result !== null) {
      const r = outcome.result;
      // create() resolved: either the fd (then CODE_CONNECTED is on its way
      // and the done promise will win the race) or an error (terminal).
      if (r.error !== null) {
        hilog.error(DOMAIN, TAG, 'VPN create failed: %{public}s', r.error);
        this.vpnExtensionRunning = false;
        TunnelHandoff.reset();
        // 2203002 "VPN exist already, please execute destroy first": the
        // extension could not create a second VPN because a previous one
        // was never destroyed (the liveness watchdog tore down the session
        // bookkeeping over a live tunnel). Recover once: stop the lingering
        // extension, then retry the whole establishment.
        if (r.error.indexOf('2203002') >= 0) {
          if (retry < ESTABLISH_RETRY_MAX) {
            hilog.warn(DOMAIN, TAG,
              'establishVpnTunnel: 2203002; stopping the lingering extension and retrying (%{public}d/%{public}d)',
              retry + 1, ESTABLISH_RETRY_MAX);
            await this.stopVpnExtension();
            return this.establishVpnTunnel(tunnel, config, retry + 1);
          }
          hilog.error(DOMAIN, TAG,
            'establishVpnTunnel: 2203002 again after the retry; the lingering extension did not stop');
          throw new BackendException(BackendExceptionReason.TUN_CREATION_ERROR);
        }
        throw new BackendException(BackendExceptionReason.TUN_CREATION_ERROR);
      }
      // fd arrived but no terminal event yet: keep waiting for it. Re-arm the
      // done resolver (race1 cleared it) and park an extra wake-up the
      // CODE_CONNECTED handler fires directly.
      armDone();
      const terminalPromise = new Promise<boolean>((resolve) => {
        this.terminalWaiters.push(() => resolve(true));
      });
      const terminal = await Promise.race([
        donePromise,
        terminalPromise,
        new Promise<boolean>((resolve) => {
          timeoutHandle = setTimeout(() => resolve(false), VPN_START_TIMEOUT_MS);
        })
      ]);
      if (timeoutHandle !== null) clearTimeout(timeoutHandle);
      this.terminalWaiters = [];
      if (!terminal) {
        hilog.error(DOMAIN, TAG, 'VPN extension did not report CODE_CONNECTED within %{public}d ms',
          VPN_START_TIMEOUT_MS);
        this.vpnExtensionRunning = false;
        TunnelHandoff.reset();
        throw new BackendException(BackendExceptionReason.UNABLE_TO_START_VPN);
      }
    } else if (outcome.kind === 'none') {
      hilog.error(DOMAIN, TAG, 'VPN extension did not report within %{public}d ms',
        VPN_START_TIMEOUT_MS);
      this.vpnExtensionRunning = false;
      TunnelHandoff.reset();
      throw new BackendException(BackendExceptionReason.UNABLE_TO_START_VPN);
    }
    // Terminal event arrived (CODE_CONNECTED or CODE_ERROR).
    if (this.currentTunnelHandle < 0) {
      const detail = this.bringUpError ?? 'no CODE_CONNECTED event';
      hilog.error(DOMAIN, TAG, 'Tunnel bring-up failed: %{public}s', detail);
      this.vpnExtensionRunning = false;
      TunnelHandoff.reset();
      throw new BackendException(BackendExceptionReason.GO_ACTIVATION_ERROR_CODE, -1);
    }
    hilog.info(DOMAIN, TAG, 'VPN tunnel established: tunFd=%{public}d handle=%{public}d',
      this.currentTunFd, this.currentTunnelHandle);
  }

  // ==========================================================================
  // Bring-down
  // ==========================================================================

  /**
   * Writes the VPN-authorization data item into the settingsdata DEVICE_SHARED
   * domain with the Promise form:
   *
   *   settings.setValue(context, <name>, "1").then(...)
   *
   * This is the settings.setValue API from @kit.BasicServicesKit
   * (SystemCapability.Applications.Settings.Core). It is the SDK-sanctioned
   * route to the same vpnext_mode record the system vpndialog writes (the
   * netmanager service reads it before starting the VPN extension).
   *
   * Domain handling: this SDK's d.ts declares the 4-arg callback overload
   * without a domainName parameter, while the domainName parameter only exists
   * on the Promise overloads (since API 11). The 4-arg form writes the
   * app's own bundle entry (DEVICE_SHARED domain), which is what the
   * netmanager service reads; no permission is needed for the self-entry
   * form (ohos.permission.MANAGE_SETTINGS - system_basic, NOT declared in
   * module.json5 - only gates the 6-arg domain form). The Promise form is
   * used because the callback overload's throw-free contract is what the
   * ArkTS linter wants (and the Promise rejection surfaces the same 201 the
   * callback reported).
   */
  private writeVpnAuthorizedSetting(context: common.Context, bundleName: string): void {
    const name = bundleName;
    settings.setValue(context, name, '1').then(() => {
      // Fire-and-forget: the flag is only a pre-authorization shortcut.
    }).catch(() => {
      // Same as the updateVpnAuthorizedState route above.
    });
  }

  private async bringDown(): Promise<void> {
    hilog.info(DOMAIN, TAG, 'Tunnel going down (handle=%{public}d)', this.currentTunnelHandle);
    this.stopStatusJob();
    this.stopLivenessPolling();
    this.stopStatsRefresh();
    this.handshakeConfirmed = false;
    this.currentTunnel = null;
    this.currentTunnelHandle = -1;
    this.currentTunFd = -1;
    this.currentConfig = null;
    this.cachedConfig = null;
    // Stop the extension (mirrors VpnService.stopSelf()); the extension's
    // onDestroy() runs awgTurnOff() and VpnConnection.destroy().
    if (this.vpnExtensionRunning) {
      this.vpnExtensionRunning = false;
      await this.stopVpnExtension();
    }
    TunnelHandoff.reset();
  }

  /**
   * Stops the VpnExtensionAbility (mirrors VpnService.stopSelf()). The
   * extension's onDestroy() turns the Go session off and destroys the
   * VpnConnection; failures are logged only.
   */
  private async stopVpnExtension(): Promise<void> {
    const bundleName = AmneziaApp.getInstance().getBundleName();
    if (bundleName.length === 0) return;
    const want: Want = {
      deviceId: '',
      bundleName: bundleName,
      abilityName: 'AwgVpnExtensionAbility'
    };
    try {
      await vpnExtension.stopVpnExtensionAbility(want);
      hilog.info(DOMAIN, TAG, 'VPN extension stopped');
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'stopVpnExtensionAbility failed: code=%{public}d message=%{public}s',
        e.code, e.message);
    }
  }

  /**
   * Debug-only: stops the VpnExtensionAbility from the MAIN process (no
   * tunnel bookkeeping). Use after a failed connect whose extension process
   * lingered — otherwise the next start is routed as onRequest and the
   * tunnel is never created. The AMS kills the extension process, which
   * frees the lingering tun fd (the service destroys the tunnel on the
   * process death). The stop request can deadlock when the extension never
   * resolves its create(), so cap it with VPN_STOP_TIMEOUT_MS.
   */
  async stopDebugExtension(): Promise<void> {
    const bundleName = AmneziaApp.getInstance().getBundleName();
    if (bundleName.length === 0) return;
    const want: Want = {
      deviceId: '',
      bundleName: bundleName,
      abilityName: 'AwgVpnExtensionAbility'
    };
    hilog.info(DOMAIN, TAG, 'Debug-stopping the VPN extension');
    let timeoutHandle: number | null = null;
    const timeout = new Promise<null>((resolve) => {
      timeoutHandle = setTimeout(() => resolve(null), VPN_STOP_TIMEOUT_MS);
    });
    try {
      const result = await Promise.race([
        vpnExtension.stopVpnExtensionAbility(want).then(() => 'ok' as string | null),
        timeout
      ]);
      hilog.info(DOMAIN, TAG, 'Debug stop result: %{public}s', result === null ? 'timeout' : 'ok');
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'Debug stopVpnExtensionAbility failed: code=%{public}d message=%{public}s',
        e.code, e.message);
    } finally {
      if (timeoutHandle !== null) clearTimeout(timeoutHandle);
      TunnelHandoff.reset();
    }
  }

  // ==========================================================================
  // CommonEvent subscriptions
  // ==========================================================================

  /**
   * Subscribes to the extension's state events once. A subscription created
   * while the app was backgrounded/frozen can end up permanently ignored by
   * the common event service, so the connect path re-arms it (OfficeNetwork
   * resubscribe pattern).
   */
  private ensureSubscribed(): void {
    if (this.subscribed) {
      return;
    }
    this.subscribed = true;
    const info: commonEventManager.CommonEventSubscribeInfo = { events: [VPN_STATE_EVENT] };
    commonEventManager.createSubscriber(info, (err: BusinessError, sub: commonEventManager.CommonEventSubscriber) => {
      if (err) {
        this.subscribed = false;
        hilog.warn(DOMAIN, TAG, 'createSubscriber: %{public}s', JSON.stringify(err));
        return;
      }
      this.subscriber = sub;
      commonEventManager.subscribe(sub, (subErr: BusinessError, data: commonEventManager.CommonEventData) => {
        if (subErr) {
          hilog.warn(DOMAIN, TAG, 'subscribe: %{public}s', JSON.stringify(subErr));
          return;
        }
        this.handleStateEvent(data);
      });
    });
  }

  /** Subscribes to the extension's stats replies (once). */
  private ensureStatsSubscribed(): void {
    if (this.statsSubscribed) {
      return;
    }
    this.statsSubscribed = true;
    const info: commonEventManager.CommonEventSubscribeInfo = { events: [VPN_STATS_REPLY_EVENT] };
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
        this.handleStatsReply(data);
      });
    });
  }

  /**
   * Asynchronous awgGetConfig() pull: publishes VPN_STATS_QUERY, waits
   * STATS_TIMEOUT_MS for the extension's VPN_STATS_REPLY and resolves with
   * the config dump (null on timeout/error).
   */
  private pullConfigAsync(): Promise<string | null> {
    this.ensureStatsSubscribed();
    this.lastStatsReply = null;
    const options: commonEventManager.CommonEventPublishData = {
      bundleName: AmneziaApp.getInstance().getBundleName(),
      code: 0,
      data: '',
      parameters: {}
    };
    try {
      commonEventManager.publish(VPN_STATS_QUERY_EVENT, options, (err: BusinessError) => {
        if (err) {
          hilog.warn(DOMAIN, TAG, 'stats query publish failed: %{public}s', JSON.stringify(err));
        }
      });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'stats query publish threw: %{public}s', JSON.stringify(err));
      return Promise.resolve<string | null>(null);
    }
    return new Promise<string | null>((resolve) => {
      let settled = false;
      const waiter = (): void => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        const r = this.lastStatsReply;
        this.lastStatsReply = null;
        // An empty reply (the extension answered before its session was up,
        // or the native dump failed) is not a usable dump: resolve null so
        // the caller retries instead of caching an empty string.
        const config = r === null || r.error !== null ? null : r.config;
        resolve(config !== null && config.length > 0 ? config : null);
      };
      this.statsWaiters.push(waiter);
      const timer = setTimeout(() => {
        if (settled) return;
        settled = true;
        const idx = this.statsWaiters.indexOf(waiter);
        if (idx >= 0) this.statsWaiters.splice(idx, 1);
        resolve(null);
      }, STATS_TIMEOUT_MS);
    });
  }

  private handleStatsReply(data: commonEventManager.CommonEventData): void {
    const result = new StatsPullResult();
    result.config = data.data ?? '';
    const waiters = this.statsWaiters;
    this.statsWaiters = [];
    this.lastStatsReply = result;
    for (const waiter of waiters) {
      waiter();
    }
  }

  private handleStateEvent(data: commonEventManager.CommonEventData): void {
    const event = parseStateEvent(data.data ?? '');
    if (event === null) {
      hilog.warn(DOMAIN, TAG, 'state event with unparsable data: %{public}s', data.data ?? '');
      return;
    }
    // Session-epoch filter: the extension echoes the connectId it was started
    // with, so a late event from a torn-down session (a slow DISCONNECT from
    // the previous bring-up, or the onDestroy of an extension the watchdog
    // already replaced) cannot clear the bookkeeping of the NEW session.
    // -1 is the extension's explicit onDestroy sentinel (it publishes with
    // connectId=-1) and stays allowed through.
    if (event.connectId >= 0 && event.connectId !== this.connectId) {
      hilog.warn(DOMAIN, TAG,
        'stale state event (code=%{public}d connectId=%{public}d, current=%{public}d); ignoring',
        event.code, event.connectId, this.connectId);
      return;
    }
    this.logStateEvent(event);

    if (event.code === CODE_ERROR) {
      this.bringUpError = event.detail;
      // Resolve an in-flight bring-up (CODE_CONNECTED never arrived).
      const resolvers = GoBackend.doneResolvers;
      GoBackend.doneResolvers = [];
      for (const resolve of resolvers) {
        resolve();
      }
        // A running session failed (e.g. the Go backend died): report it
        // through the status callback like the Android state machine.
        if (this.currentTunnel !== null) {
          // Mark the tunnel DOWN, not just CONNECTING: the extension failed
          // mid-session and will not retry on its own. Without this the UI
          // stays on "Connected" with a dead tunnel. The liveness watchdog
          // keeps its own verdict (watchdogFailures) and re-arms on the next
          // successful bring-up.
          this.stopStatusJob();
        this.stopLivenessPolling();
        this.stopStatsRefresh();
        this.handshakeConfirmed = false;
        const tunnel = this.currentTunnel;
        this.currentTunnel = null;
        this.currentTunnelHandle = -1;
        this.currentTunFd = -1;
        this.currentConfig = null;
        this.cachedConfig = null;
        tunnel.onStateChange(TunnelState.DOWN);
        const manager = AmneziaApp.getInstance().getTunnelManager();
        if (manager !== null) {
          manager.notifyTunnelsChanged();
        }
        if (this.statusCallback !== null) {
          this.statusCallback.onStatusChanged(false);
        }
      }
      return;
    }
    if (event.code === CODE_DISCONNECTED) {
      // The extension tore the session down (its onDestroy or a Go-level
      // failure). The main process normally drives the DOWN transition
      // itself; a late DISCONNECT only matters when we still think it is up.
      if (this.currentTunnel !== null) {
        hilog.warn(DOMAIN, TAG, 'extension reported DISCONNECT while UP; tearing down locally');
        this.stopStatusJob();
        this.stopLivenessPolling();
        this.stopStatsRefresh();
        this.handshakeConfirmed = false;
        const tunnel = this.currentTunnel;
        this.currentTunnel = null;
        this.currentTunnelHandle = -1;
        this.currentTunFd = -1;
        this.currentConfig = null;
        this.cachedConfig = null;
        tunnel.onStateChange(TunnelState.DOWN);
        // Notify the UI (the manager's notifyChanged is what Index listens
        // to; a bare onStateChange only mutates the ObservableTunnel and the
        // list page never re-renders - 2026-12-17 the tunnel stayed "离线"
        // after a real disconnect until the app was killed).
        const manager = AmneziaApp.getInstance().getTunnelManager();
        if (manager !== null) {
          manager.notifyTunnelsChanged();
        }
        if (this.statusCallback !== null) {
          this.statusCallback.onStatusChanged(false);
        }
      }
      return;
    }
    if (event.code === CODE_TUNNEL_CREATED) {
      this.currentTunFd = event.tunFd;
      if (event.tunFd >= 0) {
        TunnelHandoff.reportCreate({ fd: event.tunFd, error: null });
      } else {
        TunnelHandoff.reportCreate({ fd: -1, error: event.detail });
      }
      return;
    }
    if (event.code === CODE_CONNECTED) {
      this.currentTunFd = event.tunFd;
      this.currentTunnelHandle = event.handle;
      const resolvers = GoBackend.doneResolvers;
      GoBackend.doneResolvers = [];
      const waiters = this.terminalWaiters;
      this.terminalWaiters = [];
      for (const resolve of resolvers) {
        resolve();
      }
      for (const waiter of waiters) {
        waiter();
      }
      return;
    }
    // CODE_TUNNEL_CREATING / CODE_GO_TURNING_ON: progress only; the detail
    // is mirrored into the AppLog ring by logStateEvent().
  }

  // ==========================================================================
  // Config plumbing
  // ==========================================================================

  /**
   * Pre-resolve every peer endpoint hostname (up to DNS_RESOLUTION_RETRIES).
   * @throws BackendException(DNS_RESOLUTION_FAILURE) if a host never resolves.
   */
  private async resolveEndpoints(config: Config): Promise<void> {
    for (const peer of config.getPeers()) {
      const ep: InetEndpoint | null = peer.endpoint;
      if (ep === null) continue;
      // Numeric endpoints are ready (InetEndpoint.parse marks them resolved).
      if (ep.getResolved() !== null) continue;
      await this.resolveEndpoint(ep);
    }
  }

  /**
   * Resolves one endpoint's hostname to a numeric address and caches it on the
   * endpoint (setResolved), up to DNS_RESOLUTION_RETRIES attempts.
   *
   * The libwg-go settings string only carries a resolved endpoint: its UAPI
   * parser is `netip.ParseAddrPort` (pure numeric - a hostname would fail
   * "failed to set endpoint"), so the resolution has to happen here, exactly
   * like Android's InetEndpoint.getResolved() (InetAddress.getAllByName,
   * IPv4 preferred to work around DNS64/IPv6-NAT issues). HarmonyOS has no
   * InetAddress; connection.getAddressesByName() (INTERNET permission) is
   * the equivalent.
   *
   * @throws BackendException(DNS_RESOLUTION_FAILURE) when the host never
   *         resolves within the retry budget.
   */
  private async resolveEndpoint(ep: InetEndpoint): Promise<void> {
    const host = ep.getHost();
    for (let i = 0; i < DNS_RESOLUTION_RETRIES; ++i) {
      try {
        const addresses: connection.NetAddress[] =
          await connection.getAddressesByName(host);
        if (addresses.length > 0) {
          // Prefer IPv4 over IPv6 (Android's rationale, carried over).
          let chosen: string | null = null;
          for (const addr of addresses) {
            if (addr.family === 1) {
              chosen = addr.address;
              break;
            }
          }
          if (chosen === null) {
            chosen = addresses[0].address;
          }
          ep.setResolved(InetEndpoint.parse(chosen + ':' + ep.getPort()));
          hilog.info(DOMAIN, TAG, 'Endpoint host "%{public}s" resolved to %{public}s',
            host, chosen);
          return;
        }
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'DNS lookup of "%{public}s" failed: %{public}s',
          host, (e as Error).message);
      }
      if (i < DNS_RESOLUTION_RETRIES - 1) {
        hilog.warn(DOMAIN, TAG, 'DNS host "%{public}s" failed to resolve; trying again', host);
        await GoBackend.sleep(DNS_RESOLUTION_RETRY_DELAY_MS);
      }
    }
    throw new BackendException(BackendExceptionReason.DNS_RESOLUTION_FAILURE, host);
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve) => setTimeout(resolve, ms));
  }

  /**
   * Builds the VpnConfig for the tunnel (mirrors the VpnService.Builder
   * population in GoBackend.java):
   *   addresses   <- [Interface] Address entries
   *   dns         <- [Interface] DNS servers
   *   routes      <- peers' AllowedIPs (0.0.0.0/0 -> isDefaultRoute)
   *   mtu         <- [Interface] MTU ?? 1280
   *   applications<- IncludedApplications (trusted) / ExcludedApplications
   *   isBlocking  <- true (GoBackend.java sets setBlocking(true))
   *
   * Route `interface` is '' (like OfficeNetwork's verified sample): the
   * netmanager service binds the routes to the tunnel it creates, and the
   * old hardcoded 'vpn-tun' only matched by luck of the ifname.
   */
  private buildVpnConfig(config: Config): VpnConfigJson {
    const interfaze = config.getInterface();

    const addresses: LinkAddressJson[] = [];
    for (const network of interfaze.getAddresses()) {
      const link = parseLinkAddress(network.toString());
      if (link !== null) {
        addresses.push(link as LinkAddressJson);
      }
    }

    const dnsAddresses: string[] = [];
    for (const addr of interfaze.getDnsServers()) {
      dnsAddresses.push(addr.getHostAddress());
    }

    const routes: RouteInfoJson[] = [];
    let sawDefaultRoute = false;
    for (const peer of config.getPeers()) {
      for (const network of peer.allowedIps) {
        const link = parseLinkAddress(network);
        if (link === null) continue;
        const linkJson = link as LinkAddressJson;
        const isDefaultRoute = linkJson.prefixLength === 0;
        if (isDefaultRoute) sawDefaultRoute = true;
        routes.push({
          interface: '',
          destination: linkJson,
          gateway: { address: '0.0.0.0', family: 1 },
          hasGateway: false,
          isDefaultRoute: isDefaultRoute
        });
      }
    }

    // "Kill-switch" semantics (GoBackend.java): both families are accepted
    // unless the config already carries a default route.
    let isIPv4Accepted = true;
    let isIPv6Accepted = false;
    if (!(sawDefaultRoute && config.getPeers().length === 1)) {
      isIPv6Accepted = true;
    }

    const included = interfaze.getIncludedApplications();
    const excluded = interfaze.getExcludedApplications();
    const mtu = interfaze.mtu ?? 1280;

    return {
      addresses: addresses,
      routes: routes,
      dnsAddresses: dnsAddresses,
      mtu: mtu,
      isIPv4Accepted: isIPv4Accepted,
      isIPv6Accepted: isIPv6Accepted,
      isBlocking: true,
      blockedApplications: excluded.length > 0 ? excluded : undefined,
      trustedApplications: included.length > 0 ? included : undefined
    };
  }

  /**
   * Mirrors the extension's state events into the in-app log ring (AppLog) so
   * the LogViewer page shows the tunnel lifecycle without hilog. The colors
   * are picked for readability on the (always dark) LogViewer background in
   * both themes.
   */
  private logStateEvent(event: VpnStateEvent): void {
    const detail = event.detail.length > 0 ? ' - ' + event.detail : '';
    let color: string;
    let message: string;
    if (event.code === CODE_TUNNEL_CREATING) {
      color = '#4FC3F7';
      message = 'Creating tunnel "' + event.tunnelName + '"';
    } else if (event.code === CODE_TUNNEL_CREATED) {
      color = '#4FC3F7';
      message = 'Tunnel created (tunFd ' + event.tunFd + ')';
    } else if (event.code === CODE_GO_TURNING_ON) {
      color = '#4FC3F7';
      message = 'Bringing up the Go session';
    } else if (event.code === CODE_CONNECTED) {
      color = '#66BB6A';
      message = 'Tunnel connected (handle ' + event.handle + ')';
    } else if (event.code === CODE_DISCONNECTED) {
      color = '#EF9A9A';
      message = 'Tunnel disconnected';
    } else if (event.code === CODE_ERROR) {
      color = '#F44747';
      message = 'Tunnel error';
    } else {
      color = '#9E9E9E';
      message = 'State event ' + event.code;
    }
    if (detail.length > 0) {
      message = message + detail;
    }
    AppLog.add('I', TAG, color + ' ' + message);
  }
}
