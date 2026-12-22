/**
 * ThemeChrome - shared UI chrome used by every page:
 *
 *   PageHeader  title bar with back button and trailing action(s)
 *   SectionCard rounded card with a bold section title
 *   InfoRow     label + value line inside a detail card
 *   PrimaryButton / IconButton filled and icon buttons
 *   StatPill    compact status pill (Connected / Connecting / Disconnected)
 *
 * All colors resolve through the base/dark resource qualifiers, so the whole
 * app follows ThemeManager's window color mode.
 */

/** Consistent horizontal page padding. */
export const PAGE_PADDING: number = 16;
/** Corner radius of cards. */
export const CARD_RADIUS: number = 16;

@Component
export struct PageHeader {
  title: ResourceStr = '';
  /** Optional small subtitle rendered under the title. @Prop so a value
   *  change re-renders the header (a plain member would keep the stale
   *  subtitle when the page re-renders with the same parent state). */
  @Prop subtitle: string = '';
  /** Consumed only to force a rebuild: the parent bumps it after a
   *  connect/disconnect so the header re-evaluates its (computed)
   *  subtitle. */
  @Prop revision: number = 0;
  showBack: boolean = true;
  onBack: () => void = () => {};
  @BuilderParam trailing: () => void = this.defaultTrailing;

  @Builder
  defaultTrailing() {
  }

  build() {
    Row() {
      if (this.showBack) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(22)
            .height(22)
            .fillColor($r('app.color.text_primary'))
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.surface'))
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          this.onBack();
        })
      }

      Column() {
        Text(this.title)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        // Invisible consumer of `revision`: a 0-height placeholder whose
        // content changes when the parent bumps it, so the header rebuilds
        // and re-evaluates its computed subtitle (2026-12-17: the subtitle
        // stayed on "Connected" after a disconnect).
        Text(String(this.revision))
          .fontSize(1)
          .height(0)
          .opacity(0)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: this.showBack ? 12 : 0 })

      this.trailing()
    }
    .width('100%')
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: 12, bottom: 12 })
    .backgroundColor($r('app.color.background'))
  }
}

@Component
export struct SectionCard {
  title: ResourceStr = '';
  @BuilderParam content: () => void;

  build() {
    Column() {
      Row() {
        Text(this.title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ bottom: 10 })

      Divider()
        .color($r('app.color.divider'))
        .margin({ bottom: 10 })

      this.content()
    }
    .width('100%')
    .padding(16)
    .borderRadius(CARD_RADIUS)
    .backgroundColor($r('app.color.surface'))
  }
}

@Component
export struct InfoRow {
  label: ResourceStr = '';
  value: string = '';
  /** Render the value in a monospace font (keys, endpoints, ...). */
  mono: boolean = false;

  build() {
    Row() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)

      Text(this.value)
        .fontSize(13)
        .fontFamily(this.mono ? 'monospace' : undefined)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1.4)
        .textAlign(TextAlign.End)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxLines(2)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }
}

@Component
export struct PrimaryButton {
  label: ResourceStr = '';
  isEnabled: boolean = true;
  onClickAction: () => void = () => {};

  build() {
    Button(this.label)
      .width('100%')
      .height(48)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.on_primary'))
      .backgroundColor(this.isEnabled
        ? $r('app.color.primary')
        : $r('app.color.tunnel_down'))
      .borderRadius(12)
      .enabled(this.isEnabled)
      .onClick(() => {
        this.onClickAction();
      })
  }
}

/** Small round icon button used in header trailing slots. */
@Component
export struct IconButton {
  icon: Resource = $r('app.media.ic_settings');
  onClickAction: () => void = () => {};

  build() {
    Row() {
      Image(this.icon)
        .width(22)
        .height(22)
        .fillColor($r('app.color.text_primary'))
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor($r('app.color.surface'))
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.onClickAction();
    })
  }
}

@Component
export struct StatPill {
  /** One of 'up' | 'connecting' | 'down'. @Prop so a kind change re-renders
   *  the pill (status dot + colors follow the connection state). */
  @Prop kind: string = 'down';
  @Prop label: ResourceStr = '';
  /** Consumed only to force a rebuild (see PageHeader). */
  @Prop revision: number = 0;

  build() {
    Row({ space: 6 }) {
      Circle()
        .width(8)
        .height(8)
        .fill(this.kind === 'up'
          ? $r('app.color.tunnel_up')
          : (this.kind === 'connecting'
            ? $r('app.color.tunnel_connecting')
            : $r('app.color.tunnel_down')))

      Text(this.label)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.kind === 'up'
          ? $r('app.color.tunnel_up')
          : (this.kind === 'connecting'
            ? $r('app.color.tunnel_connecting')
            : $r('app.color.text_secondary')))

      // Invisible consumer of `revision` (see PageHeader).
      Text(String(this.revision))
        .fontSize(1)
        .height(0)
        .opacity(0)
    }
    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
    .borderRadius(999)
    .backgroundColor(this.kind === 'up'
      ? $r('app.color.primary_light')
      : $r('app.color.surface_alt'))
  }
}
