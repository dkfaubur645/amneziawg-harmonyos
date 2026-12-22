/**
 * PeerProxy - editable string view of a [Peer] for the tunnel editor form.
 * Ported from ui/src/main/java/org/amnezia/awg/viewmodel/PeerProxy.kt.
 *
 * The Android version used DataBinding + WeakReference listeners and
 * Parcelable; the ArkTS equivalent is a plain class whose setters notify a
 * change callback, plus an explicit bind/unbind driven by the editor page.
 */

import { Attribute } from '../config/Attribute';
import { Peer, PeerBuilder } from '../config/Peer';
import { BadConfigException } from '../config/Interface';
import { Key } from '../crypto/Key';
import { InetEndpoint } from '../config/InetEndpoint';
import { InterfaceProxy } from './InterfaceProxy';

export enum AllowedIpsState {
  CONTAINS_IPV4_PUBLIC_NETWORKS,
  CONTAINS_IPV4_WILDCARD,
  INVALID,
  OTHER
}

const IPV4_PUBLIC_NETWORKS: string[] = [
  '0.0.0.0/5', '8.0.0.0/7', '11.0.0.0/8', '12.0.0.0/6', '16.0.0.0/4', '32.0.0.0/3',
  '64.0.0.0/2', '128.0.0.0/3', '160.0.0.0/5', '168.0.0.0/6', '172.0.0.0/12',
  '172.32.0.0/11', '172.64.0.0/10', '172.128.0.0/9', '173.0.0.0/8', '174.0.0.0/7',
  '176.0.0.0/4', '192.0.0.0/9', '192.128.0.0/11', '192.160.0.0/13', '192.169.0.0/16',
  '192.170.0.0/15', '192.172.0.0/14', '192.176.0.0/12', '192.192.0.0/10',
  '193.0.0.0/8', '194.0.0.0/7', '196.0.0.0/6', '200.0.0.0/5', '208.0.0.0/4'
];

const IPV4_WILDCARD: string[] = ['0.0.0.0/0'];

export class PeerProxy {
  private dnsRoutes: string[] = [];
  private allowedIpsState: AllowedIpsState = AllowedIpsState.INVALID;
  private interfaceDnsListener: ((dnsServers: string) => void) | null = null;
  private owner: PeerProxyOwner | null = null;

  private allowedIpsValue: string = '';
  private endpointValue: string = '';
  private persistentKeepaliveValue: string = '';
  private preSharedKeyValue: string = '';
  private publicKeyValue: string = '';

  onChange: (property: string) => void = () => {};

  constructor(other?: Peer) {
    if (other !== undefined) {
      this.allowedIpsValue = Attribute.join(other.allowedIps);
      this.endpointValue = other.endpoint !== null ? other.endpoint.toString() : '';
      this.persistentKeepaliveValue = other.persistentKeepalive !== null ? other.persistentKeepalive : '';
      this.preSharedKeyValue = other.preSharedKey !== null ? other.preSharedKey.toBase64() : '';
      this.publicKeyValue = other.publicKey.toBase64();
    }
  }

  get allowedIps(): string {
    return this.allowedIpsValue;
  }

  set allowedIps(value: string) {
    this.allowedIpsValue = value;
    this.onChange('allowedIps');
    this.calculateAllowedIpsState();
  }

  get endpoint(): string {
    return this.endpointValue;
  }

  set endpoint(value: string) {
    this.endpointValue = value;
    this.onChange('endpoint');
  }

  get persistentKeepalive(): string {
    return this.persistentKeepaliveValue;
  }

  set persistentKeepalive(value: string) {
    this.persistentKeepaliveValue = value;
    this.onChange('persistentKeepalive');
  }

  get preSharedKey(): string {
    return this.preSharedKeyValue;
  }

  set preSharedKey(value: string) {
    this.preSharedKeyValue = value;
    this.onChange('preSharedKey');
  }

  get publicKey(): string {
    return this.publicKeyValue;
  }

  set publicKey(value: string) {
    this.publicKeyValue = value;
    this.onChange('publicKey');
  }

  get isAbleToExcludePrivateIps(): boolean {
    return this.allowedIpsState === AllowedIpsState.CONTAINS_IPV4_PUBLIC_NETWORKS ||
      this.allowedIpsState === AllowedIpsState.CONTAINS_IPV4_WILDCARD;
  }

  get isExcludingPrivateIps(): boolean {
    return this.allowedIpsState === AllowedIpsState.CONTAINS_IPV4_PUBLIC_NETWORKS;
  }

  get ownerConfigProxy(): PeerProxyOwner | null {
    return this.owner;
  }

  bind(owner: PeerProxyOwner): void {
    this.interfaceDnsListener = (dnsServers: string) => {
      this.setInterfaceDns(dnsServers);
    };
    owner.addInterfaceDnsListener(this.interfaceDnsListener);
    this.setInterfaceDns(owner.getInterfaceProxy().dnsServers);
    this.owner = owner;
  }

  unbind(): void {
    if (this.owner === null) return;
    this.owner.removeInterfaceDnsListener(this.interfaceDnsListener!);
    this.setInterfaceDns('');
    this.owner = null;
  }

