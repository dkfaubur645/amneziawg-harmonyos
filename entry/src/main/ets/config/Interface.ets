/**
 * Represents the configuration for an AmneziaWG interface (an [Interface] block).
 * Ported from Interface.java.
 */

import { InetAddr } from './InetAddresses';
import { InetNetwork } from './InetNetwork';
import { Attribute } from './Attribute';
import { Key } from '../crypto/Key';
import { KeyPair } from '../crypto/KeyPair';

const MAX_UDP_PORT = 65535;
const MIN_UDP_PORT = 0;

// ==================== Bad Config Exception Enums ====================
export enum BadConfigSection {
  CONFIG,
  INTERFACE,
  PEER
}

export enum BadConfigLocation {
  TOP_LEVEL,
  PRIVATE_KEY,
  ADDRESS,
  DNS,
  LISTEN_PORT,
  MTU,
  INCLUDED_APPLICATIONS,
  JUNK_PACKET_COUNT,
  JUNK_PACKET_MIN_SIZE,
  JUNK_PACKET_MAX_SIZE,
  INIT_PACKET_JUNK_SIZE,
  RESPONSE_PACKET_JUNK_SIZE,
  COOKIE_REPLY_PACKET_JUNK_SIZE,
  TRANSPORT_PACKET_JUNK_SIZE,
  INIT_PACKET_MAGIC_HEADER,
  RESPONSE_PACKET_MAGIC_HEADER,
  UNDERLOAD_PACKET_MAGIC_HEADER,
  TRANSPORT_PACKET_MAGIC_HEADER,
  SPECIAL_JUNK_I1,
  SPECIAL_JUNK_I2,
  SPECIAL_JUNK_I3,
  SPECIAL_JUNK_I4,
  SPECIAL_JUNK_I5,
  HEADER_PROTECTION_KEY,
  ALLOWED_IPS,
  ENDPOINT,
  PERSISTENT_KEEPALIVE,
  PUBLIC_KEY,
  PRE_SHARED_KEY
}

export enum BadConfigReason {
  UNKNOWN_SECTION,
  MISSING_SECTION,
  SYNTAX_ERROR,
  UNKNOWN_ATTRIBUTE,
  MISSING_ATTRIBUTE,
  INVALID_VALUE,
  INVALID_KEY
}

export class BadConfigException extends Error {
  readonly section: BadConfigSection;
  readonly location: BadConfigLocation;
  readonly reason: BadConfigReason;
  readonly format: string | null;

  constructor(section: BadConfigSection, location: BadConfigLocation, reason: BadConfigReason, format: string | null = null) {
    super(`BadConfigException: section=${section} location=${location} reason=${reason}`);
    this.section = section;
    this.location = location;
    this.reason = reason;
    this.format = format;
  }
}

export class Interface {
  readonly addresses: string[];
  readonly dnsServers: string[];
  readonly excludedApplications: string[];
  readonly includedApplications: string[];
  readonly keyPair: KeyPair;
  readonly listenPort: number | null;
  readonly mtu: number | null;
  readonly junkPacketCount: number | null;
  readonly junkPacketMinSize: number | null;
  readonly junkPacketMaxSize: number | null;
  readonly initPacketJunkSize: number | null;
  readonly responsePacketJunkSize: number | null;
  readonly cookieReplyPacketJunkSize: number | null;
  readonly transportPacketJunkSize: number | null;
  readonly initPacketMagicHeader: string | null;
  readonly responsePacketMagicHeader: string | null;
  readonly underloadPacketMagicHeader: string | null;
  readonly transportPacketMagicHeader: string | null;
  readonly specialJunkI1: string | null;
  readonly specialJunkI2: string | null;
  readonly specialJunkI3: string | null;
  readonly specialJunkI4: string | null;
  readonly specialJunkI5: string | null;
  readonly headerProtectionKey: Key | null;
  readonly contentPaddingAddition: string | null;
  readonly rekeyAfterTime: string | null;
  readonly rekeyTimeout: string | null;
  readonly rejectAfterTime: string | null;
  readonly keepaliveTimeout: string | null;
  readonly maxHandshakeAttempts: string | null;
  readonly randomTrailers: string | null;
  readonly disableCookies: string | null;

