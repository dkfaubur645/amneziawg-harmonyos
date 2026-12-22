/**
 * Index page - the main entry point that shows the tunnel list.
 * Ported from MainActivity.kt + TunnelListFragment.kt.
 *
 * Supports long-press multi-select (delete selected tunnels), mirroring the
 * Android ActionMode flow.
 */

import { AmneziaApp } from '../AmneziaApp';
import { ObservableTunnel } from '../model/ObservableTunnel';
import { ConnectionStatus } from '../model/ObservableTunnel';
import { TunnelState } from '../backend/Backend';
import { TunnelManager } from '../model/TunnelManager';
import { Config } from '../config/Config';
import { PageHeader, IconButton, PrimaryButton, CARD_RADIUS } from '../components/ThemeChrome';

@Entry
@Component
struct Index {
  @State tunnels: ObservableTunnel[] = [];
  @State isLoading: boolean = true;
  @State isSelectionMode: boolean = false;
  @State selectedTunnels: Set<string> = new Set();
  @State revision: number = 0;
  private longPressTimer: number = -1;
  private longPressTunnel: ObservableTunnel | null = null;
  /** Tunnels whose start button fired and are still flipping (disables the
   *  button so a double tap cannot start two bring-ups). */
  @State startingTunnels: Set<string> = new Set();

  aboutToAppear(): void {
    this.loadTunnels();
  }

  onPageShow(): void {
    // Refresh list when returning from detail/editor pages. Always refresh:
    // TunnelManager.onCreate() may still be in flight when the page first
    // appears, and the enumeration is fast enough to just re-read.
    this.loadTunnels();
  }

  private async loadTunnels(): Promise<void> {
    const app = AmneziaApp.getInstance();
    // Wait for EntryAbility.onCreate's async init (tunnel enumeration etc.)
    // instead of racing it: the first page's aboutToAppear can run before
    // init finishes, leaving the manager null and the list stuck loading.
    await AmneziaApp.waitInit(app);
    const manager = app.getTunnelManager();
    if (manager !== null) {
      this.tunnels = manager.getTunnels();
      manager.setOnTunnelsChanged(() => {
        this.tunnels = manager.getTunnels();
        this.revision++;
      });
      this.isLoading = false;
      this.revision++;
    }
  }

  private startLongPress(tunnel: ObservableTunnel): void {
    this.cancelLongPress();
    this.longPressTunnel = tunnel;
    this.longPressTimer = setTimeout(() => {
      this.longPressTimer = -1;
      if (!this.isSelectionMode) {
        this.isSelectionMode = true;
      }
      this.toggleSelected(tunnel);
      this.revision++;
    }, 500);
  }

  private cancelLongPress(): void {
    if (this.longPressTimer !== -1) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
    this.longPressTunnel = null;
  }

  private toggleSelected(tunnel: ObservableTunnel): void {
    const name = tunnel.getName();
    const next = new Set<string>(this.selectedTunnels);
    if (next.has(name)) {
      next.delete(name);
    } else {
      next.add(name);
    }
    this.selectedTunnels = next;
  }

  private exitSelectionMode(): void {
    this.isSelectionMode = false;
    this.selectedTunnels = new Set();
    this.revision++;
  }

  /**
   * Starts (or stops) the tunnel straight from the list: the round power
   * button on each card flips the tunnel without opening the detail page.
   * The manager call resolves after the extension is up (the tunnel is
   * already marked UP inside it), so the card's state pill flips on its own;
   * `startingTunnels` only guards against double taps while it runs.
   */
  private async toggleTunnel(tunnel: ObservableTunnel): Promise<void> {
    const name = tunnel.getName();
    if (this.startingTunnels.has(name)) return;
    this.startingTunnels = new Set<string>(this.startingTunnels).add(name);
    this.revision++;
    try {
      const manager = AmneziaApp.getInstance().getTunnelManager();
      if (manager !== null) {
        const found = manager.getTunnel(name);
        if (found !== undefined) {
          const target = found.getState() === TunnelState.UP
            ? TunnelState.DOWN : TunnelState.UP;
          await manager.setTunnelState(found, target);
        }
      }
    } catch {
      // The manager already logged the failure; the pill shows the outcome.
    } finally {
      const next = new Set<string>(this.startingTunnels);
      next.delete(name);
      this.startingTunnels = next;
      this.revision++;
    }
  }