  private calculateAllowedIpsState(): void {
    // The exclude-private-IPs capability check (the totalPeers===1 gate) was
    // removed with the peer add/remove UI: without the peer-list listener
    // totalPeers is always 0, so the capability used to stay INVALID anyway.
    // The AllowedIpsState field remains (setExcludingPrivateIps/setInterfaceDns
    // still branch on it) and starts at INVALID, so isAbleToExcludePrivateIps
    // stays false - the same value the live editor computed all along.
    const networkStrings: Set<string> = this.getAllowedIpsSet();
    let newState: AllowedIpsState;
    if (PeerProxy.containsAll(networkStrings, IPV4_WILDCARD)) {
      newState = AllowedIpsState.CONTAINS_IPV4_WILDCARD;
    } else if (PeerProxy.containsAll(networkStrings, IPV4_PUBLIC_NETWORKS)) {
      newState = AllowedIpsState.CONTAINS_IPV4_PUBLIC_NETWORKS;
    } else {
      newState = AllowedIpsState.OTHER;
    }
    if (newState !== this.allowedIpsState) {
      this.allowedIpsState = newState;
      this.onChange('isAbleToExcludePrivateIps');
      this.onChange('isExcludingPrivateIps');
    }
  }

  private getAllowedIpsSet(): Set<string> {
    const set = new Set<string>();
    for (const value of Attribute.split(this.allowedIpsValue)) {
      set.add(value);
    }
    return set;
  }

  private static containsAll(set: Set<string>, networks: string[]): boolean {
    for (const network of networks) {
      if (!set.has(network)) return false;
    }
    return true;
  }

  /**
   * Replace the first instance of the wildcard with the public network list,
   * or vice versa. DNS servers only need to be handled specially when we're
   * excluding private IPs.
   */
  setExcludingPrivateIps(excludingPrivateIps: boolean): void {
    if (!this.isAbleToExcludePrivateIps || this.isExcludingPrivateIps === excludingPrivateIps) return;
    const oldNetworks = excludingPrivateIps ? IPV4_WILDCARD : IPV4_PUBLIC_NETWORKS;
    const newNetworks = excludingPrivateIps ? IPV4_PUBLIC_NETWORKS : IPV4_WILDCARD;
    const input: string[] = Array.from(this.getAllowedIpsSet());
    const output: string[] = [];
    let replaced = false;
    for (const network of input) {
      if (oldNetworks.includes(network)) {
        if (!replaced) {
          for (const replacement of newNetworks) {
            if (!output.includes(replacement)) output.push(replacement);
          }
          replaced = true;
        }
      } else if (!output.includes(network)) {
        output.push(network);
      }
    }
    // DNS servers only need to be handled specially when we're excluding private IPs.
    if (excludingPrivateIps) {
      for (const dns of this.dnsRoutes) {
        if (!output.includes(dns)) output.push(dns);
      }
    } else {
      for (let i = output.length - 1; i >= 0; i--) {
        if (this.dnsRoutes.includes(output[i])) output.splice(i, 1);
      }
    }
    this.allowedIpsValue = Attribute.join(output);
    this.allowedIpsState = excludingPrivateIps
      ? AllowedIpsState.CONTAINS_IPV4_PUBLIC_NETWORKS
      : AllowedIpsState.CONTAINS_IPV4_WILDCARD;
    this.onChange('allowedIps');
    this.onChange('isExcludingPrivateIps');
  }

  private setInterfaceDns(dnsServers: string): void {
    const newDnsRoutes: string[] = [];
    for (const dns of Attribute.split(dnsServers)) {
      if (!dns.includes(':')) newDnsRoutes.push(dns + '/32');
    }
    if (this.allowedIpsState === AllowedIpsState.CONTAINS_IPV4_PUBLIC_NETWORKS) {
      const input = Array.from(this.getAllowedIpsSet());
      const output: string[] = [];
      for (const network of input) {
        if (!this.dnsRoutes.includes(network) || newDnsRoutes.includes(network)) {
          if (!output.includes(network)) output.push(network);
        }
      }
      for (const dns of newDnsRoutes) {
        if (!output.includes(dns)) output.push(dns);
      }
      this.allowedIpsValue = Attribute.join(output);
      this.onChange('allowedIps');
    }
    this.dnsRoutes = newDnsRoutes;
  }

  resolve(): Peer {
    const builder = new PeerBuilder();
    if (this.allowedIpsValue.length > 0) {
      builder.allowedIps = Attribute.split(this.allowedIpsValue);
    }
    if (this.endpointValue.length > 0) {
      builder.setEndpoint(InetEndpoint.parse(this.endpointValue));
    }
    if (this.persistentKeepaliveValue.length > 0) {
      builder.setPersistentKeepalive(this.persistentKeepaliveValue);
    }
    if (this.preSharedKeyValue.length > 0) {
      builder.setPreSharedKey(Key.fromBase64(this.preSharedKeyValue));
    }
    if (this.publicKeyValue.length > 0) {
      builder.setPublicKey(Key.fromBase64(this.publicKeyValue));
    }
    return builder.build();
  }
}

/**
 * The subset of ConfigProxy that a PeerProxy needs (interface DNS changes),
 * mirroring the Android listeners (the peer-list size half was dropped with
 * the peer add/remove UI; totalPeers stays 0 so the exclude-private-IPs
 * toggle stays disabled, matching the pre-UI port).
 */
export interface PeerProxyOwner {
  addInterfaceDnsListener(listener: (dnsServers: string) => void): void;
  removeInterfaceDnsListener(listener: (dnsServers: string) => void): void;
  getInterfaceProxy(): InterfaceProxy;
  getPeers(): PeerProxy[];
}