  constructor(builder: InterfaceBuilder) {
    this.addresses = builder.addresses;
    this.dnsServers = builder.dnsServers;
    this.excludedApplications = builder.excludedApplications;
    this.includedApplications = builder.includedApplications;
    this.keyPair = builder.keyPair!;
    this.listenPort = builder.listenPort;
    this.mtu = builder.mtu;
    this.junkPacketCount = builder.junkPacketCount;
    this.junkPacketMinSize = builder.junkPacketMinSize;
    this.junkPacketMaxSize = builder.junkPacketMaxSize;
    this.initPacketJunkSize = builder.initPacketJunkSize;
    this.responsePacketJunkSize = builder.responsePacketJunkSize;
    this.cookieReplyPacketJunkSize = builder.cookieReplyPacketJunkSize;
    this.transportPacketJunkSize = builder.transportPacketJunkSize;
    this.initPacketMagicHeader = builder.initPacketMagicHeader;
    this.responsePacketMagicHeader = builder.responsePacketMagicHeader;
    this.underloadPacketMagicHeader = builder.underloadPacketMagicHeader;
    this.transportPacketMagicHeader = builder.transportPacketMagicHeader;
    this.specialJunkI1 = builder.specialJunkI1;
    this.specialJunkI2 = builder.specialJunkI2;
    this.specialJunkI3 = builder.specialJunkI3;
    this.specialJunkI4 = builder.specialJunkI4;
    this.specialJunkI5 = builder.specialJunkI5;
    this.headerProtectionKey = builder.headerProtectionKey;
    this.contentPaddingAddition = builder.contentPaddingAddition;
    this.rekeyAfterTime = builder.rekeyAfterTime;
    this.rekeyTimeout = builder.rekeyTimeout;
    this.rejectAfterTime = builder.rejectAfterTime;
    this.keepaliveTimeout = builder.keepaliveTimeout;
    this.maxHandshakeAttempts = builder.maxHandshakeAttempts;
    this.randomTrailers = builder.randomTrailers;
    this.disableCookies = builder.disableCookies;
  }

