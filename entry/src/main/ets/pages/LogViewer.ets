/**
 * Log Viewer page.
 * Ported from LogViewerActivity.kt.
 *
 * Android streamed `logcat -b all -v threadtime *:V` through a ProcessBuilder
 * and parsed each line; HarmonyOS has no logcat, so the app keeps its own
 * in-memory log ring buffer (AppLog) that the AmneziaApp/backend layers write
 * to, and this page renders it. Hilog lines are captured for the session as
 * they are emitted (hilog.HiLog is the closest equivalent to logcat).
 *
 * Lines starting with a "#RRGGBB " color prefix (written by the backends to
 * tag lifecycle events) are rendered in that color.
 */

import { AppLog, AppLogEntry } from '../util/AppLog';
import { AmneziaApp } from '../AmneziaApp';
import { PageHeader } from '../components/ThemeChrome';

const MAX_LINES: number = 2000;

/** One rendered log line (color prefix split out). */
class LogLine {
  time: string;
  tag: string;
  color: string;
  message: string;

  constructor(time: string, tag: string, color: string, message: string) {
    this.time = time;
    this.tag = tag;
    this.color = color;
    this.message = message;
  }
}

@Entry
@Component
struct LogViewer {
  @State lines: LogLine[] = [];
  @State filter: string = '';
  private scroller: Scroller = new Scroller();
  private listener: (entry: AppLogEntry) => void = () => {};

  aboutToAppear(): void {
    this.render();
    this.listener = (entry: AppLogEntry) => {
      this.render();
    };
    AppLog.addListener(this.listener);
    // Prime with anything logged so far.
    this.render();
  }

  aboutToDisappear(): void {
    AppLog.removeListener(this.listener);
  }

  private render(): void {
    const entries = AppLog.getEntries();
    const out: LogLine[] = [];
    for (const entry of entries) {
      const color = entry.message.startsWith('#') && entry.message.length > 8 && entry.message[7] === ' '
        ? entry.message.substring(0, 7)
        : '';
      const message = color.length > 0 ? entry.message.substring(8) : entry.message;
      out.push(new LogLine(entry.timestamp, entry.tag, color, message));
    }
    this.lines = out;
    // Keep the view pinned to the bottom while new entries arrive.
    this.scroller.scrollEdge(Edge.Bottom);
  }

  private clear(): void {
    AppLog.clear();
    this.render();
  }

  /** Localized entry count for the header subtitle (plain string @Prop). */
  private entriesSubtitle(): string {
    const count = this.lines.length;
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        return ctx.resourceManager.getStringByNameSync('log_entries_count')
          .replace('%d', String(count));
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return count + ' entries';
  }

  /** Localized filter placeholder (plain string prop). */
  private filterPlaceholder(): string {
    try {
      const ctx = AmneziaApp.getInstance().getContext();
      if (ctx !== null) {
        return ctx.resourceManager.getStringByNameSync('log_filter_hint');
      }
    } catch {
      // Resource not available yet; use the fallback.
    }
    return 'Filter by tag or message...';
  }

  private visibleLines(): LogLine[] {
    if (this.filter.length === 0) {
      return this.lines;
    }
    const needle = this.filter.toLowerCase();
    return this.lines.filter((line: LogLine) =>
      line.tag.toLowerCase().includes(needle) || line.message.toLowerCase().includes(needle));
  }

  build() {
    Column() {
      // Title bar
      PageHeader({
        title: $r('app.string.log_viewer_title'),
        subtitle: this.entriesSubtitle(),
        onBack: () => {
          this.getUIContext().getRouter().back();
        }
      }) {
        Text($r('app.string.log_clear'))
          .fontSize(14)
          .fontColor($r('app.color.primary'))
          .padding(8)
          .onClick(() => {
            this.clear();
          })
      }

      // Filter bar
      Row() {
        TextInput({
          text: this.filter,
          placeholder: this.filterPlaceholder()
        })
          .height(40)
          .fontSize(13)
          .backgroundColor($r('app.color.surface'))
          .borderRadius(10)
          .layoutWeight(1)
          .placeholderColor($r('app.color.text_hint'))
          .caretColor($r('app.color.primary'))
          .onChange((value: string) => {
            this.filter = value;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })

      // Log text
      Scroll(this.scroller) {
        Column() {
          ForEach(this.visibleLines(), (line: LogLine) => {
            Row() {
              Text(line.time)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor('#66D4D4D4')
                .margin({ right: 8 })

              Column() {
                Text(line.tag)
                  .fontSize(10)
                  .fontFamily('monospace')
                  .fontColor(line.color.length > 0 ? line.color : '#66D4D4D4')

                Text(line.message)
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontColor(line.color.length > 0 ? line.color : '#D4D4D4')
                  .width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding({ top: 3, bottom: 3 })
          }, (line: LogLine, index: number) => index + '_' + line.time + '_' + line.message)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.log_background'))
  }
}
