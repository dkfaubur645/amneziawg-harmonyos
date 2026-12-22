/**
 * Application-level singleton that holds shared state.
 * Ported from Application.kt.
 *
 * Owns the NetworkState and the chosen Backend, and mediates between them
 * and the TunnelManager.
 *
 * Userspace-only build (no root): the tunnel is brought up by the GoBackend
 * (libwg-go.so) through the HarmonyOS VpnExtensionAbility, so the kernel
 * backend (AwgQuickBackend + RootShell + ToolsInstaller) is not wired up.
 */

import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Backend } from './backend/Backend';
import { GoBackend } from './backend/GoBackend';
import { TunnelManager } from './model/TunnelManager';
import { FileConfigStore } from './configstore/FileConfigStore';
import { UserKnobs } from './util/UserKnobs';
import { NetworkState, NetworkType } from './util/NetworkState';
import { ErrorMessages } from './util/ErrorMessages';
import { QuantityFormatter } from './util/QuantityFormatter';
import { NativeHolder } from './native/NativeModule';
import { AppLog } from './util/AppLog';

const TAG = 'AmneziaWG/AmneziaApp';
const DOMAIN: number = 0x0001;

export class AmneziaApp {
  private static instance: AmneziaApp | null = null;
  private context: common.UIAbilityContext | null = null;
  private bundleName: string = '';
  private backend: Backend | null = null;
  private tunnelManager: TunnelManager | null = null;
  private networkState: NetworkState | null = null;
  private initComplete: boolean = false;
  private initWaiters: (() => void)[] = [];

  static getInstance(): AmneziaApp {
    if (AmneziaApp.instance === null) {
      AmneziaApp.instance = new AmneziaApp();
    }
    return AmneziaApp.instance;
  }

  /**
   * Resolves when init() has finished (or immediately if it already has).
   * Pages call this instead of racing EntryAbility.onCreate, which may still
   * be awaiting tunnel enumeration when the first page's aboutToAppear runs.
   */
  static waitInit(app: AmneziaApp): Promise<void> {
    if (app.initComplete) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve) => {
      app.initWaiters.push(resolve);
    });
  }

  private notifyInitComplete(): void {
    this.initComplete = true;
    const waiters = this.initWaiters;
    this.initWaiters = [];
    for (const waiter of waiters) {
      waiter();
    }
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    this.bundleName = context.abilityInfo.bundleName;
    hilog.info(DOMAIN, TAG, 'AmneziaApp init');
    AppLog.info(TAG, 'AmneziaApp init');

    // Preferences + config store + tunnel manager.
    await UserKnobs.init(context);
    const configStore = new FileConfigStore(context);
    this.tunnelManager = new TunnelManager(configStore);

    // Formatters / error messages need the resource manager.
    QuantityFormatter.init(context);
    ErrorMessages.init(context);

    // Load the native module (libwg-go bridge + VPN helpers).
    const native = NativeHolder.load();
    hilog.info(DOMAIN, TAG, 'Native module: %{public}s', native !== null ? 'loaded' : 'unavailable');
    AppLog.info(TAG, 'Native module: ' + (native !== null ? 'loaded' : 'unavailable'));

    // Network state (used to decide whether to tear down / retry tunnels).
    this.networkState = new NetworkState((oldType: NetworkType, newType: NetworkType) => {
      this.onNetworkChange(oldType, newType);
    });

    // Userspace-only build: the GoBackend (libwg-go.so) drives the tunnel
    // through the HarmonyOS VpnExtensionAbility. The kernel backend
    // (AwgQuickBackend, needs root + awg/awg-quick) is not wired up.
    hilog.info(DOMAIN, TAG, 'Using GoBackend (userspace)');
    AppLog.info(TAG, 'Using GoBackend (userspace)');
    this.backend = new GoBackend();
    this.tunnelManager.setBackend(this.backend);
    this.tunnelManager.setContext(context);
    await this.tunnelManager.onCreate();

    // Bind the network listener (best-effort; needs ohos.permission.GET_NETWORK_INFO,
    // declared normal-level in module.json5).
    try {
      await this.networkState.bindNetworkListener();
    } catch {
      hilog.warn(DOMAIN, TAG, 'Failed to bind network listener');
      AppLog.warn(TAG, 'Failed to bind network listener');
    }
    AppLog.info(TAG, 'AmneziaApp init complete');
    this.notifyInitComplete();
  }

  getBackend(): Backend | null {
    return this.backend;
  }

  getTunnelManager(): TunnelManager | null {
    return this.tunnelManager;
  }

  getContext(): common.UIAbilityContext | null {
    return this.context;
  }

  getBundleName(): string {
    return this.bundleName;
  }

  /**
   * Called when the active network changes. Mirrors the Android behaviour of
   * refreshing tunnel states (and, for the kernel backend, potentially
   * re-establishing a tunnel that lost its underlying network).
   */
  private onNetworkChange(oldType: NetworkType, newType: NetworkType): void {
    hilog.info(DOMAIN, TAG, 'Network changed: %{public}d -> %{public}d', oldType, newType);
    AppLog.info(TAG, 'Network changed: ' + oldType + ' -> ' + newType);
    if (this.tunnelManager !== null) {
      this.tunnelManager.refreshTunnelStates();
    }
  }
}
