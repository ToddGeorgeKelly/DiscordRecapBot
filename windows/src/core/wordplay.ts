// Pangrams, palindromes, keyboard smashes, Nice., jinxes, and haikus. Ported from Wordplay.swift and Haiku.swift.
import { isPunctuation, words } from './text';

const ALPHABET = 'abcdefghijklmnopqrstuvwxyz';
const HOME_ROW = new Set('asdfghjkl;');
const WORDLIKE_PAIRS = new Set([
  'sh', 'sk', 'sl', 'ds', 'ks', 'ls', 'fs', 'gs', 'hs', 'ld', 'lf', 'lk', 'gh', 'gl', 'fl', 'gf', 'dg',
]);
const LINKS_AND_TAGS = /https?:\/\/\S+|<[^<>\s]*>/g;

export function isPangram(text: string): boolean {
  const lower = text.toLowerCase();
  for (const ch of ALPHABET) if (!lower.includes(ch)) return false;
  return true;
}

export function isPalindrome(text: string): boolean {
  const lower = text.toLowerCase();
  const w = words(lower);
  if (w.length < 3 || new Set(w).size <= 1) return false;
  const letters = lower.replace(/[^a-z]/g, '');
  return letters.length > 0 && letters === letters.split('').reverse().join('');
}

export function isKeyboardSmash(text: string): boolean {
  const token = text.trim().toLowerCase();
  if (token.length < 6 || !Array.from(token).every((c) => HOME_ROW.has(c))) return false;
  for (let i = 0; i + 1 < token.length; i++) {
    const a = token[i], b = token[i + 1];
    if (a !== b && !'a;'.includes(a) && !'a;'.includes(b) && !WORDLIKE_PAIRS.has(a + b)) return true;
  }
  return false;
}

export function isNice(text: string): boolean {
  if (!text.includes('69') && !text.includes('420')) return false;
  const numbers = text
    .replace(LINKS_AND_TAGS, ' ')
    .split(/[^0-9.,]+/)
    .map((s) => s.replace(/^[.,]+|[.,]+$/g, ''));
  return numbers.includes('69') || numbers.includes('420');
}

/** Lowercased, spaces collapsed, trailing punctuation dropped. Null when nothing is left. */
export function jinxText(text: string): string | null {
  let s = words(text.toLowerCase()).join(' ');
  while (s.length > 0) {
    const chars = Array.from(s);
    const last = chars[chars.length - 1];
    if (last === ' ' || isPunctuation(last)) s = chars.slice(0, -1).join('');
    else break;
  }
  return s.length ? s : null;
}

// MARK: Haiku

const UNSPEAKABLE = ['http', 'www.', '<@', '<#', '<:', '<a:'];
const VOWELS = new Set('aeiouy');
const HAS_NUMBER = /\p{N}/u;
const NOT_LETTER = /\P{L}/gu;

/** Estimated syllables in one word: 0 for punctuation or emoji, null when it can't be read aloud. */
export function syllables(word: string): number | null {
  const lower = word.toLowerCase();
  if (HAS_NUMBER.test(word) || UNSPEAKABLE.some((u) => lower.includes(u))) return null;
  let letters = lower.replace(NOT_LETTER, '');
  if (!letters) return 0;
  if (letters.length <= 3 || (/[^\x00-\x7f]/.test(letters) && Array.from(letters).length <= 3)) return 1;

  const consonantBefore = (suffix: string): string | null => {
    if (!letters.endsWith(suffix) || letters.length <= suffix.length) return null;
    return letters[letters.length - suffix.length - 1];
  };
  const before = consonantBefore('le');
  const esBefore = consonantBefore('es');
  const edBefore = consonantBefore('ed');
  if (letters.endsWith('e') && !letters.endsWith('ee') && !(letters.endsWith('le') && before !== null && !VOWELS.has(before))) {
    letters = letters.slice(0, -1);
  } else if (esBefore !== null && !'sxzcg'.includes(esBefore) && !letters.endsWith('ches') && !letters.endsWith('shes')) {
    letters = letters.slice(0, -2);
  } else if (edBefore !== null && !'td'.includes(edBefore)) {
    letters = letters.slice(0, -2);
  }

  let groups = 0;
  let previous = false;
  for (const ch of letters) {
    const vowel = VOWELS.has(ch);
    if (vowel && !previous) groups++;
    previous = vowel;
  }
  return Math.max(groups, 1);
}

const haikuCache = new Map<string, string[] | null>();

/** The message split into its three 5-7-5 lines, or null when it isn't a haiku. Remembers recent answers,
 * since the boards, the haiku list, and the award examples all ask about the same messages. */
export function haikuLines(text: string): string[] | null {
  const cached = haikuCache.get(text);
  if (cached !== undefined) return cached;
  const lines = findHaiku(text);
  if (haikuCache.size > 200_000) haikuCache.clear();
  haikuCache.set(text, lines);
  return lines;
}

function findHaiku(text: string): string[] | null {
  const targets = [5, 7, 5];
  const lines: string[] = [];
  let line: string[] = [];
  let count = 0;
  const w = words(text);
  if (w.length === 0) return null;
  for (const word of w) {
    const s = syllables(word);
    if (s === null) return null;
    if (s > 0 && count === targets[lines.length]) {
      lines.push(line.join(' '));
      if (lines.length >= targets.length) return null;
      line = [];
      count = 0;
    }
    count += s;
    if (count > targets[lines.length]) return null;
    line.push(word);
  }
  if (lines.length !== 2 || count !== targets[2]) return null;
  return [...lines, line.join(' ')];
}
