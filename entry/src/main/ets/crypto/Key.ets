/**
 * Represents an AmneziaWG public or private key.
 * Ported from Key.java.
 */

import { Curve25519 } from './Curve25519';

export enum KeyFormatException {
  BASE64,
  BINARY,
  HEX
}

export enum KeyFormatExceptionType {
  LENGTH,
  CONTENTS
}

export enum KeyFormat {
  BASE64 = 44,
  BINARY = 32,
  HEX = 64
}

const BASE64_TABLE: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const BASE64_PAD: string = '=';
const HEX_CHARS: string = '0123456789abcdef';

export class Key {
  private key: Uint8Array;

  private constructor(key: Uint8Array) {
    this.key = new Uint8Array(key);
  }

  static fromBase64(str: string): Key {
    const input = str.split('');
    if (input.length !== KeyFormat.BASE64 || input[KeyFormat.BASE64 - 1] !== '=') {
      throw new Error(`KeyFormatException: base64 length`);
    }
    // Defensive: every character (except the trailing '=') must be a valid
    // base64 digit. ArkTS arrays do not raise on out-of-range index (they
    // yield undefined), so an unexpected character would otherwise flow into
    // decodeBase64 and crash on charCodeAt. Java's constant-time decoder
    // masks such characters to 0 instead; validating up front keeps both
    // behaviours (KeyFormatException for bad content, no crash for bad input).
    for (let i = 0; i < input.length; i++) {
      const ch = input[i];
      if (i === input.length - 1 && ch === BASE64_PAD) continue;
      if (ch === undefined || BASE64_TABLE.indexOf(ch) < 0) {
        throw new Error(`KeyFormatException: base64 contents`);
      }
    }
    const key = new Uint8Array(KeyFormat.BINARY);
    let ret = 0;
    let i = 0;
    // Java's `key.length / 3` is integer division (32/3 = 10); ArkTS `/` is
    // float division (10.667 -> 11 iterations), which would over-read the
    // base64 input and write past the key. Floor it.
    const chunks = Math.floor(key.length / 3);
    for (i = 0; i < chunks; ++i) {
      const val = Key.decodeBase64(input, i * 4);
      ret |= val >>> 31;
      key[i * 3] = (val >>> 16) & 0xff;
      key[i * 3 + 1] = (val >>> 8) & 0xff;
      key[i * 3 + 2] = val & 0xff;
    }
    const endSegment: string[] = [
      input[i * 4],
      input[i * 4 + 1],
      input[i * 4 + 2],
      'A',
    ];
    const val = Key.decodeBase64(endSegment, 0);
    ret |= (val >>> 31) | (val & 0xff);
    key[i * 3] = (val >>> 16) & 0xff;
    key[i * 3 + 1] = (val >>> 8) & 0xff;
    if (ret !== 0) {
      throw new Error(`KeyFormatException: base64 contents`);
    }
    return new Key(key);
  }

  static fromBytes(bytes: Uint8Array): Key {
    if (bytes.length !== KeyFormat.BINARY) {
      throw new Error(`KeyFormatException: binary length`);
    }
    return new Key(bytes);
  }

  static fromHex(str: string): Key {
    const input = str.split('');
    if (input.length !== KeyFormat.HEX) {
      throw new Error(`KeyFormatException: hex length`);
    }
    const key = new Uint8Array(KeyFormat.BINARY);
    let ret = 0;
    for (let i = 0; i < key.length; ++i) {
      const c0 = input[i * 2];
      const c1 = input[i * 2 + 1];
      const v0 = Key.hexCharToInt(c0);
      const v1 = Key.hexCharToInt(c1);
      if (v0 < 0 || v1 < 0) {
        throw new Error(`KeyFormatException: hex contents`);
      }
      // Constant-time contents check. Java uses `ret |= ((v - 10) >>> 8) & 0xff`
      // (logical shift: v in [0,15] -> 0, v > 15 -> nonzero; negative values
      // cannot occur because the v < 0 throw above already ran). ArkTS numbers
      // are doubles and `>>>`/`>>` coerce to 32-bit SIGNED, so `(v - 10) >>> 8`
      // wraps for digits 0-9 (v - 10 < 0) and every low-bit mask (0xff, 0x7fff,
      // 0xffff) wraps the same way. Instead mask the high bits: a valid digit
      // (0-15) has no bit set above bit 3, any invalid value (v > 15 or v < 0)
      // sets one - `v & 0xfffffff0` is nonzero exactly then. 2026-12-17: the
      // broken check made every key containing a 0-9 digit throw "hex contents",
      // so the stats parse loop dropped every peer and the UI showed 0 B.
      ret |= v0 & 0xfffffff0;
      ret |= v1 & 0xfffffff0;
      key[i] = (v0 << 4) | v1;
    }
    if (ret !== 0) {
      throw new Error(`KeyFormatException: hex contents`);
    }
    return new Key(key);
  }