  static parse(lines: string[]): Interface {
    const builder = new InterfaceBuilder();
    for (const line of lines) {
      const attribute = Attribute.parse(line);
      if (attribute === null) {
        throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.TOP_LEVEL, BadConfigReason.SYNTAX_ERROR, line);
      }
      const key = attribute.getKey().toLowerCase();
      const value = attribute.getValue();
      switch (key) {
        case 'address': builder.parseAddresses(value); break;
        case 'dns': builder.parseDnsServers(value); break;
        case 'excludedapplications': builder.excludedApplications.push(...Attribute.split(value)); break;
        case 'includedapplications': builder.includedApplications.push(...Attribute.split(value)); break;
        case 'listenport': builder.setListenPort(parseInt(value, 10)); break;
        case 'mtu': builder.setMtu(parseInt(value, 10)); break;
        case 'privatekey': builder.parsePrivateKey(value); break;
        case 'jc': builder.setJunkPacketCount(parseInt(value, 10)); break;
        case 'jmin': builder.setJunkPacketMinSize(parseInt(value, 10)); break;
        case 'jmax': builder.setJunkPacketMaxSize(parseInt(value, 10)); break;
        case 's1': builder.setInitPacketJunkSize(parseInt(value, 10)); break;
        case 's2': builder.setResponsePacketJunkSize(parseInt(value, 10)); break;
        case 's3': builder.setCookieReplyPacketJunkSize(parseInt(value, 10)); break;
        case 's4': builder.setTransportPacketJunkSize(parseInt(value, 10)); break;
        case 'h1': builder.setInitPacketMagicHeader(value); break;
        case 'h2': builder.setResponsePacketMagicHeader(value); break;
        case 'h3': builder.setUnderloadPacketMagicHeader(value); break;
        case 'h4': builder.setTransportPacketMagicHeader(value); break;
        case 'i1': builder.setSpecialJunkI1(value); break;
        case 'i2': builder.setSpecialJunkI2(value); break;
        case 'i3': builder.setSpecialJunkI3(value); break;
        case 'i4': builder.setSpecialJunkI4(value); break;
        case 'i5': builder.setSpecialJunkI5(value); break;
        case 'headerprotectionkey': builder.setHeaderProtectionKey(value); break;
        case 'contentpaddingaddition': builder.setContentPaddingAddition(value); break;
        case 'rekeyaftertime': builder.setRekeyAfterTime(value); break;
        case 'rekeytimeout': builder.setRekeyTimeout(value); break;
        case 'rejectaftertime': builder.setRejectAfterTime(value); break;
        case 'keepalivetimeout': builder.setKeepaliveTimeout(value); break;
        case 'maxhandshakeattempts': builder.setMaxHandshakeAttempts(value); break;
        case 'randomtrailers': builder.setRandomTrailers(value); break;
        case 'disablecookies': builder.setDisableCookies(value); break;
        default:
          throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.TOP_LEVEL, BadConfigReason.UNKNOWN_ATTRIBUTE, key);
      }
    }
    return builder.build();
  }

  /** Parsed [Interface] addresses, in "addr/prefix" form (as in Config.java). */
  getAddresses(): InetNetwork[] {
    return this.addresses.map((a: string) => InetNetwork.parse(a));
  }

  /** Parsed [Interface] DNS server IP addresses (IPv4/IPv6). */
  getDnsServers(): InetAddr[] {
    const result: InetAddr[] = [];
    for (const dns of this.dnsServers) {
      const addr = InetAddr.parseIPv4(dns) ?? InetAddr.parseIPv6(dns);
      if (addr !== null) result.push(addr);
    }
    return result;
  }

  /** Apps excluded from the VPN tunnel (Android: addDisallowedApplication). */
  getExcludedApplications(): string[] {
    return this.excludedApplications;
  }

  /** Apps included in the VPN tunnel (Android: addAllowedApplication). */
  getIncludedApplications(): string[] {
    return this.includedApplications;
  }

  toAwgQuickString(): string {
    let sb = '';
    if (this.addresses.length > 0) sb += 'Address = ' + Attribute.join(this.addresses) + '\n';
    if (this.dnsServers.length > 0) {
      sb += 'DNS = ' + Attribute.join(this.dnsServers) + '\n';
    }
    if (this.excludedApplications.length > 0) sb += 'ExcludedApplications = ' + Attribute.join(this.excludedApplications) + '\n';
    if (this.includedApplications.length > 0) sb += 'IncludedApplications = ' + Attribute.join(this.includedApplications) + '\n';
    if (this.listenPort !== null) sb += 'ListenPort = ' + this.listenPort + '\n';
    if (this.mtu !== null) sb += 'MTU = ' + this.mtu + '\n';
    if (this.junkPacketCount !== null) sb += 'Jc = ' + this.junkPacketCount + '\n';
    if (this.junkPacketMinSize !== null) sb += 'Jmin = ' + this.junkPacketMinSize + '\n';
    if (this.junkPacketMaxSize !== null) sb += 'Jmax = ' + this.junkPacketMaxSize + '\n';
    if (this.initPacketJunkSize !== null) sb += 'S1 = ' + this.initPacketJunkSize + '\n';
    if (this.responsePacketJunkSize !== null) sb += 'S2 = ' + this.responsePacketJunkSize + '\n';
    if (this.cookieReplyPacketJunkSize !== null) sb += 'S3 = ' + this.cookieReplyPacketJunkSize + '\n';
    if (this.transportPacketJunkSize !== null) sb += 'S4 = ' + this.transportPacketJunkSize + '\n';
    if (this.initPacketMagicHeader !== null) sb += 'H1 = ' + this.initPacketMagicHeader + '\n';
    if (this.responsePacketMagicHeader !== null) sb += 'H2 = ' + this.responsePacketMagicHeader + '\n';
    if (this.underloadPacketMagicHeader !== null) sb += 'H3 = ' + this.underloadPacketMagicHeader + '\n';
    if (this.transportPacketMagicHeader !== null) sb += 'H4 = ' + this.transportPacketMagicHeader + '\n';
    if (this.specialJunkI1 !== null) sb += 'I1 = ' + this.specialJunkI1 + '\n';
    if (this.specialJunkI2 !== null) sb += 'I2 = ' + this.specialJunkI2 + '\n';
    if (this.specialJunkI3 !== null) sb += 'I3 = ' + this.specialJunkI3 + '\n';
    if (this.specialJunkI4 !== null) sb += 'I4 = ' + this.specialJunkI4 + '\n';
    if (this.specialJunkI5 !== null) sb += 'I5 = ' + this.specialJunkI5 + '\n';
    if (this.headerProtectionKey !== null) sb += 'HeaderProtectionKey = ' + this.headerProtectionKey.toBase64() + '\n';
    if (this.contentPaddingAddition !== null) sb += 'ContentPaddingAddition = ' + this.contentPaddingAddition + '\n';
    if (this.rekeyAfterTime !== null) sb += 'RekeyAfterTime = ' + this.rekeyAfterTime + '\n';
    if (this.rekeyTimeout !== null) sb += 'RekeyTimeout = ' + this.rekeyTimeout + '\n';
    if (this.rejectAfterTime !== null) sb += 'RejectAfterTime = ' + this.rejectAfterTime + '\n';
    if (this.keepaliveTimeout !== null) sb += 'KeepaliveTimeout = ' + this.keepaliveTimeout + '\n';
    if (this.maxHandshakeAttempts !== null) sb += 'MaxHandshakeAttempts = ' + this.maxHandshakeAttempts + '\n';
    if (this.randomTrailers !== null) sb += 'RandomTrailers = ' + this.randomTrailers + '\n';
    if (this.disableCookies !== null) sb += 'DisableCookies = ' + this.disableCookies + '\n';
    sb += 'PrivateKey = ' + this.keyPair.getPrivateKey().toBase64() + '\n';
    return sb;
  }

  toAwgUserspaceString(): string {
    let sb = '';
    sb += 'private_key=' + this.keyPair.getPrivateKey().toHex() + '\n';
    if (this.listenPort !== null) sb += 'listen_port=' + this.listenPort + '\n';
    if (this.junkPacketCount !== null) sb += 'jc=' + this.junkPacketCount + '\n';
    if (this.junkPacketMinSize !== null) sb += 'jmin=' + this.junkPacketMinSize + '\n';
    if (this.junkPacketMaxSize !== null) sb += 'jmax=' + this.junkPacketMaxSize + '\n';
    if (this.initPacketJunkSize !== null) sb += 's1=' + this.initPacketJunkSize + '\n';
    if (this.responsePacketJunkSize !== null) sb += 's2=' + this.responsePacketJunkSize + '\n';
    if (this.cookieReplyPacketJunkSize !== null) sb += 's3=' + this.cookieReplyPacketJunkSize + '\n';
    if (this.transportPacketJunkSize !== null) sb += 's4=' + this.transportPacketJunkSize + '\n';
    if (this.initPacketMagicHeader !== null) sb += 'h1=' + this.initPacketMagicHeader + '\n';
    if (this.responsePacketMagicHeader !== null) sb += 'h2=' + this.responsePacketMagicHeader + '\n';
    if (this.underloadPacketMagicHeader !== null) sb += 'h3=' + this.underloadPacketMagicHeader + '\n';
    if (this.transportPacketMagicHeader !== null) sb += 'h4=' + this.transportPacketMagicHeader + '\n';
    if (this.specialJunkI1 !== null) sb += 'i1=' + this.specialJunkI1 + '\n';
    if (this.specialJunkI2 !== null) sb += 'i2=' + this.specialJunkI2 + '\n';
    if (this.specialJunkI3 !== null) sb += 'i3=' + this.specialJunkI3 + '\n';
    if (this.specialJunkI4 !== null) sb += 'i4=' + this.specialJunkI4 + '\n';
    if (this.specialJunkI5 !== null) sb += 'i5=' + this.specialJunkI5 + '\n';
    if (this.headerProtectionKey !== null) sb += 'header_protection_key=' + this.headerProtectionKey.toHex() + '\n';
    if (this.contentPaddingAddition !== null) sb += 'content_padding_addition=' + this.contentPaddingAddition + '\n';
    if (this.rekeyAfterTime !== null) sb += 'rekey_after_time=' + this.rekeyAfterTime + '\n';
    if (this.rekeyTimeout !== null) sb += 'rekey_timeout=' + this.rekeyTimeout + '\n';
    if (this.rejectAfterTime !== null) sb += 'reject_after_time=' + this.rejectAfterTime + '\n';
    if (this.keepaliveTimeout !== null) sb += 'keepalive_timeout=' + this.keepaliveTimeout + '\n';
    if (this.maxHandshakeAttempts !== null) sb += 'max_handshake_attempts=' + this.maxHandshakeAttempts + '\n';
    if (this.randomTrailers !== null) sb += 'random_trailers=' + Interface.toUapiBool(this.randomTrailers) + '\n';
    if (this.disableCookies !== null) sb += 'disable_cookies=' + Interface.toUapiBool(this.disableCookies) + '\n';
    return sb;
  }

  private static toUapiBool(value: string | null): string {
    if (value === null) return '0';
    const v = value.trim().toLowerCase();
    if (v === 'on' || v === '1' || v === 'true' || v === 't' || v === 'yes') return '1';
    return '0';
  }

  toString(): string {
    let sb = '(Interface ';
    sb += this.keyPair.getPublicKey().toBase64();
    if (this.listenPort !== null) sb += '@' + this.listenPort;
    sb += ')';
    return sb;
  }
}

