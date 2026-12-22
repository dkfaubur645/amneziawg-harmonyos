/**
 * An external endpoint (host and port) used to connect to an AmneziaWG Peer.
 * Ported from InetEndpoint.java.
 */

import { InetAddr, ParseException } from './InetAddresses';

const BARE_IPV6_PATTERN: RegExp = /^[^\[\]]*:[^\[\]]*$/;
const FORBIDDEN_CHARACTERS: RegExp = /[\/?#]/;

export class InetEndpoint {
  private host: string;
  private port: number;
  private resolvedFlag: boolean;
  private resolved: InetEndpoint | null;

  private constructor(host: string, isResolved: boolean, port: number) {
    this.host = host;
    this.port = port;
    this.resolvedFlag = isResolved;
    this.resolved = null;
  }

  static parse(endpoint: string): InetEndpoint {
    if (FORBIDDEN_CHARACTERS.test(endpoint)) {
      throw new ParseException('InetEndpoint', endpoint, 'Forbidden characters');
    }
    // Parse host:port
    let host: string;
    let portStr: string;
    // Handle bracketed IPv6
    if (endpoint.startsWith('[')) {
      const closeBracket = endpoint.indexOf(']');
      if (closeBracket < 0) {
        throw new ParseException('InetEndpoint', endpoint, 'Missing closing bracket');
      }
      host = endpoint.substring(1, closeBracket);
      portStr = endpoint.substring(closeBracket + 1);
      if (portStr.startsWith(':')) {
        portStr = portStr.substring(1);
      }
    } else {
      const lastColon = endpoint.lastIndexOf(':');
      if (lastColon < 0) {
        throw new ParseException('InetEndpoint', endpoint, 'Missing port number');
      }
      host = endpoint.substring(0, lastColon);
      portStr = endpoint.substring(lastColon + 1);
    }
    const port = parseInt(portStr, 10);
    if (isNaN(port) || port < 0 || port > 65535) {
      throw new ParseException('InetEndpoint', endpoint, 'Missing/invalid port number');
    }
    // Check if host is a numeric IP
    const isNumeric = (InetAddr.parseIPv4(host) !== null) || (InetAddr.parseIPv6(host) !== null);
    return new InetEndpoint(host, isNumeric, port);
  }

  getHost(): string {
    return this.host;
  }

  getPort(): number {
    return this.port;
  }

  getResolved(): InetEndpoint | null {
    if (this.resolvedFlag) return this;
    return this.resolved;
  }

  setResolved(resolved: InetEndpoint | null): void {
    this.resolved = resolved;
  }

  toString(): string {
    const isBareIpv6 = this.resolvedFlag && BARE_IPV6_PATTERN.test(this.host) &&
      InetAddr.parseIPv6(this.host) !== null;
    return (isBareIpv6 ? '[' + this.host + ']' : this.host) + ':' + this.port;
  }

  equals(other: InetEndpoint): boolean {
    return this.host === other.host && this.port === other.port;
  }
}
