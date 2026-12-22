/**
 * Simple tests for the config parser and the viewmodel proxies.
 */

import { describe, it, expect } from '@ohos/hypium';
import { Config } from '../../../main/ets/config/Config';
import { Key } from '../../../main/ets/crypto/Key';
import { KeyPair } from '../../../main/ets/crypto/KeyPair';
import { Curve25519 } from '../../../main/ets/crypto/Curve25519';
import { ConfigProxy } from '../../../main/ets/viewmodel/ConfigProxy';
import { InterfaceProxy } from '../../../main/ets/viewmodel/InterfaceProxy';
import { PeerProxy } from '../../../main/ets/viewmodel/PeerProxy';

// Real AmneziaWG test keys (44-char base64, ending with '='). From the
// Android tunnel module's test resources (working.conf).
const TEST_PRIVATE_KEY: string = 'TFlmmEUC7V7VtiDYLKsbP5rySTKLIZq1yn8lMqK83wo=';
const TEST_PUBLIC_KEY: string = 'vBN7qyUTb5lJtWYJ8LhbPio1Z4RcyBPGnqFBGn6O6Qg=';

export default function configTest() {
  describe('ConfigParser', () => {
    it('parse_working_config', 0, () => {
      const configText = `[Interface]
Address = 10.0.0.2/24
DNS = 1.1.1.1
PrivateKey = ${TEST_PRIVATE_KEY}
MTU = 1280

[Peer]
PublicKey = ${TEST_PUBLIC_KEY}
Endpoint = 1.2.3.4:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
`;
      const config = Config.parse(configText);
      expect(config.getInterface() !== null).assertTrue();
      expect(config.getPeers().length).assertEqual(1);
    });

    it('parse_awg_quick_string', 0, () => {
      const configText = `[Interface]
PrivateKey = ${TEST_PRIVATE_KEY}
Address = 10.0.0.2/24

[Peer]
PublicKey = ${TEST_PUBLIC_KEY}
AllowedIPs = 0.0.0.0/0
`;
      const config = Config.parse(configText);
      const quickString = config.toAwgQuickString();
      expect(quickString).assertContain('[Interface]');
      expect(quickString).assertContain('[Peer]');
      expect(quickString).assertContain('PrivateKey');
    });

    it('parse_userspace_string', 0, () => {
      const configText = `[Interface]
PrivateKey = ${TEST_PRIVATE_KEY}

[Peer]
PublicKey = ${TEST_PUBLIC_KEY}
AllowedIPs = 0.0.0.0/0
`;
      const config = Config.parse(configText);
      const userString = config.toAwgUserspaceString();
      expect(userString).assertContain('private_key=');
      expect(userString).assertContain('replace_peers=true');
    });
  });

  describe('Proxies', () => {
    it('interface_proxy_roundtrip', 0, () => {
      const configText = `[Interface]
PrivateKey = ${TEST_PRIVATE_KEY}
Address = 10.0.0.2/24
DNS = 1.1.1.1
MTU = 1280
Jc = 4
Jmin = 60
Jmax = 90
S1 = 20
S2 = 30
H1 = 0x11223344
I1 = 0x55667788
HeaderProtectionKey = ${TEST_PUBLIC_KEY}

[Peer]
PublicKey = ${TEST_PUBLIC_KEY}
Endpoint = 1.2.3.4:51820
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
`;
      const config = Config.parse(configText);
      const proxy = new ConfigProxy(config);
      expect(proxy.getInterfaceProxy().privateKey).assertEqual(TEST_PRIVATE_KEY);
      expect(proxy.getInterfaceProxy().addresses).assertEqual('10.0.0.2/24');
      expect(proxy.getInterfaceProxy().junkPacketCount).assertEqual('4');
      expect(proxy.getInterfaceProxy().initPacketMagicHeader).assertEqual('0x11223344');
      expect(proxy.getPeers().length).assertEqual(1);
      expect(proxy.getPeers()[0].endpoint).assertEqual('1.2.3.4:51820');

      const resolved = proxy.resolve();
      expect(resolved.getInterface() !== null).assertTrue();
      expect(resolved.getPeers().length).assertEqual(1);
      expect(resolved.getPeers()[0].allowedIps.length).assertEqual(1);
    });

    it('interface_proxy_generate_keypair', 0, () => {
      const proxy = new InterfaceProxy();
      expect(proxy.publicKey).assertEqual('');
      proxy.generateKeyPair();
      expect(proxy.privateKey.length).assertEqual(44);
      expect(proxy.publicKey.length).assertEqual(44);
      // The generated public key must be derivable from the private key.
      const pair = new KeyPair(Key.fromBase64(proxy.privateKey));
      expect(pair.getPublicKey().toBase64()).assertEqual(proxy.publicKey);
    });

    it('peer_proxy_allowed_ips_state', 0, () => {
      const proxy = new PeerProxy();
      proxy.publicKey = TEST_PUBLIC_KEY;
      // Not yet bound to an owner: state is INVALID.
      expect(proxy.isAbleToExcludePrivateIps).assertFalse();
      proxy.allowedIps = '0.0.0.0/0';
      expect(proxy.isAbleToExcludePrivateIps).assertFalse();
    });

    it('config_proxy_peer_roundtrip', 0, () => {
      // The ConfigProxy.addPeer()/removePeer() methods were removed with the
      // peer add/remove UI; peers enter the proxy through its constructor, so
      // the round-trip is verified through a parsed one-peer config instead.
      const parsed = Config.parse(
        `[Interface]\nPrivateKey = ${TEST_PRIVATE_KEY}\n\n[Peer]\nPublicKey = ${TEST_PUBLIC_KEY}\nAllowedIPs = 0.0.0.0/0\n`);
      const proxy = new ConfigProxy(parsed);
      expect(proxy.getPeers().length).assertEqual(1);
      const resolved = proxy.resolve();
      expect(resolved.getPeers().length).assertEqual(1);
      expect(resolved.getPeers()[0].publicKey.toBase64()).assertEqual(TEST_PUBLIC_KEY);
      expect(resolved.getPeers()[0].allowedIps.length).assertEqual(1);
    });
  });

  describe('Curve25519', () => {
    // RFC 7748 section 6.1, Diffie-Hellman example (alice's side):
    //   scalar  = 77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a
    //   u       = e5210f12786811d3f4b7959d0538ae0c9bac3a516cc494ceea96e765b680a409
    //   output  = 4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742
    it('rfc7748_diffie_hellman_known_answer', 0, () => {
      const scalar = new Uint8Array([
        0x77, 0x07, 0x6d, 0x0a, 0x73, 0x18, 0xa5, 0x7d,
        0x3c, 0x16, 0xc1, 0x72, 0x51, 0xb2, 0x66, 0x45,
        0xdf, 0x4c, 0x2f, 0x87, 0xeb, 0xc0, 0x99, 0x2a,
        0xb1, 0x77, 0xfb, 0xa5, 0x1d, 0xb9, 0x2c, 0x2a
      ]);
      const u = new Uint8Array([
        0xe5, 0x21, 0x0f, 0x12, 0x78, 0x68, 0x11, 0xd3,
        0xf4, 0xb7, 0x95, 0x9d, 0x05, 0x38, 0xae, 0x0c,
        0x9b, 0xac, 0x3a, 0x51, 0x6c, 0xc4, 0x94, 0xce,
        0xea, 0x96, 0xe7, 0x65, 0xb6, 0x80, 0xa4, 0x09
      ]);
      const expected = [
        0x4a, 0x5d, 0x9d, 0x5b, 0xa4, 0xce, 0x2d, 0xe1,
        0x72, 0x8e, 0x3b, 0xf4, 0x80, 0x35, 0x0f, 0x25,
        0xe0, 0x7e, 0x21, 0xc9, 0x47, 0xd1, 0x9e, 0x33,
        0x76, 0xf0, 0x9b, 0x3c, 0x1e, 0x16, 0x17, 0x42
      ];
      const out = new Uint8Array(32);
      const c25519 = new Curve25519();
      c25519.eval(out, 0, scalar, u);
      for (let i = 0; i < 32; i++) {
        expect(out[i]).assertEqual(expected[i]);
      }
    });

    it('rfc7748_basepoint_known_answer', 0, () => {
      // RFC 7748 section 6.1, the basepoint multiplication (bob's side):
      //   scalar  = 77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a
      //   u = 9    ->  8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a
      const scalar = new Uint8Array([
        0x77, 0x07, 0x6d, 0x0a, 0x73, 0x18, 0xa5, 0x7d,
        0x3c, 0x16, 0xc1, 0x72, 0x51, 0xb2, 0x66, 0x45,
        0xdf, 0x4c, 0x2f, 0x87, 0xeb, 0xc0, 0x99, 0x2a,
        0xb1, 0x77, 0xfb, 0xa5, 0x1d, 0xb9, 0x2c, 0x2a
      ]);
      const expected = [
        0x85, 0x20, 0xf0, 0x09, 0x89, 0x30, 0xa7, 0x54,
        0x74, 0x8b, 0x7d, 0xdc, 0xb4, 0x3e, 0xf7, 0x5a,
        0x0d, 0xbf, 0x3a, 0x0d, 0x26, 0x38, 0x1a, 0xf4,
        0xeb, 0xa4, 0xa9, 0x8e, 0xaa, 0x9b, 0x4e, 0x6a
      ];
      const out = new Uint8Array(32);
      const c25519 = new Curve25519();
      c25519.eval(out, 0, scalar, null);
      for (let i = 0; i < 32; i++) {
        expect(out[i]).assertEqual(expected[i]);
      }
    });
  });

  describe('KeyFormats', () => {
    it('key_from_base64_bad_length', 0, () => {
      // 43 chars (not 44) -> KeyFormatException: base64 length
      let threw = false;
      try {
        Key.fromBase64(TEST_PRIVATE_KEY.substring(0, 43));
      } catch (e) {
        threw = (e as Error).message.startsWith('KeyFormatException:');
      }
      expect(threw).assertTrue();
    });

    it('key_from_base64_bad_contents', 0, () => {
      // 44 chars with a '!' in the middle -> KeyFormatException: base64 contents
      let threw = false;
      try {
        Key.fromBase64(TEST_PRIVATE_KEY.substring(0, 20) + '!' + TEST_PRIVATE_KEY.substring(21));
      } catch (e) {
        threw = (e as Error).message.startsWith('KeyFormatException:');
      }
      expect(threw).assertTrue();
    });

    it('key_from_hex_roundtrip', 0, () => {
      const key = Key.fromBase64(TEST_PRIVATE_KEY);
      const hex = key.toHex();
      expect(hex.length).assertEqual(64);
      const back = Key.fromHex(hex);
      expect(back.toBase64()).assertEqual(TEST_PRIVATE_KEY);
    });

    it('key_from_hex_bad_contents', 0, () => {
      // 64 chars with a 'z' -> KeyFormatException: hex contents
      let threw = false;
      try {
        Key.fromHex(Key.fromBase64(TEST_PRIVATE_KEY).toHex().substring(0, 30) + 'z' +
          Key.fromBase64(TEST_PRIVATE_KEY).toHex().substring(31));
      } catch (e) {
        threw = (e as Error).message.startsWith('KeyFormatException:');
      }
      expect(threw).assertTrue();
    });
  });
}
