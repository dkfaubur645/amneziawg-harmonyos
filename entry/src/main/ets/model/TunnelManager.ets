/**
 * TunnelManager - maintains and mediates changes to the set of available
 * AmneziaWG tunnels.
 * Ported from TunnelManager.kt.
 */

import { Tunnel, TunnelState, Statistics, Backend, StatusCallback, isTunnelNameInvalid } from '../backend/Backend';
import { Config } from '../config/Config';
import { ConfigStore } from '../configstore/ConfigStore';
import { ObservableTunnel, ConnectionStatus, TunnelManagerLike } from './ObservableTunnel';
import { UserKnobs } from '../util/UserKnobs';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'AmneziaWG/TunnelManager';
const DOMAIN: number = 0x0001;

export class TunnelManager implements TunnelManagerLike {
  private configStore: ConfigStore;
  private context: common.UIAbilityContext | null = null;
  private tunnelMap: Map<string, ObservableTunnel> = new Map();
  private backend: Backend | null = null;
  private lastUsedTunnel: ObservableTunnel | null = null;
  private onTunnelsChanged: (() => void) | null = null;

  constructor(configStore: ConfigStore) {
    this.configStore = configStore;
  }

  setBackend(backend: Backend): void {
    this.backend = backend;
  }

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  setOnTunnelsChanged(callback: () => void): void {
    this.onTunnelsChanged = callback;
  }

  private notifyChanged(): void {
    if (this.onTunnelsChanged !== null) {
      this.onTunnelsChanged();
    }
  }

  /**
   * Public notification entry for external status callbacks (TunnelStatusCallback
   * in the Backend interface): fires when the connection status changes without
   * going through setTunnelState, so the main list re-renders.
   */
  notifyTunnelsChanged(): void {
    this.notifyChanged();
  }

  private addToList(name: string, config: Config | null, state: TunnelState): ObservableTunnel {
    const tunnel = new ObservableTunnel(this, name, config, state);
    this.tunnelMap.set(name, tunnel);
    return tunnel;
  }

  getTunnels(): ObservableTunnel[] {
    return Array.from(this.tunnelMap.values()).sort((a, b) => a.getName().localeCompare(b.getName()));
  }

  getTunnel(name: string): ObservableTunnel | undefined {
    return this.tunnelMap.get(name);
  }

  containsKey(name: string): boolean {
    return this.tunnelMap.has(name);
  }

  async create(name: string, config: Config): Promise<ObservableTunnel> {
    if (isTunnelNameInvalid(name)) {
      throw new Error('Invalid tunnel name');
    }
    if (this.tunnelMap.has(name)) {
      throw new Error(`Tunnel "${name}" already exists`);
    }
    const saved = await this.configStore.create(name, config);
    const tunnel = this.addToList(name, saved, TunnelState.DOWN);
    this.notifyChanged();
    return tunnel;
  }

  async delete(tunnel: ObservableTunnel): Promise<void> {
    const originalState = tunnel.getState();
    const wasLastUsed = tunnel === this.lastUsedTunnel;
    if (wasLastUsed) this.setLastUsedTunnelInternal(null);
    this.tunnelMap.delete(tunnel.getName());
    try {
      if (originalState === TunnelState.UP && this.backend !== null) {
        await this.backend.setState(tunnel, TunnelState.DOWN, null);
      }
      try {
        await this.configStore.delete(tunnel.getName());
      } catch (e) {
        hilog.error(DOMAIN, TAG, 'delete(%{public}s): store removal failed: %{public}s',
          tunnel.getName(), (e as Error).message);
        if (originalState === TunnelState.UP && this.backend !== null) {
          await this.backend.setState(tunnel, TunnelState.UP, tunnel.getConfig());
        }
        throw e as Error;
      }
    } catch (e) {
      // Failure: put the tunnel back.
      this.tunnelMap.set(tunnel.getName(), tunnel);
      if (wasLastUsed) this.setLastUsedTunnelInternal(tunnel);
      throw e as Error;
    }
    this.notifyChanged();
  }

  getLastUsedTunnel(): ObservableTunnel | null {
    return this.lastUsedTunnel;
  }

  setLastUsedTunnel(tunnel: ObservableTunnel | null): void {
    this.setLastUsedTunnelInternal(tunnel);
    UserKnobs.setLastUsedTunnel(tunnel?.getName() ?? null);
  }

  private setLastUsedTunnelInternal(tunnel: ObservableTunnel | null): void {
    if (tunnel === this.lastUsedTunnel) return;
    this.lastUsedTunnel = tunnel;
  }

  async getTunnelConfig(tunnel: ObservableTunnel): Promise<Config> {
    const config = await this.configStore.load(tunnel.getName());
    return tunnel.onConfigChanged(config) as Config;
  }

