// Small helpers that stand in for Swift's String and Character behavior.

const segmenter = new Intl.Segmenter('en', { granularity: 'grapheme' });
const ASCII = /^[\x00-\x7f]*$/;

/** Characters as Swift counts them (grapheme clusters). */
export function graphemeCount(text: string): number {
  if (ASCII.test(text)) {
    let crlf = 0;
    for (let i = text.indexOf('\r\n'); i !== -1; i = text.indexOf('\r\n', i + 2)) crlf++;
    return text.length - crlf;
  }
  let count = 0;
  for (const _ of segmenter.segment(text)) count++;
  return count;
}

export function graphemes(text: string): string[] {
  if (ASCII.test(text) && !text.includes('\r\n')) return text.split('');
  return Array.from(segmenter.segment(text), (s) => s.segment);
}

/** The first `n` characters, counted like Swift. */
export function prefix(text: string, n: number): string {
  if (ASCII.test(text) && !text.includes('\r\n')) return text.slice(0, n);
  return graphemes(text).slice(0, n).join('');
}

export function words(text: string): string[] {
  return text.split(/\s+/u).filter((w) => w.length > 0);
}

const LETTER = /\p{L}/u;
export const isLetter = (ch: string) => LETTER.test(ch);
const NUMBER = /\p{N}/u;
export const isNumber = (ch: string) => NUMBER.test(ch);
const PUNCT = /^\p{P}$/u;
export const isPunctuation = (ch: string) => PUNCT.test(ch);

export const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
/** Swift's localizedStandardCompare: Finder-style, numbers in order. */
export function standardCompare(a: string, b: string): number {
  const c = collator.compare(a, b);
  return c !== 0 ? c : a < b ? -1 : a > b ? 1 : 0;
}

/** Swift's tuple `<`: the first unequal element decides, strings by plain code-unit order (not localized). */
export function compareTuples(a: readonly (string | number)[], b: readonly (string | number)[]): number {
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    if (a[i] < b[i]) return -1;
    if (a[i] > b[i]) return 1;
  }
  return a.length - b.length;
}

export function shortID(id: string): string {
  return id.slice(-4);
}

export function unknownName(id: string): string {
  return `Unknown (${shortID(id)})`;
}

/** "1,234", or "1.5" for fractions. */
export function formatValue(value: number): string {
  return Number.isInteger(value)
    ? value.toLocaleString('en-US')
    : value.toLocaleString('en-US', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
}

/** Local calendar pieces for a timestamp. */
export function local(ms: number) {
  const d = new Date(ms);
  return {
    hour: d.getHours(),
    minute: d.getMinutes(),
    weekday: d.getDay(),
    /** A day number that goes up by one each local day. */
    dayNumber: Math.floor(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86_400_000),
  };
}

const dayFormat = new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
const dateTimeFormat = new Intl.DateTimeFormat('en-US', {
  month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit',
});
export const formatDay = (ms: number) => dayFormat.format(ms);
export const formatDateTime = (ms: number) => dateTimeFormat.format(ms);
