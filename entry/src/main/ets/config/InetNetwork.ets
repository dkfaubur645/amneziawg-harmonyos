/**
 * An Internet network, denoted by its address and netmask.
 * Ported from InetNetwork.java.
 */

import { InetAddr } from './InetAddresses';
import { ParseException } from './InetAddresses';

export class InetNetwork {
  private addr: InetAddr;
  private mask: number;

  private constructor(address: InetAddr, mask: number) {
    this.addr = address;
    this.mask = mask;
  }

  static parse(network: string): InetNetwork {
    const slash = network.lastIndexOf('/');
    let maskString: string;
    let rawMask: number;
    let rawAddress: string;
    if (slash >= 0) {
      maskString = network.substring(slash + 1);
      rawMask = parseInt(maskString, 10);
      if (isNaN(rawMask)) {
        throw new ParseException('InetNetwork', maskString);
      }
      rawAddress = network.substring(0, slash);
    } else {
      maskString = '';
      rawMask = -1;
      rawAddress = network;
    }
    const address = InetAddr.parseIPv4(rawAddress) ?? InetAddr.parseIPv6(rawAddress);
    if (address === null) {
      throw new ParseException('InetNetwork', rawAddress, 'Invalid address');
    }
    const maxMask = address.isIPv4 ? 32 : 128;
    if (rawMask > maxMask) {
      throw new ParseException('InetNetwork', maskString, 'Invalid network mask');
    }
    const mask = rawMask >= 0 ? rawMask : maxMask;
    return new InetNetwork(address, mask);
  }

  getAddress(): InetAddr {
    return this.addr;
  }

  getMask(): number {
    return this.mask;
  }

  toString(): string {
    return this.addr.getHostAddress() + '/' + this.mask;
  }

  equals(other: InetNetwork): boolean {
    return this.addr.equals(other.addr) && this.mask === other.mask;
  }
}
