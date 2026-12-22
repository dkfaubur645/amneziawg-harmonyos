/**
 * ObservableTunnel - wraps a Tunnel with observable state.
 * Ported from ObservableTunnel.kt.
 */

import { Tunnel, TunnelState, Statistics } from '../backend/Backend';
import { Config } from '../config/Config';

export enum ConnectionStatus {
  DISCONNECTED,
  CONNECTING,
  CONNECTED
}

/**
 * @Observed so list items bound through @ObjectLink (TunnelListItem in
 * Index.ets) re-render when the wrapped fields change in place. Without it,
 * ForEach key reuse (the object identity and name are stable) keeps the
 * stale child component on screen after a connect/disconnect or a stats
 * refresh.
 */
@Observed
export class ObservableTunnel implements Tunnel {
  private manager: TunnelManagerLike;
  private tunnelName: string;
  private tunnelConfig: Config | null;
  private tunnelState: TunnelState;
  private connectionStatus: ConnectionStatus = ConnectionStatus.DISCONNECTED;
  private statistics: Statistics | null = null;

  constructor(manager: TunnelManagerLike, name: string, config: Config | null, state: TunnelState) {
    this.manager = manager;
    this.tunnelName = name;
    this.tunnelConfig = config;
    this.tunnelState = state;
  }

  getName(): string {
    return this.tunnelName;
  }

  getState(): TunnelState {
    return this.tunnelState;
  }

  getConfig(): Config | null {
    // Opportunistically fetch a cached config if we don't have one.
    if (this.tunnelConfig === null) {
      this.manager.getTunnelConfig(this).catch(() => { /* logged by manager */ });
    }
    return this.tunnelConfig;
  }

  getStatistics(): Statistics | null {
    // Opportunistically refresh stale statistics.
    if (this.statistics === null || this.statistics.isStale()) {
      this.manager.getTunnelStatistics(this).catch(() => { /* logged by manager */ });
    }
    return this.statistics;
  }

  getConnectionStatus(): ConnectionStatus {
    return this.connectionStatus;
  }

  onStateChange(newState: TunnelState): TunnelState {
    return this.onStateChanged(newState);
  }

  onStateChanged(state: TunnelState): TunnelState {
    if (state !== TunnelState.UP) {
      this.onStatisticsChanged(null);
      this.onConnectionStatusChanged(ConnectionStatus.DISCONNECTED);
    } else if (this.connectionStatus === ConnectionStatus.DISCONNECTED) {
      // When state changes to UP, set to CONNECTING until the handshake confirms.
      this.onConnectionStatusChanged(ConnectionStatus.CONNECTING);
    }
    this.tunnelState = state;
    return state;
  }

  onConfigChanged(config: Config | null): Config | null {
    this.tunnelConfig = config;
    return config;
  }

  onStatisticsChanged(stats: Statistics | null): Statistics | null {
    this.statistics = stats;
    return stats;
  }

  onConnectionStatusChanged(status: ConnectionStatus): ConnectionStatus {
    if (status !== this.connectionStatus) {
      this.connectionStatus = status;
    }
    return status;
  }

  onNameChanged(newName: string): string {
    this.tunnelName = newName;
    return newName;
  }

  async setNameAsync(name: string): Promise<string> {
    if (name !== this.tunnelName) {
      return this.manager.setTunnelName(this, name);
    }
    return this.tunnelName;
  }

  async setStateAsync(state: TunnelState): Promise<TunnelState> {
    if (state !== this.tunnelState) {
      return this.manager.setTunnelState(this, state);
    }
    return this.tunnelState;
  }

  async getConfigAsync(): Promise<Config | null> {
    return this.tunnelConfig ?? this.manager.getTunnelConfig(this);
  }

  async setConfigAsync(config: Config): Promise<Config> {
    if (config !== this.tunnelConfig) {
      return this.manager.setTunnelConfig(this, config);
    }
    const current = this.tunnelConfig;
    return current !== null ? current : config;
  }

  async getStatisticsAsync(): Promise<Statistics> {
    const stats = this.statistics;
    if (stats === null || stats.isStale()) {
      return this.manager.getTunnelStatistics(this);
    }
    return stats;
  }

  async deleteAsync(): Promise<void> {
    return this.manager.delete(this);
  }
}

export interface TunnelManagerLike {
  getTunnels(): ObservableTunnel[];
  getTunnel(name: string): ObservableTunnel | undefined;
  getTunnelConfig(tunnel: ObservableTunnel): Promise<Config>;
  getTunnelState(tunnel: ObservableTunnel): Promise<TunnelState>;
  getTunnelStatistics(tunnel: ObservableTunnel): Promise<Statistics>;
  setTunnelState(tunnel: ObservableTunnel, state: TunnelState): Promise<TunnelState>;
  setTunnelName(tunnel: ObservableTunnel, name: string): Promise<string>;
  setTunnelConfig(tunnel: ObservableTunnel, config: Config): Promise<Config>;
  delete(tunnel: ObservableTunnel): Promise<void>;
}
