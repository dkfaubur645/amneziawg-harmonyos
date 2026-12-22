/**
 * Tunnel Detail page - shows tunnel config, stats, and controls.
 * Ported from TunnelDetailFragment.kt + TunnelDetailActivity.kt.
 *
 * While the tunnel is UP, statistics are refreshed every second through a
 * timer (mirroring the Android updateStats() loop) and rendered with
 * QuantityFormatter (transfer_rx_tx / latest_handshake_ago).
 */

import { ComponentContent, UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AmneziaApp } from '../AmneziaApp';
import { ObservableTunnel } from '../model/ObservableTunnel';
import { ConnectionStatus } from '../model/ObservableTunnel';
import { TunnelState, Statistics } from '../backend/Backend';
import { TunnelManager } from '../model/TunnelManager';
import { GoBackend } from '../backend/GoBackend';
import { Config } from '../config/Config';
import { Peer } from '../config/Peer';
import { QuantityFormatter } from '../util/QuantityFormatter';
import { ErrorMessages } from '../util/ErrorMessages';
import { UserKnobs } from '../util/UserKnobs';
import {
  PageHeader,
  SectionCard,
  InfoRow,
  CARD_RADIUS
} from '../components/ThemeChrome';

const STATS_INTERVAL_MS: number = 1000;
const DOMAIN: number = 0x0001;
const TAG: string = 'AmneziaWG/TunnelDetail';

