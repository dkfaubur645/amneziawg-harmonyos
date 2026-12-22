/**
 * NetworkState - tracks the active network (WiFi/cellular/other) and whether
 * it is validated, firing a callback on change.
 * Ported from ui/src/main/java/org/amnezia/awg/util/NetworkState.kt.
 *
 * Android used ConnectivityManager + NetworkCallback; HarmonyOS uses
 * @ohos.net.connection:
 *   - connection.createNetConnection(specifier) -> NetConnection
 *   - NetConnection.register()/unregister()
 *   - NetConnection.on('netCapabilitiesChange' | 'netAvailable' | 'netLost')
 *   - connection.getDefaultNet() / getNetCapabilities(netHandle)
 *
 * NetworkType is derived from NetCapabilities.bearerTypes (BEARER_WIFI /
 * BEARER_CELLULAR); validation from the NET_CAPABILITY_VALIDATED bit in
 * NetCapabilities.networkCap.
 */

import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG = 'AmneziaWG/NetworkState';
const DOMAIN: number = 0x0001;

export enum NetworkType {
  NONE,
  WIFI,
  CELLULAR,
  OTHER
}

export type NetworkChangeCallback = (oldType: NetworkType, newType: NetworkType) => void;

export class NetworkState {
  private onNetworkChange: NetworkChangeCallback;
  private currentNetworkId: number = -1;
  private currentNetworkType: NetworkType = NetworkType.NONE;
  private validated: boolean = false;
  private isListenerBound: boolean = false;
  private netConnection: connection.NetConnection | null = null;

  constructor(onNetworkChange: NetworkChangeCallback) {
    this.onNetworkChange = onNetworkChange;
  }

  /**
   * Register the net-capability / available / lost listeners.
   */
  async bindNetworkListener(): Promise<void> {
    if (this.isListenerBound) {
      hilog.debug(DOMAIN, TAG, 'Network listener already bound');
      return;
    }
    hilog.info(DOMAIN, TAG, 'Binding network listener');

    // Request updates for networks that carry the INTERNET capability.
    const specifier: connection.NetSpecifier = {
      netCapabilities: {
        networkCap: [connection.NetCap.NET_CAPABILITY_INTERNET],
        bearerTypes: [connection.NetBearType.BEARER_WIFI, connection.NetBearType.BEARER_CELLULAR]
      }
    };
    this.netConnection = connection.createNetConnection(specifier);

    this.netConnection.on('netCapabilitiesChange', (info: connection.NetCapabilityInfo) => {
      this.handleCapabilities(info.netHandle, info.netCap);
    });

    this.netConnection.on('netAvailable', (netHandle: connection.NetHandle) => {
      hilog.debug(DOMAIN, TAG, 'netAvailable: %{public}d', netHandle.netId);
      this.refreshDefaultNetwork();
    });

    this.netConnection.on('netLost', (netHandle: connection.NetHandle) => {
      hilog.debug(DOMAIN, TAG, 'netLost: %{public}d', netHandle.netId);
      if (this.currentNetworkId === netHandle.netId) {
        const oldType = this.currentNetworkType;
        this.currentNetworkId = -1;
        this.currentNetworkType = NetworkType.NONE;
        this.validated = false;
        hilog.debug(DOMAIN, TAG, 'Network lost: %{public}d -> NONE', oldType);
        this.onNetworkChange(oldType, NetworkType.NONE);
      }
    });

    await new Promise<void>((resolve) => {
      this.netConnection!.register((err: BusinessError, data: void) => {
        if (err !== undefined && err !== null && err.code !== 0) {
          hilog.error(DOMAIN, TAG, 'register failed: %{public}d', err.code);
        } else {
          hilog.info(DOMAIN, TAG, 'Network listener bound successfully');
        }
        this.isListenerBound = true;
        resolve();
      });
    });

    // Prime the initial state from the current default network.
    await this.refreshDefaultNetwork();
  }

  getCurrentNetworkType(): NetworkType {
    return this.currentNetworkType;
  }

  isConnected(): boolean {
    return this.validated && this.currentNetworkType !== NetworkType.NONE;
  }

  /** Query the default network's capabilities and evaluate state. */
  private async refreshDefaultNetwork(): Promise<void> {
    try {
      const netHandle = await connection.getDefaultNet();
      if (netHandle === undefined || netHandle.netId === undefined) {
        return;
      }
      const caps = await connection.getNetCapabilities(netHandle);
      this.handleCapabilities(netHandle, caps);
    } catch {
      // no default network
    }
  }

  private handleCapabilities(net: connection.NetHandle, caps: connection.NetCapabilities): void {
    const newNetworkType = NetworkState.getNetworkType(caps);
    const isValidated = NetworkState.isValidated(caps);
    const netId = net.netId;

    if (this.currentNetworkId === -1) {
      // First network connection.
      this.currentNetworkId = netId;
      this.currentNetworkType = newNetworkType;
      this.validated = isValidated;
      hilog.debug(DOMAIN, TAG, 'Initial network: %{public}d, validated: %{public}s',
        newNetworkType, String(isValidated));
    } else if (this.currentNetworkId !== netId || this.currentNetworkType !== newNetworkType) {
      // Network changed (e.g., WiFi <-> Cellular).
      const oldNetworkType = this.currentNetworkType;
      this.currentNetworkId = netId;
      this.currentNetworkType = newNetworkType;
      this.validated = false;
      hilog.debug(DOMAIN, TAG, 'Network changed: %{public}d -> %{public}d',
        oldNetworkType, newNetworkType);
      if (isValidated) {
        this.validated = true;
        this.onNetworkChange(oldNetworkType, newNetworkType);
      }
    } else if (!this.validated && isValidated) {
      // Same network became validated.
      this.validated = true;
      hilog.debug(DOMAIN, TAG, 'Network validated: %{public}d', newNetworkType);
      this.onNetworkChange(this.currentNetworkType, newNetworkType);
    }
  }

  private static getNetworkType(caps: connection.NetCapabilities): NetworkType {
    const bearers = caps.bearerTypes;
    if (bearers !== undefined) {
      for (const b of bearers) {
        if (b === connection.NetBearType.BEARER_WIFI) {
          return NetworkType.WIFI;
        }
      }
      for (const b of bearers) {
        if (b === connection.NetBearType.BEARER_CELLULAR) {
          return NetworkType.CELLULAR;
        }
      }
    }
    return NetworkType.OTHER;
  }

  private static isValidated(caps: connection.NetCapabilities): boolean {
    const netCap = caps.networkCap;
    if (netCap !== undefined) {
      for (const c of netCap) {
        if (c === connection.NetCap.NET_CAPABILITY_VALIDATED) {
          return true;
        }
      }
    }
    return false;
  }
}