export class InterfaceBuilder {
  addresses: string[] = [];
  dnsServers: string[] = [];
  excludedApplications: string[] = [];
  includedApplications: string[] = [];
  keyPair: KeyPair | null = null;
  listenPort: number | null = null;
  mtu: number | null = null;
  junkPacketCount: number | null = null;
  junkPacketMinSize: number | null = null;
  junkPacketMaxSize: number | null = null;
  initPacketJunkSize: number | null = null;
  responsePacketJunkSize: number | null = null;
  cookieReplyPacketJunkSize: number | null = null;
  transportPacketJunkSize: number | null = null;
  initPacketMagicHeader: string | null = null;
  responsePacketMagicHeader: string | null = null;
  underloadPacketMagicHeader: string | null = null;
  transportPacketMagicHeader: string | null = null;
  specialJunkI1: string | null = null;
  specialJunkI2: string | null = null;
  specialJunkI3: string | null = null;
  specialJunkI4: string | null = null;
  specialJunkI5: string | null = null;
  headerProtectionKey: Key | null = null;
  contentPaddingAddition: string | null = null;
  rekeyAfterTime: string | null = null;
  rekeyTimeout: string | null = null;
  rejectAfterTime: string | null = null;
  keepaliveTimeout: string | null = null;
  maxHandshakeAttempts: string | null = null;
  randomTrailers: string | null = null;
  disableCookies: string | null = null;

