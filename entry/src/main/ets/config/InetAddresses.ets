/**
 * Utility methods for creating instances of IP addresses.
 * Ported from InetAddresses.java.
 */

/**
 * Represents a parsed IP address (IPv4 or IPv6).
 */
export class InetAddr {
  readonly address: string;
  readonly isIPv4: boolean;
  readonly bytes: Uint8Array;

  private constructor(address: string, isIPv4: boolean, bytes: Uint8Array) {
    this.address = address;
    this.isIPv4 = isIPv4;
    this.bytes = bytes;
  }

  static parseIPv4(str: string): InetAddr | null {
    const parts = str.split('.');
    if (parts.length !== 4) return null;
    const bytes = new Uint8Array(4);
    for (let i = 0; i < 4; i++) {
      const n = parseInt(parts[i], 10);
      if (isNaN(n) || n < 0 || n > 255 || parts[i].length > 3 ||
          (parts[i].length > 1 && parts[i][0] === '0')) {
        return null;
      }
      bytes[i] = n;
    }
    return new InetAddr(str, true, bytes);
  }

  static parseIPv6(str: string): InetAddr | null {
    // Simple IPv6 parser
    const parts = str.split('::');
    if (parts.length > 2) return null;
    const groups: number[] = [];
    const left = parts[0].split(':').filter(s => s.length > 0);
    const right = parts.length > 1 ? parts[1].split(':').filter(s => s.length > 0) : [];
    const missing = 8 - left.length - right.length;
    for (const g of left) {
      const v = parseInt(g, 16);
      if (isNaN(v) || v < 0 || v > 0xffff) return null;
      groups.push(v);
    }
    if (parts.length === 2) {
      for (let i = 0; i < missing; i++) groups.push(0);
      for (const g of right) {
        const v = parseInt(g, 16);
        if (isNaN(v) || v < 0 || v > 0xffff) return null;
        groups.push(v);
      }
    } else {
      if (left.length !== 8) return null;
      for (const g of right) {
        const v = parseInt(g, 16);
        if (isNaN(v) || v < 0 || v > 0xffff) return null;
        groups.push(v);
      }
    }
    const bytes = new Uint8Array(16);
    for (let i = 0; i < 8; i++) {
      bytes[i * 2] = (groups[i] >> 8) & 0xff;
      bytes[i * 2 + 1] = groups[i] & 0xff;
    }
    return new InetAddr(str, false, bytes);
  }

  getHostAddress(): string {
    return this.address;
  }

  toString(): string {
    return this.address;
  }

  equals(other: InetAddr): boolean {
    if (this.address === other.address) return true;
    if (this.bytes.length !== other.bytes.length) return false;
    for (let i = 0; i < this.bytes.length; i++) {
      if (this.bytes[i] !== other.bytes[i]) return false;
    }
    return true;
  }
}

/**
 * Simple parse exception.
 */
export class ParseException extends Error {
  readonly parsingClass: string | null;
  readonly parsingValue: string | null;
  readonly extraInfo: string | null;

  constructor(parsingClass: string | null, parsingValue: string, extraInfo?: string) {
    super(extraInfo ? `ParseException: ${parsingValue} - ${extraInfo}` : `ParseException: ${parsingValue}`);
    this.parsingClass = parsingClass;
    this.parsingValue = parsingValue;
    this.extraInfo = extraInfo ?? null;
  }

  getParsingClass(): string | null {
    return this.parsingClass;
  }
}
