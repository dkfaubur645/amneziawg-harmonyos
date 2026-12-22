/**
 * ConfigProxy - editable string view of a [Config] for the tunnel editor.
 * Ported from ui/src/main/java/org/amnezia/awg/viewmodel/ConfigProxy.kt
 * (Parcelable/Parcelable.Creator stripped; the editor page binds proxies to
 * its form and re-renders on change notifications).
 *
 * Implements [PeerProxyOwner] so peer proxies can listen for interface DNS
 * changes (the peer-list size half was dropped with the peer add/remove UI -
 * totalPeers stays 0, which keeps the exclude-private-IPs toggle disabled,
 * matching the pre-UI port).
 */

import { Config, ConfigBuilder } from '../config/Config';
import { InterfaceProxy } from './InterfaceProxy';
import { PeerProxy, PeerProxyOwner } from './PeerProxy';

export class ConfigProxy implements PeerProxyOwner {
  interfaze: InterfaceProxy;
  peers: PeerProxy[] = [];

  private dnsListeners: ((dnsServers: string) => void)[] = [];

  onChange: (property: string) => void = () => {};

  constructor(other?: Config) {
    this.interfaze = new InterfaceProxy(other !== undefined ? other.getInterface() : undefined);
    this.interfaze.onChange = (property: string) => {
      this.onChange('interface.' + property);
    };
    if (other !== undefined) {
      for (const peer of other.getPeers()) {
        const proxy = new PeerProxy(peer);
        proxy.onChange = () => {
          this.onChange('peer');
        };
        this.peers.push(proxy);
        proxy.bind(this);
      }
    }
  }

  resolve(): Config {
    const builder = new ConfigBuilder();
    builder.setInterface(this.interfaze.resolve());
    for (const proxy of this.peers) {
      builder.addPeer(proxy.resolve());
    }
    return builder.build();
  }

  // ==================== PeerProxyOwner ====================

  addInterfaceDnsListener(listener: (dnsServers: string) => void): void {
    this.dnsListeners.push(listener);
    this.interfaze.addDnsListener(listener);
  }

  removeInterfaceDnsListener(listener: (dnsServers: string) => void): void {
    const index = this.dnsListeners.indexOf(listener);
    if (index >= 0) this.dnsListeners.splice(index, 1);
    this.interfaze.removeDnsListener(listener);
  }

  getInterfaceProxy(): InterfaceProxy {
    return this.interfaze;
  }

  getPeers(): PeerProxy[] {
    return this.peers;
  }
}
