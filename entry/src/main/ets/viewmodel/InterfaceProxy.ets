/**
 * InterfaceProxy - editable string view of an [Interface] for the tunnel
 * editor form. Ported from ui/src/main/java/org/amnezia/awg/viewmodel/
 * InterfaceProxy.kt (DataBinding/Parcelable stripped; setters notify a
 * change callback and the editor page re-renders).
 */

import { Attribute } from '../config/Attribute';
import { Interface, InterfaceBuilder, BadConfigException } from '../config/Interface';
import { Key } from '../crypto/Key';
import { KeyPair } from '../crypto/KeyPair';

export class InterfaceProxy {
  private addressesValue: string = '';
  private dnsServersValue: string = '';
  private excludedApplicationsValue: string[] = [];
  private includedApplicationsValue: string[] = [];
  private listenPortValue: string = '';
  private mtuValue: string = '';
  private junkPacketCountValue: string = '';
  private junkPacketMinSizeValue: string = '';
  private junkPacketMaxSizeValue: string = '';
  private initPacketJunkSizeValue: string = '';
  private responsePacketJunkSizeValue: string = '';
  private cookieReplyPacketJunkSizeValue: string = '';
  private transportPacketJunkSizeValue: string = '';
  private initPacketMagicHeaderValue: string = '';
  private responsePacketMagicHeaderValue: string = '';
  private underloadPacketMagicHeaderValue: string = '';
  private transportPacketMagicHeaderValue: string = '';
  private specialJunkI1Value: string = '';
  private specialJunkI2Value: string = '';
  private specialJunkI3Value: string = '';
  private specialJunkI4Value: string = '';
  private specialJunkI5Value: string = '';
  private headerProtectionKeyValue: string = '';
  private contentPaddingAdditionValue: string = '';
  private rekeyAfterTimeValue: string = '';
  private rekeyTimeoutValue: string = '';
  private rejectAfterTimeValue: string = '';
  private keepaliveTimeoutValue: string = '';
  private maxHandshakeAttemptsValue: string = '';
  private randomTrailersValue: string = '';
  private disableCookiesValue: string = '';
  private privateKeyValue: string = '';

  private dnsListeners: ((dnsServers: string) => void)[] = [];

  onChange: (property: string) => void = () => {};

  constructor(other?: Interface) {
    if (other !== undefined) {
      this.addressesValue = Attribute.join(other.addresses);
      this.dnsServersValue = Attribute.join(other.dnsServers);
      this.excludedApplicationsValue = [...other.excludedApplications];
      this.includedApplicationsValue = [...other.includedApplications];
      this.listenPortValue = other.listenPort !== null ? String(other.listenPort) : '';
      this.mtuValue = other.mtu !== null ? String(other.mtu) : '';
      this.junkPacketCountValue = other.junkPacketCount !== null ? String(other.junkPacketCount) : '';
      this.junkPacketMinSizeValue = other.junkPacketMinSize !== null ? String(other.junkPacketMinSize) : '';
      this.junkPacketMaxSizeValue = other.junkPacketMaxSize !== null ? String(other.junkPacketMaxSize) : '';
      this.initPacketJunkSizeValue = other.initPacketJunkSize !== null ? String(other.initPacketJunkSize) : '';
      this.responsePacketJunkSizeValue = other.responsePacketJunkSize !== null ? String(other.responsePacketJunkSize) : '';
      this.cookieReplyPacketJunkSizeValue = other.cookieReplyPacketJunkSize !== null ? String(other.cookieReplyPacketJunkSize) : '';
      this.transportPacketJunkSizeValue = other.transportPacketJunkSize !== null ? String(other.transportPacketJunkSize) : '';
      this.initPacketMagicHeaderValue = other.initPacketMagicHeader !== null ? other.initPacketMagicHeader : '';
      this.responsePacketMagicHeaderValue = other.responsePacketMagicHeader !== null ? other.responsePacketMagicHeader : '';
      this.underloadPacketMagicHeaderValue = other.underloadPacketMagicHeader !== null ? other.underloadPacketMagicHeader : '';
      this.transportPacketMagicHeaderValue = other.transportPacketMagicHeader !== null ? other.transportPacketMagicHeader : '';
      this.specialJunkI1Value = other.specialJunkI1 !== null ? other.specialJunkI1 : '';
      this.specialJunkI2Value = other.specialJunkI2 !== null ? other.specialJunkI2 : '';
      this.specialJunkI3Value = other.specialJunkI3 !== null ? other.specialJunkI3 : '';
      this.specialJunkI4Value = other.specialJunkI4 !== null ? other.specialJunkI4 : '';
      this.specialJunkI5Value = other.specialJunkI5 !== null ? other.specialJunkI5 : '';
      this.headerProtectionKeyValue = other.headerProtectionKey !== null ? other.headerProtectionKey.toBase64() : '';
      this.contentPaddingAdditionValue = other.contentPaddingAddition !== null ? other.contentPaddingAddition : '';
      this.rekeyAfterTimeValue = other.rekeyAfterTime !== null ? other.rekeyAfterTime : '';
      this.rekeyTimeoutValue = other.rekeyTimeout !== null ? other.rekeyTimeout : '';
      this.rejectAfterTimeValue = other.rejectAfterTime !== null ? other.rejectAfterTime : '';
      this.keepaliveTimeoutValue = other.keepaliveTimeout !== null ? other.keepaliveTimeout : '';
      this.maxHandshakeAttemptsValue = other.maxHandshakeAttempts !== null ? other.maxHandshakeAttempts : '';
      this.randomTrailersValue = other.randomTrailers !== null ? other.randomTrailers : '';
      this.disableCookiesValue = other.disableCookies !== null ? other.disableCookies : '';
      this.privateKeyValue = other.keyPair.getPrivateKey().toBase64();
    }
  }

