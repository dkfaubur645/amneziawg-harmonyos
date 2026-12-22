/**
 * Represents the configuration for an AmneziaWG peer (a [Peer] block).
 * Ported from Peer.java.
 */

import { InetNetwork } from './InetNetwork';
import { InetEndpoint } from './InetEndpoint';
import { Attribute } from './Attribute';
import { Key } from '../crypto/Key';
import { BadConfigException, BadConfigSection, BadConfigLocation, BadConfigReason } from './Interface';

export class Peer {
  readonly allowedIps: string[];
  readonly endpoint: InetEndpoint | null;
  readonly persistentKeepalive: string | null;
  readonly preSharedKey: Key | null;
  readonly publicKey: Key;

  constructor(builder: PeerBuilder) {
    this.allowedIps = builder.allowedIps;
    this.endpoint = builder.endpoint;
    this.persistentKeepalive = builder.persistentKeepalive;
    this.preSharedKey = builder.preSharedKey;
    this.publicKey = builder.publicKey!;
  }

  static parse(lines: string[]): Peer {
    const builder = new PeerBuilder();
    for (const line of lines) {
      const attribute = Attribute.parse(line);
      if (attribute === null) {
        throw new BadConfigException(BadConfigSection.PEER, BadConfigLocation.TOP_LEVEL, BadConfigReason.SYNTAX_ERROR, line); // PEER, TOP_LEVEL, SYNTAX_ERROR
      }
      const key = attribute.getKey().toLowerCase();
      const value = attribute.getValue();
      switch (key) {
        case 'allowedips':
          for (const ip of Attribute.split(value)) {
            builder.allowedIps.push(InetNetwork.parse(ip).toString());
          }
          break;
        case 'endpoint':
          builder.endpoint = InetEndpoint.parse(value);
          break;
        case 'persistentkeepalive':
          builder.setPersistentKeepalive(value);
          break;
        case 'presharedkey':
          builder.preSharedKey = Key.fromBase64(value);
          break;
        case 'publickey':
          builder.publicKey = Key.fromBase64(value);
          break;
        default:
          throw new BadConfigException(BadConfigSection.PEER, BadConfigLocation.TOP_LEVEL, BadConfigReason.UNKNOWN_ATTRIBUTE, key); // PEER, TOP_LEVEL, UNKNOWN_ATTRIBUTE
      }
    }
    return builder.build();
  }

  toAwgQuickString(): string {
    let sb = '';
    if (this.allowedIps.length > 0) sb += 'AllowedIPs = ' + Attribute.join(this.allowedIps) + '\n';
    if (this.endpoint !== null) sb += 'Endpoint = ' + this.endpoint.toString() + '\n';
    if (this.persistentKeepalive !== null) sb += 'PersistentKeepalive = ' + this.persistentKeepalive + '\n';
    if (this.preSharedKey !== null) sb += 'PreSharedKey = ' + this.preSharedKey.toBase64() + '\n';
    sb += 'PublicKey = ' + this.publicKey.toBase64() + '\n';
    return sb;
  }

  toAwgUserspaceString(): string {
    let sb = '';
    sb += 'public_key=' + this.publicKey.toHex() + '\n';
    for (const allowedIp of this.allowedIps) {
      sb += 'allowed_ip=' + allowedIp + '\n';
    }
    if (this.endpoint !== null) {
      const resolved = this.endpoint.getResolved();
      if (resolved !== null) {
        sb += 'endpoint=' + resolved.toString() + '\n';
      }
    }
    if (this.persistentKeepalive !== null) sb += 'persistent_keepalive_interval=' + this.persistentKeepalive + '\n';
    if (this.preSharedKey !== null) sb += 'preshared_key=' + this.preSharedKey.toHex() + '\n';
    return sb;
  }

  toString(): string {
    let sb = '(Peer ';
    sb += this.publicKey.toBase64();
    if (this.endpoint !== null) sb += '@' + this.endpoint.toString();
    sb += ')';
    return sb;
  }
}

export class PeerBuilder {
  allowedIps: string[] = [];
  endpoint: InetEndpoint | null = null;
  persistentKeepalive: string | null = null;
  preSharedKey: Key | null = null;
  publicKey: Key | null = null;

  addAllowedIp(ip: InetNetwork): PeerBuilder {
    this.allowedIps.push(ip.toString());
    return this;
  }

  setEndpoint(endpoint: InetEndpoint): PeerBuilder {
    this.endpoint = endpoint;
    return this;
  }

  setPersistentKeepalive(value: string): PeerBuilder {
    const trimmed = value.trim();
    if (trimmed.length === 0 || trimmed.toLowerCase() === 'off') {
      this.persistentKeepalive = null;
    } else {
      this.persistentKeepalive = trimmed;
    }
    return this;
  }

  setPreSharedKey(key: Key): PeerBuilder {
    this.preSharedKey = key;
    return this;
  }

  setPublicKey(key: Key): PeerBuilder {
    this.publicKey = key;
    return this;
  }

  build(): Peer {
    if (this.publicKey === null) {
      throw new BadConfigException(BadConfigSection.PEER, BadConfigLocation.PUBLIC_KEY, BadConfigReason.MISSING_ATTRIBUTE, null); // PEER, PUBLIC_KEY, MISSING_ATTRIBUTE
    }
    return new Peer(this);
  }
}