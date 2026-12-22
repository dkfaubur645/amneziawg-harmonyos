/**
 * Represents the contents of a awg-quick configuration file, made up of one or more
 * [Interface] sections and zero or more [Peer] sections.
 * Ported from Config.java.
 */

import { Interface, BadConfigException, BadConfigSection, BadConfigLocation, BadConfigReason } from './Interface';
import { Peer } from './Peer';

export class Config {
  readonly interfaze: Interface;
  readonly peers: Peer[];

  constructor(interfaze: Interface, peers: Peer[]) {
    this.interfaze = interfaze;
    this.peers = peers;
  }

  static parse(text: string): Config {
    const lines = text.split('\n');
    const builder = new ConfigBuilder();
    const interfaceLines: string[] = [];
    const peerLines: string[] = [];
    let inInterfaceSection = false;
    let inPeerSection = false;
    let seenInterfaceSection = false;

    for (let rawLine of lines) {
      let line = rawLine;
      const commentIndex = line.indexOf('#');
      if (commentIndex !== -1) line = line.substring(0, commentIndex);
      line = line.trim();
      if (line.length === 0) continue;

      if (line.startsWith('[')) {
        if (inPeerSection) {
          builder.parsePeer(peerLines);
          peerLines.length = 0;
        }
        const lowerLine = line.toLowerCase();
        if (lowerLine === '[interface]') {
          inInterfaceSection = true;
          inPeerSection = false;
          seenInterfaceSection = true;
        } else if (lowerLine === '[peer]') {
          inInterfaceSection = false;
          inPeerSection = true;
        } else {
          throw new BadConfigException(BadConfigSection.CONFIG, BadConfigLocation.TOP_LEVEL, BadConfigReason.UNKNOWN_SECTION, line); // CONFIG, TOP_LEVEL, UNKNOWN_SECTION
        }
      } else if (inInterfaceSection) {
        interfaceLines.push(line);
      } else if (inPeerSection) {
        peerLines.push(line);
      } else {
        throw new BadConfigException(BadConfigSection.CONFIG, BadConfigLocation.TOP_LEVEL, BadConfigReason.UNKNOWN_SECTION, line);
      }
    }
    if (inPeerSection) {
      builder.parsePeer(peerLines);
    }
    if (!seenInterfaceSection) {
      throw new BadConfigException(BadConfigSection.CONFIG, BadConfigLocation.TOP_LEVEL, BadConfigReason.MISSING_SECTION, null); // CONFIG, TOP_LEVEL, MISSING_SECTION
    }
    builder.parseInterface(interfaceLines);
    return builder.build();
  }

  getInterface(): Interface {
    return this.interfaze;
  }

  getPeers(): Peer[] {
    return this.peers;
  }

  toAwgQuickString(): string {
    let sb = '[Interface]\n' + this.interfaze.toAwgQuickString();
    for (const peer of this.peers) {
      sb += '\n[Peer]\n' + peer.toAwgQuickString();
    }
    return sb;
  }

  toAwgUserspaceString(): string {
    let sb = this.interfaze.toAwgUserspaceString();
    sb += 'replace_peers=true\n';
    for (const peer of this.peers) {
      sb += peer.toAwgUserspaceString();
    }
    return sb;
  }

  toString(): string {
    return '(Config ' + this.interfaze.toString() + ' (' + this.peers.length + ' peers))';
  }
}

export class ConfigBuilder {
  private peers: Peer[] = [];
  private interfaze: Interface | null = null;

  addPeer(peer: Peer): ConfigBuilder {
    this.peers.push(peer);
    return this;
  }

  parseInterface(lines: string[]): ConfigBuilder {
    this.interfaze = Interface.parse(lines);
    return this;
  }

  parsePeer(lines: string[]): ConfigBuilder {
    this.peers.push(Peer.parse(lines));
    return this;
  }

  setInterface(interfaze: Interface): ConfigBuilder {
    this.interfaze = interfaze;
    return this;
  }

  build(): Config {
    if (this.interfaze === null) {
      throw new Error('An [Interface] section is required');
    }
    return new Config(this.interfaze, [...this.peers]);
  }
}