  get addresses(): string { return this.addressesValue; }
  set addresses(value: string) { this.addressesValue = value; this.onChange('addresses'); }

  get dnsServers(): string { return this.dnsServersValue; }
  set dnsServers(value: string) {
    this.dnsServersValue = value;
    this.onChange('dnsServers');
    for (const listener of this.dnsListeners) {
      listener(value);
    }
  }

  get excludedApplications(): string[] { return this.excludedApplicationsValue; }
  set excludedApplications(value: string[]) { this.excludedApplicationsValue = value; this.onChange('excludedApplications'); }

  get includedApplications(): string[] { return this.includedApplicationsValue; }
  set includedApplications(value: string[]) { this.includedApplicationsValue = value; this.onChange('includedApplications'); }

  get listenPort(): string { return this.listenPortValue; }
  set listenPort(value: string) { this.listenPortValue = value; this.onChange('listenPort'); }

  get mtu(): string { return this.mtuValue; }
  set mtu(value: string) { this.mtuValue = value; this.onChange('mtu'); }

  get junkPacketCount(): string { return this.junkPacketCountValue; }
  set junkPacketCount(value: string) { this.junkPacketCountValue = value; this.onChange('junkPacketCount'); }

  get junkPacketMinSize(): string { return this.junkPacketMinSizeValue; }
  set junkPacketMinSize(value: string) { this.junkPacketMinSizeValue = value; this.onChange('junkPacketMinSize'); }

  get junkPacketMaxSize(): string { return this.junkPacketMaxSizeValue; }
  set junkPacketMaxSize(value: string) { this.junkPacketMaxSizeValue = value; this.onChange('junkPacketMaxSize'); }

  get initPacketJunkSize(): string { return this.initPacketJunkSizeValue; }
  set initPacketJunkSize(value: string) { this.initPacketJunkSizeValue = value; this.onChange('initPacketJunkSize'); }

  get responsePacketJunkSize(): string { return this.responsePacketJunkSizeValue; }
  set responsePacketJunkSize(value: string) { this.responsePacketJunkSizeValue = value; this.onChange('responsePacketJunkSize'); }

  get cookieReplyPacketJunkSize(): string { return this.cookieReplyPacketJunkSizeValue; }
  set cookieReplyPacketJunkSize(value: string) { this.cookieReplyPacketJunkSizeValue = value; this.onChange('cookieReplyPacketJunkSize'); }

  get transportPacketJunkSize(): string { return this.transportPacketJunkSizeValue; }
  set transportPacketJunkSize(value: string) { this.transportPacketJunkSizeValue = value; this.onChange('transportPacketJunkSize'); }

  get initPacketMagicHeader(): string { return this.initPacketMagicHeaderValue; }
  set initPacketMagicHeader(value: string) { this.initPacketMagicHeaderValue = value; this.onChange('initPacketMagicHeader'); }