  async onCreate(): Promise<void> {
    try {
      const present = await this.configStore.enumerate();
      const running = this.backend !== null ? this.backend.getRunningTunnelNames() : [];
      await this.onTunnelsLoaded(present, running);
      this.setupStatusCallbacks();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'onCreate failed: %{public}s', (e as Error).message);
    }
  }

  private async onTunnelsLoaded(present: string[], running: string[]): Promise<void> {
    for (const name of present) {
      this.addToList(name, null, running.includes(name) ? TunnelState.UP : TunnelState.DOWN);
    }
    const lastUsedName = await UserKnobs.getLastUsedTunnel();
    if (lastUsedName !== null) {
      const t = this.tunnelMap.get(lastUsedName);
      if (t !== undefined) {
        this.setLastUsedTunnelInternal(t);
      }
    }
    this.notifyChanged();
  }

  private setupStatusCallbacks(): void {
    if (this.backend === null) return;
    try {
      const callback = new TunnelStatusCallback(this);
      this.backend.setStatusCallback(callback);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Failed to setup status callbacks: %{public}s', (e as Error).message);
    }
  }

  async refreshTunnelStates(): Promise<void> {
    if (this.backend === null) return;
    try {
      const running = this.backend.getRunningTunnelNames();
      for (const tunnel of this.tunnelMap.values()) {
        tunnel.onStateChanged(running.includes(tunnel.getName()) ? TunnelState.UP : TunnelState.DOWN);
      }
      this.notifyChanged();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'refreshTunnelStates failed: %{public}s', (e as Error).message);
    }
  }

  async setTunnelConfig(tunnel: ObservableTunnel, config: Config): Promise<Config> {
    if (this.backend !== null) {
      await this.backend.setState(tunnel, tunnel.getState(), config);
    }
    await this.configStore.save(tunnel.getName(), config);
    return tunnel.onConfigChanged(config) as Config;
  }

  async setTunnelName(tunnel: ObservableTunnel, name: string): Promise<string> {
    if (isTunnelNameInvalid(name)) {
      throw new Error('Invalid tunnel name');
    }
    if (this.tunnelMap.has(name)) {
      throw new Error(`Tunnel "${name}" already exists`);
    }
    const originalState = tunnel.getState();
    const wasLastUsed = tunnel === this.lastUsedTunnel;
    if (wasLastUsed) this.setLastUsedTunnelInternal(null);
    this.tunnelMap.delete(tunnel.getName());
    let throwable: Error | null = null;
    let newName: string | null = null;
    try {
      if (originalState === TunnelState.UP && this.backend !== null) {
        await this.backend.setState(tunnel, TunnelState.DOWN, null);
      }
      await this.configStore.rename(tunnel.getName(), name);
      newName = tunnel.onNameChanged(name);
      if (originalState === TunnelState.UP && this.backend !== null) {
        await this.backend.setState(tunnel, TunnelState.UP, tunnel.getConfig());
      }
    } catch (e) {
      throwable = e as Error;
      // On failure we don't know the state; fix it.
      await this.getTunnelState(tunnel);
    }
    // Add the tunnel back under whatever name it thinks it has.
    this.tunnelMap.set(tunnel.getName(), tunnel);
    if (wasLastUsed) this.setLastUsedTunnelInternal(tunnel);
    if (throwable !== null) throw throwable;
    this.notifyChanged();
    return newName!;
  }

  async setTunnelState(tunnel: ObservableTunnel, state: TunnelState): Promise<TunnelState> {
    let newState = tunnel.getState();
    let throwable: Error | null = null;
    try {
      if (this.backend !== null) {
        newState = await this.backend.setState(tunnel, state, await tunnel.getConfigAsync());
        if (newState === TunnelState.UP) {
          this.setLastUsedTunnel(tunnel);
        }
      }
    } catch (e) {
      throwable = e as Error;
    }
    tunnel.onStateChanged(newState);
    this.notifyChanged();
    if (throwable !== null) throw throwable;
    return newState;
  }

  async getTunnelState(tunnel: ObservableTunnel): Promise<TunnelState> {
    if (this.backend !== null) {
      return tunnel.onStateChanged(await this.backend.getState(tunnel));
    }
    return tunnel.getState();
  }

  async getTunnelStatistics(tunnel: ObservableTunnel): Promise<Statistics> {
    if (this.backend !== null) {
      return tunnel.onStatisticsChanged(await this.backend.getStatistics(tunnel)) as Statistics;
    }
    return tunnel.getStatistics() ?? new Statistics();
  }
}

/**
 * StatusCallback implementation for TunnelManager.
 */
class TunnelStatusCallback implements StatusCallback {
  private manager: TunnelManager;

  constructor(manager: TunnelManager) {
    this.manager = manager;
  }

  onStatusChanged(connected: boolean): void {
    // Find the currently active tunnel.
    let changed = false;
    for (const tunnel of this.manager.getTunnels()) {
      if (tunnel.getState() === TunnelState.UP) {
        const newStatus = connected ? ConnectionStatus.CONNECTED : ConnectionStatus.CONNECTING;
        if (tunnel.getConnectionStatus() !== newStatus) {
          tunnel.onConnectionStatusChanged(newStatus);
          changed = true;
        }
      }
    }
    // Notify so the main list re-renders: this fires when the handshake
    // confirms the connection while the list page is off-screen, and the
    // page only reloads on onPageShow (a fresh array alone would not
    // re-render reused @ObjectLink children).
    if (changed) {
      this.manager.notifyTunnelsChanged();
    }
  }
}