@Entry
@Component
struct TunnelDetail {
  @State tunnel: ObservableTunnel | null = null;
  @State config: Config | null = null;
  @State stats: Statistics | null = null;
  @State rxText: string = '';
  @State txText: string = '';
  @State totalRxText: string = '';
  @State totalTxText: string = '';
  @State handshakeText: string = '';
  @State isToggling: boolean = false;
  @State revision: number = 0;
  private statsTimer: number = -1;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as Record<string, string> | undefined;
    if (params !== undefined) {
      const tunnelName = params['tunnelName'];
      if (tunnelName !== undefined) {
        const app = AmneziaApp.getInstance();
        const manager = app.getTunnelManager();
        if (manager !== null) {
          const tunnel = manager.getTunnel(tunnelName);
          if (tunnel !== undefined) {
            this.tunnel = tunnel;
            this.loadConfig();
            this.updateStats();
            this.startStatsTimer();
          }
        }
      }
    }
  }

  aboutToDisappear(): void {
    this.stopStatsTimer();
  }

  private startStatsTimer(): void {
    this.stopStatsTimer();
    this.statsTimer = setInterval(() => {
      this.updateStats();
    }, STATS_INTERVAL_MS);
  }

  private stopStatsTimer(): void {
    if (this.statsTimer !== -1) {
      clearInterval(this.statsTimer);
      this.statsTimer = -1;
    }
  }

  private async loadConfig(): Promise<void> {
    if (this.tunnel === null) return;
    const app = AmneziaApp.getInstance();
    const manager: TunnelManager | null = app.getTunnelManager();
    if (manager !== null) {
      this.config = await manager.getTunnelConfig(this.tunnel);
    }
  }

  /** Re-read the tunnel (its name may have changed) after a rename. */
  private reloadTunnel(): void {
    const tunnel = this.tunnel;
    if (tunnel === null) return;
    const manager: TunnelManager | null = AmneziaApp.getInstance().getTunnelManager();
    if (manager !== null) {
      const found = manager.getTunnel(tunnel.getName());
      if (found !== undefined) {
        this.tunnel = found;
      }
    }
    this.loadConfig();
    this.updateStats();
  }

  private async updateStats(): Promise<void> {
    if (this.tunnel === null) return;
    const app = AmneziaApp.getInstance();
    const manager: TunnelManager | null = app.getTunnelManager();
    if (manager !== null) {
      this.stats = await manager.getTunnelStatistics(this.tunnel);
      await this.renderStats();
    }
  }

  private async renderStats(): Promise<void> {
    const stats = this.stats;
    if (stats === null) {
      this.rxText = '';
      this.txText = '';
      this.totalRxText = '';
      this.totalTxText = '';
      this.handshakeText = '';
      return;
    }
    this.totalRxText = await QuantityFormatter.formatBytes(stats.totalRx());
    this.totalTxText = await QuantityFormatter.formatBytes(stats.totalTx());

    // Per-peer stats keyed by public key hex, mirroring the Android layout.
    let rxText = '';
    let txText = '';
    let handshakeText = '';
    if (this.config !== null) {
      for (const peer of this.config.peers) {
        const peerStats = stats.peer(peer.publicKey.toHex());
        if (peerStats !== undefined) {
          if (rxText.length > 0) { rxText += ', '; txText += ', '; }
          rxText += await QuantityFormatter.formatBytes(peerStats.rxBytes);
          txText += await QuantityFormatter.formatBytes(peerStats.txBytes);
        }
      }
    }
    const lastHandshake = this.getLastHandshake(stats);
    if (lastHandshake > 0) {
      handshakeText = await QuantityFormatter.formatEpochAgo(lastHandshake);
    }
    this.rxText = rxText;
    this.txText = txText;
    this.handshakeText = handshakeText;
  }

  private getLastHandshake(stats: Statistics): number {
    let last = 0;
    for (const key of stats.peers()) {
      const peerStats = stats.peer(key);
      if (peerStats !== undefined && peerStats.latestHandshakeEpochMillis > last) {
        last = peerStats.latestHandshakeEpochMillis;
      }
    }
    return last;
  }

  private isUp(): boolean {
    return this.tunnel !== null && this.tunnel.getState() === TunnelState.UP;
  }

  private statusKind(): string {
    if (this.tunnel === null) return 'down';
    if (this.tunnel.getState() !== TunnelState.UP) return 'down';
    return this.tunnel.getConnectionStatus() === ConnectionStatus.CONNECTED ? 'up' : 'connecting';
  }

  /**
   * Localized header subtitle ("Connected" / "Connecting..." / "Disconnected",
   * reusing the hero-card resources). The @Prop subtitle is a plain string, so
   * the resource is resolved by name with an English fallback when the
   * resource bundle is not ready yet.
   */
  private statusSubtitle(): string {
    const kind = this.statusKind();
    const fallback = kind === 'up' ? 'Connected' : (kind === 'connecting' ? 'Connecting...' : 'Disconnected');
    const resName = kind === 'up' ? 'connected' : (kind === 'connecting' ? 'connecting' : 'disconnected');
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        return ctx.resourceManager.getStringByNameSync(resName);
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return fallback;
  }

  /**
   * Localized per-peer stats line ("rx: ... · tx: ...", resource stats_rx_tx
   * with %1$s/%2$s). Falls back to the English form when the resource bundle
   * is not ready yet.
   */
  private statsLine(): string {
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        return ctx.resourceManager.getStringByNameSync('stats_rx_tx')
          .replace('%1$s', this.rxText)
          .replace('%2$s', this.txText);
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return 'rx: ' + this.rxText + '  ·  tx: ' + this.txText;
  }

  /**
   * Resolves a string resource by name; falls back to `fallback` when the
   * resource bundle is not ready yet (same pattern as TunnelEditor.str).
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

  /**
   * Localizes the TunnelManager name errors (duplicate / invalid name) that
   * reach the page (rename collisions, delete/setTunnelConfig pre-check
   * misses). Anything else falls through to ErrorMessages at the call sites.
   */
  private localizedNameError(e: Error): string | null {
    if (e.message.startsWith('Tunnel "') && e.message.endsWith('" already exists')) {
      const name = e.message.substring('Tunnel "'.length, e.message.length - '" already exists'.length);
      return this.str('tunnel_already_exists', 'Tunnel "%s" already exists').replace('%s', name);
    }
    if (e.message === 'Invalid tunnel name') {
      return this.str('invalid_tunnel_name', 'Invalid tunnel name');
    }
    return null;
  }

  private async toggleTunnel(): Promise<void> {
    if (this.tunnel === null || this.isToggling) return;
    this.isToggling = true;
    try {
      const app = AmneziaApp.getInstance();
      const manager = app.getTunnelManager();
      if (manager !== null) {
        const newState = this.tunnel.getState() === TunnelState.UP
          ? TunnelState.DOWN : TunnelState.UP;
        await manager.setTunnelState(this.tunnel, newState);
        // Force a re-render: the hero text, the header subtitle and the
        // stats section are computed from isUp()/statusKind(); a plain
        // member reassignment would not refresh them (2026-12-17: the
        // subtitle stayed on "Connected" after a disconnect).
        this.revision++;
      }
    } catch (e) {
      const err = e as Error;
      this.handshakeText = this.localizedNameError(err) ?? ErrorMessages.get(err);
    } finally {
      this.isToggling = false;
    }
  }

  /**
   * Debug hook (long-press the Connect button): stop the VPN extension.
   * Gated by the developer-mode knob (Settings > Appearance): without it the
   * hook stays silent so an accidental long-press only logs.
   */
  private debugStopExtension(): void {
    const backend = AmneziaApp.getInstance().getBackend();
    if (backend instanceof GoBackend) {
      backend.stopDebugExtension().catch((e: Error) => {
        hilog.error(DOMAIN, TAG, 'debug stop failed: %{public}s', e.message);
      });
      UserKnobs.getDeveloperMode().then((dev: boolean) => {
        if (dev) {
          this.getUIContext().getPromptAction()
            .showToast({ message: $r('app.string.debug_stop_toast') });
        }
      });
    }
  }

  private async renameTunnel(): Promise<void> {
    if (this.tunnel === null) return;
    const currentName = this.tunnel.getName();
    try {
      // promptAction.showDialog has no text field, so the rename dialog is a
      // custom component dialog (ComponentContent + openCustomDialog) with a
      // TextInput; confirming routes through TunnelManager.setTunnelName
      // (which renames the .conf file too).
      const newName = await this.showRenameDialog(currentName);
      if (newName === null) return;
      const trimmed: string = newName.trim();
      if (trimmed.length === 0 || trimmed === currentName) return;
      const manager = AmneziaApp.getInstance().getTunnelManager();
      if (manager === null) return;
      await manager.setTunnelName(this.tunnel, trimmed);
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.renamed') });
      this.revision++;
      // The header/detail title and the config file both follow the new name.
      this.reloadTunnel();
    } catch (e) {
      const err = e as Error;
      this.handshakeText = this.localizedNameError(err) ?? ErrorMessages.get(err);
    }
  }

  /**
   * Custom rename dialog shown through UIContext.PromptAction.openCustomDialog.
   * Returns the entered name, or null when dismissed.
   */
  private showRenameDialog(currentName: string): Promise<string | null> {
    const uiContext: UIContext = this.getUIContext();
    const prompt = uiContext.getPromptAction();
    return new Promise<string | null>((resolve) => {
      const content = new ComponentContent<RenameDialogParams>(
        uiContext,
        wrapBuilder(renameDialogBuilder),
        new RenameDialogParams(currentName, (name: string) => {
          prompt.closeCustomDialog(content);
          resolve(name);
        }, () => {
          prompt.closeCustomDialog(content);
          resolve(null);
        })
      );
      prompt.openCustomDialog(content, { alignment: DialogAlignment.Center });
    });
  }

  private async deleteTunnel(): Promise<void> {
    if (this.tunnel === null) return;
    const name = this.tunnel.getName();
    // UIContext.PromptAction#showDialog (the module-level promptAction
    // function is deprecated since API 18). showDialog can reject, so the
    // whole confirmation flows through one try/catch: a failure here means
    // the dialog could not be shown, which is a bring-down-level problem.
    let confirmed = false;
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: $r('app.string.delete_tunnel'),
        message: name,
        buttons: [
          { text: $r('app.string.cancel'), color: '#8A8A8A' },
          { text: $r('app.string.delete_tunnel'), color: '#F44747' }
        ]
      });
      confirmed = result.index === 1;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'delete confirmation failed: %{public}s', (e as Error).message);
      this.handshakeText = ErrorMessages.get(e as Error);
      return;
    }
    if (!confirmed) return;
    const app = AmneziaApp.getInstance();
    const manager = app.getTunnelManager();
    if (manager === null) return;
    try {
      await manager.delete(this.tunnel);
      this.getUIContext().getRouter().back();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'delete failed: %{public}s', (e as Error).message);
      const err = e as Error;
      this.handshakeText = this.localizedNameError(err) ?? ErrorMessages.get(err);
    }
  }

  private async editTunnel(): Promise<void> {
    if (this.tunnel === null) return;
    try {
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/TunnelEditor',
        params: { tunnelName: this.tunnel.getName() }
      });
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'pushUrl(TunnelEditor) failed: %{public}s', (e as Error).message);
      this.handshakeText = ErrorMessages.get(e as Error);
    }
  }

  build() {
    Column() {
      // Title bar
      PageHeader({
        title: this.tunnel?.getName() ?? '',
        subtitle: this.statusSubtitle(),
        revision: this.revision,
        onBack: () => {
          this.getUIContext().getRouter().back();
        }
      }) {
        Row({ space: 2 }) {
          Text($r('app.string.rename'))
            .fontSize(13)
            .fontColor($r('app.color.primary'))
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .onClick(() => {
              this.renameTunnel();
            })

          Text($r('app.string.edit_tunnel'))
            .fontSize(13)
            .fontColor($r('app.color.primary'))
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .onClick(() => {
              this.editTunnel();
            })

          Text($r('app.string.delete_tunnel'))
            .fontSize(13)
            .fontColor($r('app.color.danger'))
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .onClick(() => {
              this.deleteTunnel();
            })
        }
      }

      Scroll() {
        Column({ space: 14 }) {
          // Connection hero card
          Column() {
            Row() {
              Stack() {
                Circle()
                  .width(64)
                  .height(64)
                  .fill(this.statusKind() === 'up'
                    ? $r('app.color.primary_light')
                    : $r('app.color.surface_alt'))

                Circle()
                  .width(18)
                  .height(18)
                  .fill(this.statusKind() === 'up'
                    ? $r('app.color.tunnel_up')
                    : (this.statusKind() === 'connecting'
                      ? $r('app.color.tunnel_connecting')
                      : $r('app.color.tunnel_down')))
              }

              Column() {
                Text(this.isUp()
                  ? (this.statusKind() === 'up'
                    ? $r('app.string.connected')
                    : $r('app.string.connecting'))
                  : $r('app.string.disconnected'))
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))

                Text(this.tunnel?.getName() ?? '')
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
                  .margin({ top: 2 })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 14 })
            }
            .width('100%')

            // Toggle button
            Button(this.isUp() ? $r('app.string.disconnect') : $r('app.string.connect'))
              .width('100%')
              .height(52)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isUp() ? $r('app.color.text_primary') : $r('app.color.on_primary'))
              .backgroundColor(this.isUp() ? $r('app.color.surface_alt') : $r('app.color.primary'))
              .borderRadius(14)
              .margin({ top: 18 })
              .enabled(!this.isToggling)
              .opacity(this.isToggling ? 0.6 : 1)
              .onClick(() => {
                this.toggleTunnel();
              })
              .gesture(
                LongPressGesture()
                  .onAction(() => {
                    this.debugStopExtension();
                  })
              )
          }
          .width('100%')
          .padding(18)
          .borderRadius(CARD_RADIUS)
          .backgroundColor($r('app.color.surface'))

          // Error message (bring-up failures / delete errors)
          if (this.handshakeText.length > 0 && !this.isUp()) {
            Row() {
              Text(this.handshakeText)
                .fontSize(13)
                .fontColor($r('app.color.danger'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding(12)
            .borderRadius(CARD_RADIUS)
            .backgroundColor($r('app.color.surface'))
          }

          // Statistics (only while UP)
          if (this.tunnel !== null && this.isUp()) {
            SectionCard({ title: $r('app.string.statistics') }) {
              Row() {
                Column() {
                  Text('↓')
                    .fontSize(18)
                    .fontColor($r('app.color.primary'))

                  Text(this.totalRxText.length > 0 ? this.totalRxText : '—')
                    .fontSize(17)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .margin({ top: 4 })

                  Text($r('app.string.download'))
                    .fontSize(11)
                    .fontColor($r('app.color.text_secondary'))
                    .margin({ top: 2 })
                }
                .layoutWeight(1)

                Column() {
                  Text('↑')
                    .fontSize(18)
                    .fontColor($r('app.color.accent'))

                  Text(this.totalTxText.length > 0 ? this.totalTxText : '—')
                    .fontSize(17)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .margin({ top: 4 })

                  Text($r('app.string.upload'))
                    .fontSize(11)
                    .fontColor($r('app.color.text_secondary'))
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
              }
              .width('100%')

              if (this.rxText.length > 0) {
                Text(this.statsLine())
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .margin({ top: 12 })
                  .width('100%')
              }

              if (this.handshakeText.length > 0) {
                Row() {
                  Text($r('app.string.last_handshake'))
                    .fontSize(13)
                    .fontColor($r('app.color.text_secondary'))

                  Blank()

                  Text(this.handshakeText)
                    .fontSize(13)
                    .fontColor($r('app.color.text_primary'))
                }
                .width('100%')
                .margin({ top: 12 })
              }
            }
          }

          // Interface section
          if (this.config !== null) {
            SectionCard({ title: $r('app.string.interface_section') }) {
              InfoRow({
                label: $r('app.string.public_key'),
                value: this.config!.interfaze.keyPair.getPublicKey().toBase64(),
                mono: true
              })

              if (this.config!.interfaze.addresses.length > 0) {
                InfoRow({
                  label: $r('app.string.address'),
                  value: this.config!.interfaze.addresses.join(', '),
                  mono: true
                })
              }

              if (this.config!.interfaze.dnsServers.length > 0) {
                InfoRow({
                  label: $r('app.string.dns'),
                  value: this.config!.interfaze.dnsServers.join(', '),
                  mono: true
                })
              }

              if (this.config!.interfaze.mtu !== null) {
                InfoRow({
                  label: $r('app.string.mtu'),
                  value: String(this.config!.interfaze.mtu)
                })
              }

              if (this.config!.interfaze.listenPort !== null) {
                InfoRow({
                  label: $r('app.string.listen_port'),
                  value: String(this.config!.interfaze.listenPort)
                })
              }

              // AWG-specific parameters
              if (this.config!.interfaze.junkPacketCount !== null) {
                InfoRow({ label: $r('app.string.jc'), value: String(this.config!.interfaze.junkPacketCount) })
              }
              if (this.config!.interfaze.junkPacketMinSize !== null) {
                InfoRow({ label: $r('app.string.jmin'), value: String(this.config!.interfaze.junkPacketMinSize) })
              }
              if (this.config!.interfaze.junkPacketMaxSize !== null) {
                InfoRow({ label: $r('app.string.jmax'), value: String(this.config!.interfaze.junkPacketMaxSize) })
              }
              if (this.config!.interfaze.initPacketJunkSize !== null) {
                InfoRow({ label: $r('app.string.s1'), value: String(this.config!.interfaze.initPacketJunkSize) })
              }
              if (this.config!.interfaze.responsePacketJunkSize !== null) {
                InfoRow({ label: $r('app.string.s2'), value: String(this.config!.interfaze.responsePacketJunkSize) })
              }
              if (this.config!.interfaze.cookieReplyPacketJunkSize !== null) {
                InfoRow({ label: $r('app.string.s3'), value: String(this.config!.interfaze.cookieReplyPacketJunkSize) })
              }
              if (this.config!.interfaze.transportPacketJunkSize !== null) {
                InfoRow({ label: $r('app.string.s4'), value: String(this.config!.interfaze.transportPacketJunkSize) })
              }
            }
          }

          // Peers section
          if (this.config !== null && this.config!.peers.length > 0) {
            SectionCard({ title: $r('app.string.peers_section') }) {
              ForEach(this.config!.peers, (peer: Peer, index: number) => {
                Column() {
                  if (index > 0) {
                    Divider()
                      .color($r('app.color.divider'))
                      .margin({ top: 6, bottom: 6 })
                  }

                  Row() {
                    Text($r('app.string.peer'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))

                    Blank()

                    Text(peer.publicKey.toBase64().substring(0, 8))
                      .fontSize(12)
                      .fontFamily('monospace')
                      .fontColor($r('app.color.text_secondary'))
                  }
                  .width('100%')
                  .padding({ top: 2, bottom: 6 })

                  InfoRow({
                    label: $r('app.string.public_key'),
                    value: peer.publicKey.toBase64(),
                    mono: true
                  })

                  if (peer.endpoint !== null) {
                    InfoRow({
                      label: $r('app.string.endpoint'),
                      value: peer.endpoint!.toString(),
                      mono: true
                    })
                  }

                  if (peer.allowedIps.length > 0) {
                    InfoRow({
                      label: $r('app.string.allowed_ips'),
                      value: peer.allowedIps.join(', '),
                      mono: true
                    })
                  }

                  if (peer.persistentKeepalive !== null) {
                    InfoRow({
                      label: $r('app.string.persistent_keepalive'),
                      value: String(peer.persistentKeepalive)
                    })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }, (peer: Peer, index: number) => index.toString())
            }
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }
}

/**
 * Rename dialog: a card with a title, a text field pre-filled with the current
 * name, and Cancel / Rename buttons. Used by [TunnelDetail.renameTunnel].
 */
@Component
struct RenameTunnelDialog {
  initialName: string = '';
  onSubmit: (name: string) => void = () => {};
  onDismiss: () => void = () => {};
  @State draft: string = '';

  aboutToAppear(): void {
    this.draft = this.initialName;
  }

  build() {
    Column() {
      Text($r('app.string.rename_tunnel_title'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')

      Text($r('app.string.rename_tunnel_hint'))
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .margin({ top: 6, bottom: 14 })

      TextInput({ text: this.draft, placeholder: 'tunnel1' })
        .width('100%')
        .height(48)
        .fontSize(16)
        .backgroundColor($r('app.color.surface_alt'))
        .borderRadius(12)
        .placeholderColor($r('app.color.text_hint'))
        .caretColor($r('app.color.primary'))
        .onChange((value: string) => {
          this.draft = value;
        })

      Row({ space: 12 }) {
        Blank()

        Text($r('app.string.cancel'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .onClick(() => {
            this.onDismiss();
          })

        Text($r('app.string.ok_rename'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_primary'))
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(10)
          .backgroundColor($r('app.color.primary'))
          .onClick(() => {
            this.onSubmit(this.draft);
          })
      }
      .width('100%')
      .margin({ top: 18 })
    }
    .width('86%')
    .padding(20)
    .borderRadius(CARD_RADIUS)
    .backgroundColor($r('app.color.surface'))
  }
}

/**
 * Payload handed to [renameDialogBuilder] through ComponentContent: the
 * current tunnel name plus the submit / dismiss callbacks that close the
 * dialog and settle the showRenameDialog() promise.
 */
class RenameDialogParams {
  readonly initialName: string;
  readonly onSubmit: (name: string) => void;
  readonly onDismiss: () => void;

  constructor(initialName: string,
    onSubmit: (name: string) => void,
    onDismiss: () => void) {
    this.initialName = initialName;
    this.onSubmit = onSubmit;
    this.onDismiss = onDismiss;
  }
}

/**
 * Global builder wrapped once for ComponentContent; the card wrapper gives
 * the dialog its dimmed backdrop (the openCustomDialog path paints no mask
 * of its own).
 */
@Builder
function renameDialogBuilder(params: RenameDialogParams) {
  Column() {
    RenameTunnelDialog({
      initialName: params.initialName,
      onSubmit: params.onSubmit,
      onDismiss: params.onDismiss
    })
  }
  .width('100%')
  .height('100%')
  .justifyContent(FlexAlign.Center)
  .backgroundColor('rgba(0, 0, 0, 0.5)')
}