  static generatePrivateKey(): Key {
    const privateKey = new Uint8Array(KeyFormat.BINARY);
    for (let i = 0; i < KeyFormat.BINARY; i++) {
      privateKey[i] = Math.floor(Math.random() * 256);
    }
    privateKey[0] &= 248;
    privateKey[31] &= 127;
    privateKey[31] |= 64;
    return new Key(privateKey);
  }

  static generatePublicKey(privateKey: Key): Key {
    const publicKey = new Uint8Array(KeyFormat.BINARY);
    const c25519 = new Curve25519();
    c25519.eval(publicKey, 0, privateKey.getBytes(), null);
    return new Key(publicKey);
  }

  getBytes(): Uint8Array {
    return new Uint8Array(this.key);
  }

  toBase64(): string {
    let output = '';
    // Java's `key.length / 3` is integer division (32/3 = 10 -> 40 chars,
    // then the 4-char tail with padding -> 44). ArkTS `/` is float division
    // (10.667 -> 11 iterations -> 48 chars, corrupting every saved key).
    const chunks = Math.floor(this.key.length / 3);
    for (let i = 0; i < chunks; ++i) {
      const b0 = this.key[i * 3];
      const b1 = this.key[i * 3 + 1];
      const b2 = this.key[i * 3 + 2];
      output += BASE64_TABLE[(b0 >> 2) & 63];
      output += BASE64_TABLE[((b0 << 4) | ((b1 >> 4) & 0x0f)) & 63];
      output += BASE64_TABLE[((b1 << 2) | ((b2 >> 6) & 0x03)) & 63];
      output += BASE64_TABLE[b2 & 63];
    }
    // Last 2 bytes -> 3 base64 chars + padding
    const rem = this.key.length % 3;
    if (rem === 2) {
      const b0 = this.key[this.key.length - 2];
      const b1 = this.key[this.key.length - 1];
      output += BASE64_TABLE[(b0 >> 2) & 63];
      output += BASE64_TABLE[((b0 << 4) | ((b1 >> 4) & 0x0f)) & 63];
      output += BASE64_TABLE[(b1 << 2) & 63];
      output += BASE64_PAD;
    } else if (rem === 1) {
      const b0 = this.key[this.key.length - 1];
      output += BASE64_TABLE[(b0 >> 2) & 63];
      output += BASE64_TABLE[(b0 << 4) & 63];
      output += BASE64_PAD;
      output += BASE64_PAD;
    }
    return output;
  }

  toHex(): string {
    let output = '';
    for (let i = 0; i < this.key.length; ++i) {
      output += HEX_CHARS[(this.key[i] >> 4) & 0xf];
      output += HEX_CHARS[this.key[i] & 0xf];
    }
    return output;
  }

  equals(other: Key): boolean {
    if (this === other) return true;
    if (this.key.length !== other.key.length) return false;
    for (let i = 0; i < this.key.length; i++) {
      if (this.key[i] !== other.key[i]) return false;
    }
    return true;
  }

  private static decodeBase64(src: string[], srcOffset: number): number {
    let val = 0;
    for (let i = 0; i < 4; ++i) {
      const c = src[i + srcOffset];
      if (c === undefined) {
        // Defensive: out-of-range index (ArkTS arrays yield undefined instead
        // of raising) — mirrors Java's mask producing 0 for invalid chars.
        continue;
      }
      const code = c.charCodeAt(0);
      let charVal = 0;
      if (code >= 65 && code <= 90) charVal = code - 65; // A-Z
      else if (code >= 97 && code <= 122) charVal = code - 71; // a-z
      else if (code >= 48 && code <= 57) charVal = code + 4; // 0-9
      else if (code === 43) charVal = 62; // +
      else if (code === 47) charVal = 63; // /
      else charVal = 0;
      val |= charVal << (18 - 6 * i);
    }
    return val;
  }

  private static hexCharToInt(c: string): number {
    const code = c.charCodeAt(0);
    if (code >= 48 && code <= 57) return code - 48; // 0-9
    if (code >= 65 && code <= 70) return code - 55; // A-F
    if (code >= 97 && code <= 102) return code - 87; // a-f
    return -1;
  }
}
