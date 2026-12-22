/**
 * Represents a single key=value attribute line in a config.
 * Ported from Attribute.java.
 */

// Java's Attribute.parse uses matcher.matches() (full match). The pattern is
// anchored, but exec() with a non-anchored pattern would match the first
// "key = value" fragment anywhere in the line — keep the anchors and use
// String.match() so the whole line must match.
const LINE_PATTERN: RegExp = /^(\w+)\s*=\s*(.*?)\s*$/;
const LIST_SEPARATOR: RegExp = /\s*,\s*/;

export class Attribute {
  private key: string;
  private value: string;

  private constructor(key: string, value: string) {
    this.key = key;
    this.value = value;
  }

  static join(values: string[]): string {
    return values.join(', ');
  }

  static parse(line: string): Attribute | null {
    // String.match with a global flag would return every match; with a plain
    // (non-global) pattern it behaves like exec() but is the idiomatic
    // full-line check. The anchors in LINE_PATTERN guarantee at most one match.
    const parts = line.match(LINE_PATTERN);
    if (parts === null) return null;
    if (parts.length < 3) return null; // defensive: no capture groups
    const key = parts[1];
    const value = parts[2];
    if (key === undefined || value === undefined) return null;
    return new Attribute(key, value);
  }

  static split(value: string): string[] {
    return value.split(LIST_SEPARATOR);
  }

  getKey(): string {
    return this.key;
  }

  getValue(): string {
    return this.value;
  }
}