  private async deleteSelected(): Promise<void> {
    const app = AmneziaApp.getInstance();
    const manager = app.getTunnelManager();
    if (manager === null) return;
    const names: string[] = Array.from(this.selectedTunnels);
    for (const name of names) {
      const tunnel = manager.getTunnel(name);
      if (tunnel !== undefined) {
        try {
          await manager.delete(tunnel);
        } catch {
          // Keep going with the rest.
        }
      }
    }
    this.exitSelectionMode();
  }

  /**
   * Localized tunnel-count subtitle ("1 tunnel" / "%d tunnels"). The @Prop
   * subtitle is a plain string, so the resource is resolved by name with an
   * English fallback when the resource bundle is not ready yet.
   */
  private tunnelsSubtitle(): string {
    const count = this.tunnels.length;
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        const rm = ctx.resourceManager;
        return count === 1
          ? rm.getStringByNameSync('tunnel_count')
          : rm.getStringByNameSync('tunnels_count').replace('%d', String(count));
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return count === 1 ? '1 tunnel' : count + ' tunnels';
  }

  build() {
    Column() {
      // Title bar (or selection action bar)
      if (this.isSelectionMode) {
        PageHeader({
          title: $r('app.string.tunnels'),
          subtitle: this.selectedTunnels.size + ' / ' + this.tunnels.length,
          showBack: false,
          onBack: () => {}
        }) {
          Row({ space: 4 }) {
            Text($r('app.string.cancel'))
              .fontSize(15)
              .fontColor($r('app.color.text_secondary'))
              .padding(8)
              .onClick(() => {
                this.exitSelectionMode();
              })

            Text($r('app.string.delete_tunnel'))
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.danger'))
              .padding(8)
              .onClick(() => {
                this.deleteSelected();
              })
          }
        }
      } else {
        PageHeader({
          title: $r('app.string.tunnels'),
          subtitle: this.tunnelsSubtitle(),
          showBack: false
        }) {
          Row({ space: 10 }) {
            IconButton({
              icon: $r('app.media.ic_settings'),
              onClickAction: () => {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/Settings' });
              }
            })

            IconButton({
              icon: $r('app.media.ic_add'),
              onClickAction: () => {
                this.getUIContext().getRouter().pushUrl({ url: 'pages/AddTunnels' });
              }
            })
          }
        }
      }

      // Tunnel list
      if (this.isLoading) {
        Column() {
          LoadingProgress()
            .width(48)
            .height(48)
            .color($r('app.color.primary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.tunnels.length === 0) {
        this.emptyView()
      } else {
        List({ space: 10 }) {
          ForEach(this.tunnels, (tunnel: ObservableTunnel) => {
            ListItem() {
              TunnelListItem({
                tunnel: tunnel,
                isSelected: this.selectedTunnels.has(tunnel.getName()),
                isSelectionMode: this.isSelectionMode,
                isStarting: this.startingTunnels.has(tunnel.getName()),
                revision: this.revision,
                onTunnelClick: () => {
                  if (this.isSelectionMode) {
                    this.toggleSelected(tunnel);
                    this.revision++;
                  } else {
                    this.getUIContext().getRouter().pushUrl({
                      url: 'pages/TunnelDetail',
                      params: { tunnelName: tunnel.getName() }
                    });
                  }
                },
                onToggle: () => {
                  this.toggleTunnel(tunnel);
                },
                onTunnelLongPress: () => {
                  this.startLongPress(tunnel);
                },
                onTunnelRelease: () => {
                  this.cancelLongPress();
                }
              })
            }
          }, (tunnel: ObservableTunnel) => tunnel.getName() + '|' +
            tunnel.getState() + '|' + tunnel.getConnectionStatus() + '|' +
            (this.isSelectionMode ? 'sel' : 'view') + '|' +
            (this.startingTunnels.has(tunnel.getName()) ? 'start' : '') + '|' +
            this.revision)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }

  @Builder
  emptyView() {
    Column() {
      Column() {
        Image($r('app.media.ic_add'))
          .width(30)
          .height(30)
          .fillColor($r('app.color.primary'))
      }
      .width(72)
      .height(72)
      .borderRadius(36)
      .backgroundColor($r('app.color.primary_light'))
      .justifyContent(FlexAlign.Center)

      Text($r('app.string.no_tunnels'))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .margin({ top: 16 })

      Text($r('app.string.empty_hint'))
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .margin({ top: 6 })
        .textAlign(TextAlign.Center)
        .padding({ left: 40, right: 40 })

      PrimaryButton({
        label: $r('app.string.add_tunnel'),
        onClickAction: () => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/AddTunnels' });
        }
      })
        .margin({ top: 24 })
        .width(220)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}

@Component
struct TunnelListItem {
  @ObjectLink tunnel: ObservableTunnel;
  @Prop isSelected: boolean = false;
  @Prop isSelectionMode: boolean = false;
  /** True while the parent's start/stop toggle for this tunnel is in flight. */
  @Prop isStarting: boolean = false;
  /** Bumped by Index on every notify so reused items re-render even when
   *  the key components (name/state/status) are unchanged. @Prop so the
   *  change is synced into the child (a plain member would keep the stale
   *  selection-mode layout when the parent re-renders with the same key). */
  @Prop revision: number = 0;
  onTunnelClick: () => void = () => {};
  onTunnelLongPress: () => void = () => {};
  onTunnelRelease: () => void = () => {};
  onToggle: () => void = () => {};

  private isUp(): boolean {
    return this.tunnel !== null && this.tunnel.getState() === TunnelState.UP;
  }

  private kind(): string {
    if (this.tunnel === null) return 'down';
    if (this.tunnel.getState() !== TunnelState.UP) return 'down';
    return this.tunnel.getConnectionStatus() === ConnectionStatus.CONNECTED ? 'up' : 'connecting';
  }

  @Builder
  checkbox() {
    Stack() {
      Text(this.isSelected ? '✓' : '')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.on_primary'))
    }
    .width(24)
    .height(24)
    .borderRadius(12)
    .backgroundColor(this.isSelected
      ? $r('app.color.primary')
      : Color.Transparent)
    .border({
      width: 2,
      color: this.isSelected
        ? $r('app.color.primary')
        : $r('app.color.text_hint')
    })
  }

  /** The round start/stop button: filled when up (tap = stop), outline when
   *  down (tap = start), spinner while the transition is in flight. */
  @Builder
  toggleButton() {
    Column() {
      Stack() {
        if (this.isStarting) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(this.isUp()
              ? $r('app.color.tunnel_down')
              : $r('app.color.on_primary'))
        } else {
          Circle()
            .width(24)
            .height(24)
            .fill(this.isUp()
              ? $r('app.color.primary')
              : Color.Transparent)
            .stroke(this.isUp()
              ? $r('app.color.primary')
              : $r('app.color.primary'))
            .strokeWidth(2)
          Text(this.isUp() ? '■' : '▶')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.isUp()
              ? $r('app.color.on_primary')
              : $r('app.color.primary'))
        }
      }
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundColor($r('app.color.surface_alt'))
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.onToggle();
    })
  }

  build() {
    Row() {
      if (this.isSelectionMode) {
        Row() {
          this.checkbox()
        }
        .width(40)
      } else {
        // Status indicator
        Stack() {
          Circle()
            .width(10)
            .height(10)
            .fill(this.kind() === 'up'
              ? $r('app.color.tunnel_up')
              : (this.kind() === 'connecting'
                ? $r('app.color.tunnel_connecting')
                : $r('app.color.tunnel_down')))
        }
        .width(36)
      }

      // Tunnel info
      Column() {
        Text(this.tunnel.getName())
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // Start/stop button (the detail page stays one tap away through the
      // card body; the button itself only flips the tunnel).
      if (!this.isSelectionMode) {
        this.toggleButton()
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .borderRadius(CARD_RADIUS)
    .backgroundColor($r('app.color.surface'))
    .shadow({
      radius: 12,
      color: $r('app.color.shadow'),
      offsetY: 2
    })
    .onClick(() => {
      this.onTunnelClick();
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.onTunnelLongPress();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.onTunnelRelease();
      }
    })
  }
}
