// Who started phrases, custom emoji, or GIFs that other people copied. Ported from Trendsetter.swift.
import type { ArchivedMessage } from './types';
import { isLetter, isNumber } from './text';

export interface Trend {
  item: string;
  originator: string;
  started: number;
  adopters: number;
}

export interface Use {
  person: string;
  time: number;
  items: Iterable<string>;
}

export const MINIMUM_ADOPTERS = 3;
export const COMMON_EARLY_PEOPLE = 3;
export const EARLY_WINDOW_MS = 14 * 86_400_000;
export const GIF_HOSTS = ['tenor.com/', 'giphy.com/'];

export const STOP_WORDS = new Set(
  `a about after again all also am an and any are as at back be because been but by can cant could did didnt do does doesnt
dont even for from get go going gonna good got had has have he her here him his how i if ill im in is isnt it its ive just
know like lmao lol make me more much my no not now of oh ok okay on one or our out really right same say see she should so
some still that thats the their them then there they think this to too u up us very want was wasnt we well were what when
where which who why will with would yeah yes you your youre`.split(/\s+/),
);

const LINKS_AND_TAGS = /https?:\/\/\S+|<[^<>\s]*>/g;
const LINK = /https?:\/\/\S+/g;
const CUSTOM_EMOJI = /<a?:(\w+):(\d+)>/g;

/** Every 2–4-word run in the message, skipping runs made only of stop words. */
export function phrases(text: string): Set<string> {
  let lowered = text.toLowerCase();
  if (lowered.includes('<') || lowered.includes('http')) lowered = lowered.replace(LINKS_AND_TAGS, ' ');
  const cleaned = lowered.replace(/['’]/g, '');
  const w: string[] = [];
  let current = '';
  for (const ch of cleaned) {
    if (isLetter(ch) || isNumber(ch)) current += ch;
    else if (current) { w.push(current); current = ''; }
  }
  if (current) w.push(current);
  const result = new Set<string>();
  if (w.length < 2) return result;
  const common = w.map((x) => STOP_WORDS.has(x));
  for (let start = 0; start < w.length; start++) {
    for (let length = 2; length <= 4 && start + length <= w.length; length++) {
      let allCommon = true;
      for (let i = start; i < start + length; i++) if (!common[i]) { allCommon = false; break; }
      if (allCommon) continue;
      result.add(w.slice(start, start + length).join(' '));
    }
  }
  return result;
}

/** Custom emoji typed in the message (`name:id`) and GIF links. */
export function emojiAndGIFs(message: ArchivedMessage): Set<string> {
  const items = new Set<string>();
  for (const m of message.content.matchAll(CUSTOM_EMOJI)) items.add(`${m[1]}:${m[2]}`);
  const embedded = message.embeds.filter((e) => e.type === 'gifv' && e.url).map((e) => e.url!);
  const linked = Array.from(message.content.matchAll(LINK), (m) => m[0])
    .filter((link) => GIF_HOSTS.some((h) => link.toLowerCase().includes(h)));
  for (const link of [...embedded, ...linked]) {
    let key = link.toLowerCase();
    while (key.endsWith('/')) key = key.slice(0, -1);
    items.add(key);
  }
  return items;
}

/** A phrase in quotes, `:pog:`, or "a GIF". */
export function display(item: string): string {
  if (item.includes('://')) return 'a GIF';
  const parts = item.split(':');
  if (parts.length === 2 && /^\d+$/.test(parts[1]) && !item.includes(' ')) return `:${parts[0]}:`;
  return `“${item}”`;
}

interface Record_ {
  originator: string;
  started: number;
  adopters: Set<string>;
  earlyPeople: Set<string>;
}

/** Every item with enough adopters that wasn't already common early on. `uses` must be in time order. */
export function trends(uses: Iterable<Use>, rangeStart: number): Trend[] {
  const earlyUntil = rangeStart + EARLY_WINDOW_MS;
  const records = new Map<string, Record_>();
  for (const use of uses) {
    for (const item of use.items) {
      let record = records.get(item);
      if (!record) {
        record = { originator: use.person, started: use.time, adopters: new Set(), earlyPeople: new Set() };
        records.set(item, record);
      }
      if (use.person !== record.originator) record.adopters.add(use.person);
      if (use.time < earlyUntil) record.earlyPeople.add(use.person);
    }
  }
  const found: Trend[] = [];
  for (const [item, r] of records) {
    if (r.adopters.size >= MINIMUM_ADOPTERS && r.earlyPeople.size < COMMON_EARLY_PEOPLE) {
      found.push({ item, originator: r.originator, started: r.started, adopters: r.adopters.size });
    }
  }
  return found;
}

/** Each originator's single best trend: most adopters, then longest phrase, then earliest. */
export function bestPerPerson(list: Trend[]): Trend[] {
  const wordsIn = (t: Trend) => t.item.split(' ').filter(Boolean).length;
  const isBetter = (a: Trend, b: Trend) => {
    if (a.adopters !== b.adopters) return a.adopters > b.adopters;
    if (wordsIn(a) !== wordsIn(b)) return wordsIn(a) > wordsIn(b);
    if (a.started !== b.started) return a.started < b.started;
    return a.item < b.item;
  };
  const best = new Map<string, Trend>();
  for (const t of list) {
    const current = best.get(t.originator);
    if (!current || isBetter(t, current)) best.set(t.originator, t);
  }
  return Array.from(best.values());
}