  get responsePacketMagicHeader(): string { return this.responsePacketMagicHeaderValue; }
  set responsePacketMagicHeader(value: string) { this.responsePacketMagicHeaderValue = value; this.onChange('responsePacketMagicHeader'); }

  get underloadPacketMagicHeader(): string { return this.underloadPacketMagicHeaderValue; }
  set underloadPacketMagicHeader(value: string) { this.underloadPacketMagicHeaderValue = value; this.onChange('underloadPacketMagicHeader'); }

  get transportPacketMagicHeader(): string { return this.transportPacketMagicHeaderValue; }
  set transportPacketMagicHeader(value: string) { this.transportPacketMagicHeaderValue = value; this.onChange('transportPacketMagicHeader'); }

  get specialJunkI1(): string { return this.specialJunkI1Value; }
  set specialJunkI1(value: string) { this.specialJunkI1Value = value; this.onChange('specialJunkI1'); }

  get specialJunkI2(): string { return this.specialJunkI2Value; }
  set specialJunkI2(value: string) { this.specialJunkI2Value = value; this.onChange('specialJunkI2'); }

  get specialJunkI3(): string { return this.specialJunkI3Value; }
  set specialJunkI3(value: string) { this.specialJunkI3Value = value; this.onChange('specialJunkI3'); }

  get specialJunkI4(): string { return this.specialJunkI4Value; }
  set specialJunkI4(value: string) { this.specialJunkI4Value = value; this.onChange('specialJunkI4'); }

  get specialJunkI5(): string { return this.specialJunkI5Value; }
  set specialJunkI5(value: string) { this.specialJunkI5Value = value; this.onChange('specialJunkI5'); }

  get headerProtectionKey(): string { return this.headerProtectionKeyValue; }
  set headerProtectionKey(value: string) { this.headerProtectionKeyValue = value; this.onChange('headerProtectionKey'); }

  get contentPaddingAddition(): string { return this.contentPaddingAdditionValue; }
  set contentPaddingAddition(value: string) { this.contentPaddingAdditionValue = value; this.onChange('contentPaddingAddition'); }

  get rekeyAfterTime(): string { return this.rekeyAfterTimeValue; }
  set rekeyAfterTime(value: string) { this.rekeyAfterTimeValue = value; this.onChange('rekeyAfterTime'); }

  get rekeyTimeout(): string { return this.rekeyTimeoutValue; }
  set rekeyTimeout(value: string) { this.rekeyTimeoutValue = value; this.onChange('rekeyTimeout'); }

  get rejectAfterTime(): string { return this.rejectAfterTimeValue; }
  set rejectAfterTime(value: string) { this.rejectAfterTimeValue = value; this.onChange('rejectAfterTime'); }

  get keepaliveTimeout(): string { return this.keepaliveTimeoutValue; }
  set keepaliveTimeout(value: string) { this.keepaliveTimeoutValue = value; this.onChange('keepaliveTimeout'); }

  get maxHandshakeAttempts(): string { return this.maxHandshakeAttemptsValue; }
  set maxHandshakeAttempts(value: string) { this.maxHandshakeAttemptsValue = value; this.onChange('maxHandshakeAttempts'); }

  get randomTrailers(): string { return this.randomTrailersValue; }
  set randomTrailers(value: string) { this.randomTrailersValue = value; this.onChange('randomTrailers'); }

  get disableCookies(): string { return this.disableCookiesValue; }
  set disableCookies(value: string) { this.disableCookiesValue = value; this.onChange('disableCookies'); }

  get privateKey(): string { return this.privateKeyValue; }
  set privateKey(value: string) {
    this.privateKeyValue = value;
    this.onChange('privateKey');
    this.onChange('publicKey');
  }

  get publicKey(): string {
    if (this.privateKeyValue.length !== 44) {
      return '';
    }
    try {
      return new KeyPair(Key.fromBase64(this.privateKeyValue)).getPublicKey().toBase64();
    } catch (e) {
      return '';
    }
  }

  addDnsListener(listener: (dnsServers: string) => void): void {
    this.dnsListeners.push(listener);
  }

  removeDnsListener(listener: (dnsServers: string) => void): void {
    const index = this.dnsListeners.indexOf(listener);
    if (index >= 0) this.dnsListeners.splice(index, 1);
  }

  generateKeyPair(): void {
    const keyPair = new KeyPair();
    this.privateKeyValue = keyPair.getPrivateKey().toBase64();
    this.onChange('privateKey');
    this.onChange('publicKey');
  }

