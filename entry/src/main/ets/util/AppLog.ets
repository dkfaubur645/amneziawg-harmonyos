/**
 * AppLog - in-memory ring buffer of log entries.
 *
 * HarmonyOS has no logcat, so the app keeps its own log ring. The AmneziaApp
 * singleton, backends and UI layers append entries here; the LogViewer page
 * subscribes to render them. Entries are capped at MAX_ENTRIES.
 */

export class AppLogEntry {
  readonly timestamp: string;
  readonly level: string;
  readonly tag: string;
  readonly message: string;

  constructor(level: string, tag: string, message: string) {
    const now = new Date();
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    const ss = String(now.getSeconds()).padStart(2, '0');
    this.timestamp = hh + ':' + mm + ':' + ss;
    this.level = level;
    this.tag = tag;
    this.message = message;
  }
}

const MAX_ENTRIES: number = 2000;

export class AppLog {
  private static entries: AppLogEntry[] = [];
  private static listeners: ((entry: AppLogEntry) => void)[] = [];

  static add(level: string, tag: string, message: string): void {
    const entry = new AppLogEntry(level, tag, message);
    AppLog.entries.push(entry);
    if (AppLog.entries.length > MAX_ENTRIES) {
      AppLog.entries.splice(0, AppLog.entries.length - MAX_ENTRIES);
    }
    for (const listener of AppLog.listeners) {
      listener(entry);
    }
  }

  static info(tag: string, message: string): void {
    AppLog.add('I', tag, message);
  }

  static warn(tag: string, message: string): void {
    AppLog.add('W', tag, message);
  }

  static error(tag: string, message: string): void {
    AppLog.add('E', tag, message);
  }

  static getEntries(): AppLogEntry[] {
    return AppLog.entries;
  }

  static clear(): void {
    AppLog.entries = [];
  }

  static addListener(listener: (entry: AppLogEntry) => void): void {
    AppLog.listeners.push(listener);
  }

  static removeListener(listener: (entry: AppLogEntry) => void): void {
    const index = AppLog.listeners.indexOf(listener);
    if (index >= 0) AppLog.listeners.splice(index, 1);
  }
}