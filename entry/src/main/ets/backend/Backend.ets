/**
 * Tunnel states, Backend interface, and Statistics.
 * Ported from Tunnel.java, Backend.java, Statistics.java, StatusCallback.java,
 * and BackendException.java.
 */

import { Config } from '../config/Config';

// ==================== Tunnel State ====================
export enum TunnelState {
  DOWN,
  TOGGLE,
  UP
}

// ==================== Tunnel Interface ====================
export interface Tunnel {
  getName(): string;
  onStateChange(newState: TunnelState): void;
}

// ==================== Backend Exception ====================
export enum BackendExceptionReason {
  UNKNOWN_KERNEL_MODULE_NAME,
  AWG_QUICK_CONFIG_ERROR_CODE,
  TUNNEL_MISSING_CONFIG,
  VPN_NOT_AUTHORIZED,
  UNABLE_TO_START_VPN,
  TUN_CREATION_ERROR,
  GO_ACTIVATION_ERROR_CODE,
  DNS_RESOLUTION_FAILURE
}

export class BackendException extends Error {
  readonly reason: BackendExceptionReason;
  readonly format: (string | number)[];

  constructor(reason: BackendExceptionReason, ...format: (string | number)[]) {
    super(`BackendException: ${BackendExceptionReason[reason]}`);
    this.reason = reason;
    this.format = format;
  }

  getReason(): BackendExceptionReason {
    return this.reason;
  }

  getFormat(): (string | number)[] {
    return this.format;
  }
}

// ==================== Peer Statistics ====================
export interface PeerStats {
  rxBytes: number;
  txBytes: number;
  latestHandshakeEpochMillis: number;
}

// ==================== Statistics ====================
export class Statistics {
  private stats: Map<string, PeerStats> = new Map();
  private lastTouched: number = Date.now();

  add(keyHex: string, rxBytes: number, txBytes: number, latestHandshake: number): void {
    this.stats.set(keyHex, { rxBytes, txBytes, latestHandshakeEpochMillis: latestHandshake });
    this.lastTouched = Date.now();
  }

  isStale(): boolean {
    return Date.now() - this.lastTouched > 900;
  }

  peer(keyHex: string): PeerStats | undefined {
    return this.stats.get(keyHex);
  }

  peers(): string[] {
    return Array.from(this.stats.keys());
  }

  totalRx(): number {
    let rx = 0;
    for (const val of this.stats.values()) {
      rx += val.rxBytes;
    }
    return rx;
  }

  totalTx(): number {
    let tx = 0;
    for (const val of this.stats.values()) {
      tx += val.txBytes;
    }
    return tx;
  }
}

// ==================== Status Callback ====================
export interface StatusCallback {
  onStatusChanged(connected: boolean): void;
}

// ==================== Backend Interface ====================
export interface Backend {
  getRunningTunnelNames(): string[];
  getState(tunnel: Tunnel): TunnelState;
  getStatistics(tunnel: Tunnel): Statistics;
  getVersion(): string;
  setState(tunnel: Tunnel, state: TunnelState, config: Config | null): Promise<TunnelState>;
  setStatusCallback(callback: StatusCallback | null): void;
}

// ==================== Tunnel name validation ====================
const NAME_PATTERN: RegExp = /^[a-zA-Z0-9_=+.-]{1,15}$/;

export function isTunnelNameInvalid(name: string): boolean {
  return !NAME_PATTERN.test(name);
}
