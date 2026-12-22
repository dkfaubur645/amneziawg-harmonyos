/**
 * Represents a Curve25519 key pair as used by AmneziaWG.
 */

import { Key } from './Key';

export class KeyPair {
  private privateKey: Key;
  private publicKey: Key;

  constructor(privateKey?: Key) {
    if (privateKey !== undefined) {
      this.privateKey = privateKey;
    } else {
      this.privateKey = Key.generatePrivateKey();
    }
    this.publicKey = Key.generatePublicKey(this.privateKey);
  }

  getPrivateKey(): Key {
    return this.privateKey;
  }

  getPublicKey(): Key {
    return this.publicKey;
  }
}