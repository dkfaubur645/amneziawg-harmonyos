/**
 * Tunnel Editor page - edit an existing tunnel's configuration.
 * Ported from TunnelEditorFragment.kt + tunnel_editor_fragment.xml.
 *
 * The editor binds a ConfigProxy (viewmodel) to a form of text fields.
 * Fields are declared once in a FIELD_SPECS table and rendered through the
 * reusable [EditorField] child component; the page bumps a `revision`
 * counter on every change so the ForEach item builders re-run with fresh
 * proxy values.
 */

import { AmneziaApp } from '../AmneziaApp';
import { ConfigProxy } from '../viewmodel/ConfigProxy';
import { PeerProxy } from '../viewmodel/PeerProxy';
import { TunnelManager } from '../model/TunnelManager';
import { ErrorMessages } from '../util/ErrorMessages';
import { AppLog } from '../util/AppLog';
import { PageHeader, CARD_RADIUS } from '../components/ThemeChrome';

/**
 * Card surface colors for the section headers and peer cards. Resolved as
 * $r() resources (they follow the base/dark qualifier automatically - the
 * previous hardcoded hex strings stayed white-on-black in dark mode).
 */
export class CardStyle {
  static bg(): Resource { return $r('app.color.surface'); }
  static title(): Resource { return $r('app.color.text_primary'); }
  static divider(): Resource { return $r('app.color.divider'); }
}

const TAG = 'AmneziaWG/TunnelEditor';

// ==================== Field specification table ====================

/** One form field: proxy property name, label, input type. */
export class FieldSpec {
  readonly prop: string;
  readonly label: ResourceStr;
  readonly numeric: boolean;
  readonly placeholder: ResourceStr;

  constructor(prop: string, label: ResourceStr, numeric: boolean = false, placeholder: ResourceStr = '') {
    this.prop = prop;
    this.label = label;
    this.numeric = numeric;
    this.placeholder = placeholder;
  }
}

/**
 * Field order mirrors tunnel_editor_fragment.xml (address/listenPort and
 * dns/mtu share a row, matching the Android 0.7/0.3 weight split).
 */
const INTERFACE_FIELD_SPECS: FieldSpec[] = [
  new FieldSpec('addresses', $r('app.string.address')),
  new FieldSpec('listenPort', $r('app.string.listen_port'), true, $r('app.string.placeholder_random')),
  new FieldSpec('dnsServers', $r('app.string.dns')),
  new FieldSpec('mtu', $r('app.string.mtu'), true, $r('app.string.placeholder_automatic')),
  new FieldSpec('junkPacketCount', $r('app.string.jc'), true),
  new FieldSpec('junkPacketMinSize', $r('app.string.jmin'), true),
  new FieldSpec('junkPacketMaxSize', $r('app.string.jmax'), true),
  new FieldSpec('initPacketJunkSize', $r('app.string.s1'), true),
  new FieldSpec('responsePacketJunkSize', $r('app.string.s2'), true),
  new FieldSpec('cookieReplyPacketJunkSize', $r('app.string.s3'), true),
  new FieldSpec('transportPacketJunkSize', $r('app.string.s4'), true),
  new FieldSpec('initPacketMagicHeader', $r('app.string.h1')),
  new FieldSpec('responsePacketMagicHeader', $r('app.string.h2')),
  new FieldSpec('underloadPacketMagicHeader', $r('app.string.h3')),
  new FieldSpec('transportPacketMagicHeader', $r('app.string.h4')),
  new FieldSpec('specialJunkI1', $r('app.string.i1')),
  new FieldSpec('specialJunkI2', $r('app.string.i2')),
  new FieldSpec('specialJunkI3', $r('app.string.i3')),
  new FieldSpec('specialJunkI4', $r('app.string.i4')),
  new FieldSpec('specialJunkI5', $r('app.string.i5')),
  new FieldSpec('headerProtectionKey', $r('app.string.header_protection_key')),
  new FieldSpec('contentPaddingAddition', $r('app.string.content_padding_addition')),
  new FieldSpec('rekeyAfterTime', $r('app.string.rekey_after_time')),
  new FieldSpec('rekeyTimeout', $r('app.string.rekey_timeout')),
  new FieldSpec('rejectAfterTime', $r('app.string.reject_after_time')),
  new FieldSpec('keepaliveTimeout', $r('app.string.keepalive_timeout')),
  new FieldSpec('maxHandshakeAttempts', $r('app.string.max_handshake_attempts')),
  new FieldSpec('randomTrailers', $r('app.string.random_trailers')),
  new FieldSpec('disableCookies', $r('app.string.disable_cookies'))
];