  addAddress(addr: InetNetwork): InterfaceBuilder {
    this.addresses.push(addr.toString());
    return this;
  }

  parseAddresses(value: string): InterfaceBuilder {
    for (const addr of Attribute.split(value)) {
      const network = InetNetwork.parse(addr);
      this.addresses.push(network.toString());
    }
    return this;
  }

  parseDnsServers(value: string): InterfaceBuilder {
    for (const dns of Attribute.split(value)) {
      const ipv4 = InetAddr.parseIPv4(dns);
      const ipv6 = InetAddr.parseIPv6(dns);
      if (ipv4 !== null || ipv6 !== null) {
        this.dnsServers.push(dns);
      } else {
        throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.DNS, BadConfigReason.SYNTAX_ERROR, dns);
      }
    }
    return this;
  }

  setListenPort(port: number): InterfaceBuilder {
    if (isNaN(port) || port < MIN_UDP_PORT || port > MAX_UDP_PORT) {
      throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.LISTEN_PORT, BadConfigReason.INVALID_VALUE, String(port));
    }
    this.listenPort = port === 0 ? null : port;
    return this;
  }

  setMtu(mtu: number): InterfaceBuilder {
    if (isNaN(mtu) || mtu < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.MTU, BadConfigReason.INVALID_VALUE, String(mtu));
    this.mtu = mtu === 0 ? null : mtu;
    return this;
  }

  setJunkPacketCount(jc: number): InterfaceBuilder {
    if (isNaN(jc) || jc < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.JUNK_PACKET_COUNT, BadConfigReason.INVALID_VALUE, String(jc));
    this.junkPacketCount = jc === 0 ? null : jc;
    return this;
  }

  setJunkPacketMinSize(jmin: number): InterfaceBuilder {
    if (isNaN(jmin) || jmin < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.JUNK_PACKET_MIN_SIZE, BadConfigReason.INVALID_VALUE, String(jmin));
    this.junkPacketMinSize = jmin === 0 ? null : jmin;
    return this;
  }

  setJunkPacketMaxSize(jmax: number): InterfaceBuilder {
    if (isNaN(jmax) || jmax < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.JUNK_PACKET_MAX_SIZE, BadConfigReason.INVALID_VALUE, String(jmax));
    this.junkPacketMaxSize = jmax === 0 ? null : jmax;
    return this;
  }

  setInitPacketJunkSize(s1: number): InterfaceBuilder {
    if (isNaN(s1) || s1 < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.INIT_PACKET_JUNK_SIZE, BadConfigReason.INVALID_VALUE, String(s1));
    this.initPacketJunkSize = s1 === 0 ? null : s1;
    return this;
  }

  setResponsePacketJunkSize(s2: number): InterfaceBuilder {
    if (isNaN(s2) || s2 < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.RESPONSE_PACKET_JUNK_SIZE, BadConfigReason.INVALID_VALUE, String(s2));
    this.responsePacketJunkSize = s2 === 0 ? null : s2;
    return this;
  }

  setCookieReplyPacketJunkSize(s3: number): InterfaceBuilder {
    if (isNaN(s3) || s3 < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.COOKIE_REPLY_PACKET_JUNK_SIZE, BadConfigReason.INVALID_VALUE, String(s3));
    this.cookieReplyPacketJunkSize = s3 === 0 ? null : s3;
    return this;
  }

  setTransportPacketJunkSize(s4: number): InterfaceBuilder {
    if (isNaN(s4) || s4 < 0) throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.TRANSPORT_PACKET_JUNK_SIZE, BadConfigReason.INVALID_VALUE, String(s4));
    this.transportPacketJunkSize = s4 === 0 ? null : s4;
    return this;
  }

  setInitPacketMagicHeader(h1: string | null): InterfaceBuilder {
    this.initPacketMagicHeader = (h1 === null || h1.trim().length === 0) ? null : h1.trim();
    return this;
  }

  setResponsePacketMagicHeader(h2: string | null): InterfaceBuilder {
    this.responsePacketMagicHeader = (h2 === null || h2.trim().length === 0) ? null : h2.trim();
    return this;
  }

  setUnderloadPacketMagicHeader(h3: string | null): InterfaceBuilder {
    this.underloadPacketMagicHeader = (h3 === null || h3.trim().length === 0) ? null : h3.trim();
    return this;
  }

  setTransportPacketMagicHeader(h4: string | null): InterfaceBuilder {
    this.transportPacketMagicHeader = (h4 === null || h4.trim().length === 0) ? null : h4.trim();
    return this;
  }

  setSpecialJunkI1(i1: string | null): InterfaceBuilder {
    this.specialJunkI1 = (i1 === null || i1.trim().length === 0) ? null : i1.trim();
    return this;
  }

  setSpecialJunkI2(i2: string | null): InterfaceBuilder {
    this.specialJunkI2 = (i2 === null || i2.trim().length === 0) ? null : i2.trim();
    return this;
  }

  setSpecialJunkI3(i3: string | null): InterfaceBuilder {
    this.specialJunkI3 = (i3 === null || i3.trim().length === 0) ? null : i3.trim();
    return this;
  }

  setSpecialJunkI4(i4: string | null): InterfaceBuilder {
    this.specialJunkI4 = (i4 === null || i4.trim().length === 0) ? null : i4.trim();
    return this;
  }

  setSpecialJunkI5(i5: string | null): InterfaceBuilder {
    this.specialJunkI5 = (i5 === null || i5.trim().length === 0) ? null : i5.trim();
    return this;
  }

  setHeaderProtectionKey(hpk: string | null): InterfaceBuilder {
    if (hpk === null || hpk.trim().length === 0) {
      this.headerProtectionKey = null;
      return this;
    }
    this.headerProtectionKey = Key.fromBase64(hpk.trim());
    return this;
  }

  setContentPaddingAddition(cpa: string | null): InterfaceBuilder {
    this.contentPaddingAddition = (cpa === null || cpa.trim().length === 0) ? null : cpa.trim();
    return this;
  }

  setRekeyAfterTime(v: string | null): InterfaceBuilder {
    this.rekeyAfterTime = v; return this;
  }
  setRekeyTimeout(v: string | null): InterfaceBuilder {
    this.rekeyTimeout = v; return this;
  }
  setRejectAfterTime(v: string | null): InterfaceBuilder {
    this.rejectAfterTime = v; return this;
  }
  setKeepaliveTimeout(v: string | null): InterfaceBuilder {
    this.keepaliveTimeout = v; return this;
  }
  setMaxHandshakeAttempts(v: string | null): InterfaceBuilder {
    this.maxHandshakeAttempts = v; return this;
  }
  setRandomTrailers(v: string | null): InterfaceBuilder {
    this.randomTrailers = v; return this;
  }
  setDisableCookies(v: string | null): InterfaceBuilder {
    this.disableCookies = v; return this;
  }

  parsePrivateKey(privateKey: string): InterfaceBuilder {
    this.keyPair = new KeyPair(Key.fromBase64(privateKey));
    return this;
  }

  setKeyPair(keyPair: KeyPair): InterfaceBuilder {
    this.keyPair = keyPair;
    return this;
  }

  build(): Interface {
    if (this.keyPair === null) {
      throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.PRIVATE_KEY, BadConfigReason.MISSING_ATTRIBUTE, null);
    }
    if (this.includedApplications.length > 0 && this.excludedApplications.length > 0) {
      throw new BadConfigException(BadConfigSection.INTERFACE, BadConfigLocation.INCLUDED_APPLICATIONS, BadConfigReason.INVALID_KEY, null);
    }
    return new Interface(this);
  }
}