  resolve(): Interface {
    const builder = new InterfaceBuilder();
    if (this.addressesValue.length > 0) builder.parseAddresses(this.addressesValue);
    if (this.dnsServersValue.length > 0) builder.parseDnsServers(this.dnsServersValue);
    if (this.excludedApplicationsValue.length > 0) builder.excludedApplications = this.excludedApplicationsValue;
    if (this.includedApplicationsValue.length > 0) builder.includedApplications = this.includedApplicationsValue;
    if (this.listenPortValue.length > 0) builder.setListenPort(parseInt(this.listenPortValue, 10));
    if (this.mtuValue.length > 0) builder.setMtu(parseInt(this.mtuValue, 10));
    if (this.junkPacketCountValue.length > 0) builder.setJunkPacketCount(parseInt(this.junkPacketCountValue, 10));
    if (this.junkPacketMinSizeValue.length > 0) builder.setJunkPacketMinSize(parseInt(this.junkPacketMinSizeValue, 10));
    if (this.junkPacketMaxSizeValue.length > 0) builder.setJunkPacketMaxSize(parseInt(this.junkPacketMaxSizeValue, 10));
    if (this.initPacketJunkSizeValue.length > 0) builder.setInitPacketJunkSize(parseInt(this.initPacketJunkSizeValue, 10));
    if (this.responsePacketJunkSizeValue.length > 0) builder.setResponsePacketJunkSize(parseInt(this.responsePacketJunkSizeValue, 10));
    if (this.cookieReplyPacketJunkSizeValue.length > 0) builder.setCookieReplyPacketJunkSize(parseInt(this.cookieReplyPacketJunkSizeValue, 10));
    if (this.transportPacketJunkSizeValue.length > 0) builder.setTransportPacketJunkSize(parseInt(this.transportPacketJunkSizeValue, 10));
    if (this.initPacketMagicHeaderValue.length > 0) builder.setInitPacketMagicHeader(this.initPacketMagicHeaderValue);
    if (this.responsePacketMagicHeaderValue.length > 0) builder.setResponsePacketMagicHeader(this.responsePacketMagicHeaderValue);
    if (this.underloadPacketMagicHeaderValue.length > 0) builder.setUnderloadPacketMagicHeader(this.underloadPacketMagicHeaderValue);
    if (this.transportPacketMagicHeaderValue.length > 0) builder.setTransportPacketMagicHeader(this.transportPacketMagicHeaderValue);
    if (this.specialJunkI1Value.length > 0) builder.setSpecialJunkI1(this.specialJunkI1Value);
    if (this.specialJunkI2Value.length > 0) builder.setSpecialJunkI2(this.specialJunkI2Value);
    if (this.specialJunkI3Value.length > 0) builder.setSpecialJunkI3(this.specialJunkI3Value);
    if (this.specialJunkI4Value.length > 0) builder.setSpecialJunkI4(this.specialJunkI4Value);
    if (this.specialJunkI5Value.length > 0) builder.setSpecialJunkI5(this.specialJunkI5Value);
    if (this.headerProtectionKeyValue.length > 0) builder.setHeaderProtectionKey(this.headerProtectionKeyValue);
    if (this.contentPaddingAdditionValue.length > 0) builder.setContentPaddingAddition(this.contentPaddingAdditionValue);
    if (this.rekeyAfterTimeValue.length > 0) builder.setRekeyAfterTime(this.rekeyAfterTimeValue);
    if (this.rekeyTimeoutValue.length > 0) builder.setRekeyTimeout(this.rekeyTimeoutValue);
    if (this.rejectAfterTimeValue.length > 0) builder.setRejectAfterTime(this.rejectAfterTimeValue);
    if (this.keepaliveTimeoutValue.length > 0) builder.setKeepaliveTimeout(this.keepaliveTimeoutValue);
    if (this.maxHandshakeAttemptsValue.length > 0) builder.setMaxHandshakeAttempts(this.maxHandshakeAttemptsValue);
    if (this.randomTrailersValue.length > 0) builder.setRandomTrailers(this.randomTrailersValue);
    if (this.disableCookiesValue.length > 0) builder.setDisableCookies(this.disableCookiesValue);
    if (this.privateKeyValue.length > 0) builder.parsePrivateKey(this.privateKeyValue);
    return builder.build();
  }
}