const PEER_FIELD_SPECS: FieldSpec[] = [
  new FieldSpec('allowedIps', $r('app.string.allowed_ips')),
  new FieldSpec('endpoint', $r('app.string.endpoint')),
  new FieldSpec('persistentKeepalive', $r('app.string.persistent_keepalive')),
  new FieldSpec('preSharedKey', $r('app.string.pre_shared_key')),
  new FieldSpec('publicKey', $r('app.string.public_key'))
];

// ==================== Tunnel Editor page ====================

@Entry
@Component
struct TunnelEditor {
  @State tunnelName: string = '';
  @State configProxy: ConfigProxy = new ConfigProxy();
  @State revision: number = 0;
  @State isLoading: boolean = true;
  @State errorMessage: string = '';
  @State privateKeyText: string = '';
  @State publicKeyText: string = '';
  private isNewTunnel: boolean = false;
  /** The peer card label resource ("Peer"). Passed as a plain param to the
   *  cards so neither the page nor a card ever concatenates the Resource
   *  object into a string (that stringified it to "[object Object]"). */
  private peerLabelResource: Resource = $r('app.string.peer');
  /** Stable ForEach identity for the peer list (see [peerKey]): each proxy
   *  gets a private id so the keys survive add/remove (the previous
   *  index-length key changed on every list mutation, which made the ForEach
   *  discard and re-create every card). */
  private peerIds: WeakMap<PeerProxy, string> = new WeakMap<PeerProxy, string>();
  private peerIdSeq: number = 0;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as Record<string, string> | undefined;
    const tunnelName = params !== undefined ? params['tunnelName'] : undefined;
    if (tunnelName !== undefined) {
      this.tunnelName = tunnelName;
      this.isNewTunnel = false;
      this.loadTunnel(tunnelName);
    } else {
      this.isNewTunnel = true;
      this.configProxy = new ConfigProxy();
      this.wireChangeNotification();
      this.isLoading = false;
    }
  }

  private wireChangeNotification(): void {
    this.configProxy.onChange = () => {
      this.revision++;
    };
    this.configProxy.interfaze.onChange = () => {
      this.syncKeyFields();
      this.revision++;
    };
    this.syncKeyFields();
  }

  private syncKeyFields(): void {
    this.privateKeyText = this.configProxy.interfaze.privateKey;
    this.publicKeyText = this.configProxy.interfaze.publicKey;
  }

  private peerKey(proxy: PeerProxy): string {
    let id: string | undefined = this.peerIds.get(proxy);
    if (id === undefined) {
      id = 'p' + this.peerIdSeq;
      this.peerIdSeq++;
      this.peerIds.set(proxy, id);
    }
    return id;
  }

  /**
   * 1-based "Peer N" number for a proxy. Resolved from the current list
   * position instead of the ForEach item index, which the reused children
   * keep stale after a delete (the item builder only re-runs for new/removed
   * keys, not for survivors).
   */
  private peerNumber(peer: PeerProxy): number {
    const index = this.configProxy.peers.indexOf(peer);
    return (index >= 0 ? index : 0) + 1;
  }

  private async loadTunnel(tunnelName: string): Promise<void> {
    const app = AmneziaApp.getInstance();
    const manager = app.getTunnelManager();
    if (manager !== null) {
      const tunnel = manager.getTunnel(tunnelName);
      if (tunnel !== undefined) {
        const config = await manager.getTunnelConfig(tunnel);
        this.configProxy = new ConfigProxy(config);
        this.wireChangeNotification();
      } else {
        this.errorMessage = this.str('invalid_tunnel_name', 'Invalid tunnel name');
      }
    }
    this.isLoading = false;
  }

  /** Read a proxy field by spec prop name (no Record casts). */
  private ifaceFieldText(spec: FieldSpec): string {
    const p = this.configProxy.interfaze;
    switch (spec.prop) {
      case 'addresses': return p.addresses;
      case 'dnsServers': return p.dnsServers;
      case 'listenPort': return p.listenPort;
      case 'mtu': return p.mtu;
      case 'junkPacketCount': return p.junkPacketCount;
      case 'junkPacketMinSize': return p.junkPacketMinSize;
      case 'junkPacketMaxSize': return p.junkPacketMaxSize;
      case 'initPacketJunkSize': return p.initPacketJunkSize;
      case 'responsePacketJunkSize': return p.responsePacketJunkSize;
      case 'cookieReplyPacketJunkSize': return p.cookieReplyPacketJunkSize;
      case 'transportPacketJunkSize': return p.transportPacketJunkSize;
      case 'initPacketMagicHeader': return p.initPacketMagicHeader;
      case 'responsePacketMagicHeader': return p.responsePacketMagicHeader;
      case 'underloadPacketMagicHeader': return p.underloadPacketMagicHeader;
      case 'transportPacketMagicHeader': return p.transportPacketMagicHeader;
      case 'specialJunkI1': return p.specialJunkI1;
      case 'specialJunkI2': return p.specialJunkI2;
      case 'specialJunkI3': return p.specialJunkI3;
      case 'specialJunkI4': return p.specialJunkI4;
      case 'specialJunkI5': return p.specialJunkI5;
      case 'headerProtectionKey': return p.headerProtectionKey;
      case 'contentPaddingAddition': return p.contentPaddingAddition;
      case 'rekeyAfterTime': return p.rekeyAfterTime;
      case 'rekeyTimeout': return p.rekeyTimeout;
      case 'rejectAfterTime': return p.rejectAfterTime;
      case 'keepaliveTimeout': return p.keepaliveTimeout;
      case 'maxHandshakeAttempts': return p.maxHandshakeAttempts;
      case 'randomTrailers': return p.randomTrailers;
      case 'disableCookies': return p.disableCookies;
      default: return '';
    }
  }

  private setIfaceFieldText(spec: FieldSpec, value: string): void {
    const p = this.configProxy.interfaze;
    switch (spec.prop) {
      case 'addresses': p.addresses = value; break;
      case 'dnsServers': p.dnsServers = value; break;
      case 'listenPort': p.listenPort = value; break;
      case 'mtu': p.mtu = value; break;
      case 'junkPacketCount': p.junkPacketCount = value; break;
      case 'junkPacketMinSize': p.junkPacketMinSize = value; break;
      case 'junkPacketMaxSize': p.junkPacketMaxSize = value; break;
      case 'initPacketJunkSize': p.initPacketJunkSize = value; break;
      case 'responsePacketJunkSize': p.responsePacketJunkSize = value; break;
      case 'cookieReplyPacketJunkSize': p.cookieReplyPacketJunkSize = value; break;
      case 'transportPacketJunkSize': p.transportPacketJunkSize = value; break;
      case 'initPacketMagicHeader': p.initPacketMagicHeader = value; break;
      case 'responsePacketMagicHeader': p.responsePacketMagicHeader = value; break;
      case 'underloadPacketMagicHeader': p.underloadPacketMagicHeader = value; break;
      case 'transportPacketMagicHeader': p.transportPacketMagicHeader = value; break;
      case 'specialJunkI1': p.specialJunkI1 = value; break;
      case 'specialJunkI2': p.specialJunkI2 = value; break;
      case 'specialJunkI3': p.specialJunkI3 = value; break;
      case 'specialJunkI4': p.specialJunkI4 = value; break;
      case 'specialJunkI5': p.specialJunkI5 = value; break;
      case 'headerProtectionKey': p.headerProtectionKey = value; break;
      case 'contentPaddingAddition': p.contentPaddingAddition = value; break;
      case 'rekeyAfterTime': p.rekeyAfterTime = value; break;
      case 'rekeyTimeout': p.rekeyTimeout = value; break;
      case 'rejectAfterTime': p.rejectAfterTime = value; break;
      case 'keepaliveTimeout': p.keepaliveTimeout = value; break;
      case 'maxHandshakeAttempts': p.maxHandshakeAttempts = value; break;
      case 'randomTrailers': p.randomTrailers = value; break;
      case 'disableCookies': p.disableCookies = value; break;
    }
    this.revision++;
  }

  private generateKeyPair(): void {
    AppLog.info(TAG, 'Generate Key clicked');
    try {
      this.configProxy.interfaze.generateKeyPair();
      this.syncKeyFields();
      this.revision++;
      AppLog.info(TAG, 'Key generated, pk=' + this.privateKeyText.substring(0, 8) + '...');
    } catch (e) {
      AppLog.error(TAG, 'generateKeyPair failed: ' + (e as Error).message);
      this.errorMessage = this.str('generate_key_failed', 'Key generation failed: ') + (e as Error).message;
    }
  }

  private async save(): Promise<void> {
    if (this.tunnelName.length === 0) {
      this.errorMessage = this.str('invalid_tunnel_name', 'Invalid tunnel name');
      return;
    }
    try {
      const config = this.configProxy.resolve();
      const app = AmneziaApp.getInstance();
      const manager: TunnelManager | null = app.getTunnelManager();
      if (manager !== null) {
        if (this.isNewTunnel) {
          await manager.create(this.tunnelName, config);
        } else {
          const tunnel = manager.getTunnel(this.tunnelName);
          if (tunnel !== undefined) {
            await manager.setTunnelConfig(tunnel, config);
          } else {
            this.errorMessage = this.str('invalid_tunnel_name', 'Invalid tunnel name');
            return;
          }
        }
        AppLog.info(TAG, 'Saved tunnel "' + this.tunnelName + '"');
        this.getUIContext().getRouter().back();
      }
    } catch (e) {
      // Map the manager's plain-Error messages (duplicate name / invalid name)
      // onto localized resources; anything else goes through ErrorMessages.
      this.errorMessage = this.localizedNameError(e as Error) ?? ErrorMessages.get(e as Error);
    }
  }

  /**
   * Localizes the TunnelManager name errors (duplicate / invalid name) thrown
   * by create()/setTunnelConfig() when the editor's own pre-checks did not
   * catch them (e.g. a rename collision detected only at save time).
   */
  private localizedNameError(e: Error): string | null {
    if (e.message.startsWith('Tunnel "') && e.message.endsWith('" already exists')) {
      return this.str('tunnel_already_exists', 'Tunnel "%s" already exists')
        .replace('%s', e.message.substring('Tunnel "'.length, e.message.length - '" already exists'.length));
    }
    if (e.message === 'Invalid tunnel name') {
      return this.str('invalid_tunnel_name', 'Invalid tunnel name');
    }
    return null;
  }

  /**
   * Resolves a string resource by name (the error texts are plain strings);
   * falls back to `fallback` when the resource bundle is not ready yet.
   */
  private str(name: string, fallback: string): string {
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        return ctx.resourceManager.getStringByNameSync(name);
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return fallback;
  }

  build() {
    Column() {
      // Title bar
      PageHeader({
        title: this.isNewTunnel ? $r('app.string.create_activity_title') : $r('app.string.edit_tunnel'),
        subtitle: this.tunnelName.length > 0 ? this.tunnelName : '',
        onBack: () => {
          this.getUIContext().getRouter().back();
        }
      }) {
        Text($r('app.string.save'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_primary'))
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .borderRadius(20)
          .backgroundColor($r('app.color.primary'))
          .onClick(() => {
            this.save();
          })
      }

      Stack() {
        Column() {
          LoadingProgress()
            .width(48)
            .height(48)
            .color($r('app.color.primary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .visibility(this.isLoading ? Visibility.Visible : Visibility.None)

        Scroll() {
          Column({ space: 14 }) {
            // Interface card
            Column() {
              Row() {
                Text($r('app.string.interface_section'))
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CardStyle.title())
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ bottom: 8 })

              Divider()
                .color(CardStyle.divider())
                .margin({ bottom: 8 })

              // Name
              EditorField({
                label: $r('app.string.tunnel_name'),
                value: this.tunnelName,
                placeholder: $r('app.string.placeholder_name_tunnel'),
                onValueChange: (value: string) => {
                  this.tunnelName = value;
                }
              })

              // Private key (with generate button)
              EditorField({
                label: $r('app.string.private_key'),
                value: this.privateKeyText,
                placeholder: '',
                mono: true,
                onValueChange: (value: string) => {
                  this.privateKeyText = value;
                  this.configProxy.interfaze.privateKey = value;
                }
              })

              // Generate private key button
              Row() {
                Blank()
                Text($r('app.string.generate_key'))
                  .fontSize(14)
                  .fontColor($r('app.color.primary'))
                  .padding(8)
                  .onClick(() => {
                    this.generateKeyPair();
                  })
              }
              .width('100%')

              // Public key (read-only, derived)
              EditorField({
                label: $r('app.string.public_key'),
                value: this.publicKeyText,
                placeholder: $r('app.string.placeholder_generated'),
                mono: true,
                onValueChange: () => {}
              })

              // Other interface fields
              ForEach(INTERFACE_FIELD_SPECS, (spec: FieldSpec) => {
                EditorField({
                  label: spec.label,
                  value: this.ifaceFieldText(spec),
                  placeholder: spec.placeholder,
                  inputType: spec.numeric ? InputType.Number : InputType.Normal,
                  onValueChange: (value: string) => {
                    this.setIfaceFieldText(spec, value);
                  }
                })
              }, (spec: FieldSpec) => spec.prop)
            }
            .width('100%')
            .padding(16)
            .borderRadius(CARD_RADIUS)
            .backgroundColor(CardStyle.bg())

            // Peer cards
            ForEach(this.configProxy.peers, (peer: PeerProxy, index: number) => {
              PeerEditorCard({
                peer: peer,
                label: this.peerLabelResource,
                labelIndex: this.peerNumber(peer) - 1,
                onFieldChange: () => {
                  this.revision++;
                }
              })
            }, (peer: PeerProxy) => this.peerKey(peer))

            // Error message
            if (this.errorMessage.length > 0) {
              Row() {
                Text(this.errorMessage)
                  .fontSize(13)
                  .fontColor($r('app.color.danger'))
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .borderRadius(CARD_RADIUS)
              .backgroundColor($r('app.color.surface'))
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 24 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .visibility(this.isLoading ? Visibility.None : Visibility.Visible)
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }
}

// ==================== Peer card component ====================

@Component
struct PeerEditorCard {
  /** @Prop so a reused child syncs the new proxy when the list changes
   *  (a plain member would keep the stale peer and its field values). */
  @Prop peer: PeerProxy | null = null;
  /** Card title resource ("Peer"); a plain param so the item builder never
   *  concatenates it into the title. */
  label: Resource = $r('app.string.peer');
  /** Suffix number of the card title ("Peer N"), 0-based. */
  @Prop labelIndex: number = 0;
  onFieldChange: () => void = () => {};

  /** Card title rendered as two Text nodes instead of
   *  `Text(label + ' ' + n)`: the + form stringifies the Resource object
   *  and shows "[object Object] 1" (the object's toString() result) instead
   *  of "Peer 1". */
  build() {
    Column() {
      Row() {
      Row({ space: 4 }) {
          Text(this.label)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(CardStyle.title())

          Text(String(this.labelIndex + 1))
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(CardStyle.title())
        }
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ bottom: 8 })

      Divider()
        .color(CardStyle.divider())
        .margin({ bottom: 8 })

      ForEach(PEER_FIELD_SPECS, (spec: FieldSpec) => {
        EditorField({
          label: spec.label,
          value: this.peerFieldText(spec.prop),
          placeholder: '',
          inputType: InputType.Normal,
          onValueChange: (value: string) => {
            this.peerSetFieldText(spec.prop, value);
          }
        })
      }, (spec: FieldSpec) => spec.prop)

      // Exclude private IPs option (single peer only, mirrors Android)
      if (this.peer !== null &&
        this.peer.ownerConfigProxy !== null &&
        this.peer.ownerConfigProxy !== undefined &&
        this.peer.ownerConfigProxy!.getPeers().length === 1 &&
        this.peer.isAbleToExcludePrivateIps) {
        Row() {
          Text(this.peer.isExcludingPrivateIps
            ? $r('app.string.exclude_from_tunnel')
            : $r('app.string.include_in_tunnel'))
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.peer.isExcludingPrivateIps })
            .selectedColor($r('app.color.primary'))
            .onChange((isOn: boolean) => {
              this.peer?.setExcludingPrivateIps(isOn);
              this.onFieldChange();
            })
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(CARD_RADIUS)
    .backgroundColor(CardStyle.bg())
    .alignItems(HorizontalAlign.Start)
  }

  private peerFieldText(prop: string): string {
    const p = this.peer;
    if (p === null) return '';
    switch (prop) {
      case 'allowedIps': return p.allowedIps;
      case 'endpoint': return p.endpoint;
      case 'persistentKeepalive': return p.persistentKeepalive;
      case 'preSharedKey': return p.preSharedKey;
      case 'publicKey': return p.publicKey;
      default: return '';
    }
  }

  private peerSetFieldText(prop: string, value: string): void {
    const p = this.peer;
    if (p === null) return;
    switch (prop) {
      case 'allowedIps': p.allowedIps = value; break;
      case 'endpoint': p.endpoint = value; break;
      case 'persistentKeepalive': p.persistentKeepalive = value; break;
      case 'preSharedKey': p.preSharedKey = value; break;
      case 'publicKey': p.publicKey = value; break;
    }
    this.onFieldChange();
  }
}

// ==================== Reusable field component ====================

@Component
export struct EditorField {
  label: ResourceStr = '';
  /** @Prop so the parent's value changes (e.g. the "exclude private IPs"
   *  toggle rewriting the peer's allowedIps) sync into the field. The
   *  TextInput binds directly to this prop - matching the pattern used in
   *  AddTunnels.ets and LogViewer.ets - so external updates (key
   *  generation, programmatic rewrites) are reflected without a local copy. */
  @Prop value: string = '';
  placeholder: ResourceStr = '';
  inputType: InputType = InputType.Normal;
  /** Render the input in a monospace font (keys, endpoints, ...). */
  mono: boolean = false;
  onValueChange: (value: string) => void = () => {};

  build() {
    Column() {
      Text(this.label)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .margin({ bottom: 4, top: 8 })

      TextInput({
        text: this.value,
        placeholder: this.placeholder
      })
        .width('100%')
        .height(44)
        .fontSize(14)
        .fontFamily(this.mono ? 'monospace' : undefined)
        .type(this.inputType)
        .backgroundColor($r('app.color.surface_alt'))
        .borderRadius(10)
        .placeholderColor($r('app.color.text_hint'))
        .placeholderFont({ size: 14 })
        .caretColor($r('app.color.primary'))
        .onChange((value: string) => {
          this.onValueChange(value);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
