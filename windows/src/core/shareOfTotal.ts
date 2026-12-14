// A winner's slice of a server-wide total, e.g. "17% of all messages" over a faint "out of 12,519".
// Ported from ShareOfTotal.swift.
//
// The rules:
// - Only boards whose values add up to something meaningful have a share: counts of messages, reactions, images, and
//   so on. Averages, rates, streaks, pairs, single messages, and Server Mosts don't.
// - Totals are summed from the boards before hidden people are taken out, so hidden people still count. Bots are
//   never on a person's board, so they never count.
// - Whole percents, rounded; anything that rounds to 0 reads "<1%".
// - The rare awards (haikus, pangrams and the like) follow the host's `RareRule`; everything else always shows.
import type { Leaderboard } from './types';
import { formatValue } from './text';

export type RareMode = 'always' | 'atLeast' | 'never';

export const RARE_MODE_TITLES: Record<RareMode, string> = {
  always: 'Always',
  atLeast: 'Only when the total is big enough',
  never: 'Never',
};

/** When the rare awards show their share. Saved per server. */
export interface RareRule {
  mode: RareMode;
  /** The smallest total that shows a share under `atLeast`. Kept while another mode is picked. */
  minimum: number;
}

export const DEFAULT_RARE_MINIMUM = 10;
export const defaultRareRule = (): RareRule => ({ mode: 'always', minimum: DEFAULT_RARE_MINIMUM });

export function allows(rule: RareRule, total: number): boolean {
  switch (rule.mode) {
    case 'always': return true;
    case 'atLeast': return total >= rule.minimum;
    case 'never': return false;
  }
}

export interface Share {
  value: number;
  total: number;
  /** What the total is of, e.g. "of all messages". */
  phrase: string;
}

/** "17%", or "<1%" for a sliver, for a runner-up's short line. */
export function percentOnlyText(share: Share): string {
  const percent = Math.round((share.value / share.total) * 100);
  return percent === 0 ? '<1%' : `${percent}%`;
}

/** "17% of all messages", or "<1% of all messages" for a sliver. */
export const percentText = (share: Share) => percentOnlyText(share) + ' ' + share.phrase;

/** "out of 12,519". */
export const outOfText = (share: Share) => 'out of ' + formatValue(share.total);

/** Boards whose totals are small by nature, so a share can look silly ("100% of all pangrams" for one pangram). */
export const RARE_BOARD_IDS: ReadonlySet<string> = new Set(['haikus', 'pangrams', 'palindromes', 'keyboardSmashes', 'nice', 'wishes', 'selfReplies']);

/** What each built-in share board's total is of. */
const PHRASES: Record<string, string> = {
  messages: 'of all messages',
  nightOwl: 'of all late-night messages',
  earlyBird: 'of all early-morning messages',
  workHours: 'of all work-hours messages',
  weekend: 'of all weekend messages',
  reactionsReceived: 'of all reactions',
  images: 'of all images',
  gifs: 'of all GIFs',
  links: 'of all links',
  allCaps: 'of all all-caps messages',
  questions: 'of all questions',
  laughs: 'of all laughs',
  emojis: 'of all emoji typed',
  pins: 'of all pins',
  repliesReceived: 'of all replies',
  mentionsGiven: 'of all @mentions',
  mentionsReceived: 'of all @mentions',
  chatKills: 'of all dead chats',
  chatRevivals: 'of all chat revivals',
  words: 'of all words',
  attachments: 'of all files & images',
  repliesSent: 'of all replies sent',
  stickers: 'of all stickers',
  exclamations: 'of all exclamations',
  oneWord: 'of all one-word messages',
  edits: 'of all edits',
  reactionsGiven: 'of all reactions given',
  selfReacts: 'of all self-reactions',
  haikus: 'of all haikus',
  pangrams: 'of all pangrams',
  palindromes: 'of all palindromes',
  keyboardSmashes: 'of all keyboard smashes',
  nice: 'of all 69s and 420s',
  wishes: 'of all 11:11 wishes',
  selfReplies: 'of all self-replies',
  nsfwMessages: 'of all NSFW messages',
  nsfwImages: 'of all NSFW images & GIFs',
  nsfwReactionsReceived: 'of all NSFW reactions',
  nsfwAfterDark: 'of all after-dark NSFW posts',
  nsfwReactionsGiven: 'of all NSFW reactions given',
  nsfwEggplant: 'of all 🍆',
  nsfwPeach: 'of all 🍑',
  nsfwSplash: 'of all 💦',
};

/** What a built-in board's total is of, or undefined when the board has no share. */
export const phraseFor = (boardID: string): string | undefined => PHRASES[boardID];

/** The parts of a House Rules award that say what its total is of. The Windows port has no custom awards yet;
 *  this is here so a custom award's board phrases the same way once it does. */
export interface CustomAwardRule {
  id: string;
  rule: 'mostWords' | 'emoji' | 'channel' | 'leastWords';
  wordList: string[];
  ruleEmoji: string;
  channelName: string;
}

/** What a custom award's total is of, or undefined for a rule that ranks by a percentage (least words). */
export function customPhrase(award: CustomAwardRule): string | undefined {
  switch (award.rule) {
    case 'mostWords':
      return award.wordList.length <= 2 ? 'of all messages saying ' + award.wordList.join(' or ') : 'of all matching messages';
    case 'emoji': return 'of all ' + award.ruleEmoji.trim();
    case 'channel': return `of all messages in #${award.channelName}`;
    case 'leastWords': return undefined;
  }
}

export class ShareOfTotal {
  rareRule: RareRule;
  /** Board ID → its total and what it's of, for boards with a share and a total above zero. */
  private totals = new Map<string, { total: number; phrase: string }>();

  /** `boards` should still have hidden people on them. `customAwards` supply the phrases for their boards. */
  constructor(boards: Leaderboard[] = [], customAwards: CustomAwardRule[] = [], rareRule: RareRule = defaultRareRule()) {
    this.rareRule = rareRule;
    const customPhrases = new Map<string, string>();
    for (const award of customAwards) {
      const phrase = customPhrase(award);
      if (phrase !== undefined && !customPhrases.has(award.id)) customPhrases.set(award.id, phrase);
    }
    for (const board of boards) {
      const phrase = phraseFor(board.id) ?? customPhrases.get(board.id);
      if (phrase === undefined) continue;
      const total = board.entries.reduce((sum, e) => sum + e.value, 0);
      if (total > 0) this.totals.set(board.id, { total, phrase });
    }
  }

  /** A copy with another rare rule, sharing the totals. */
  withRareRule(rule: RareRule): ShareOfTotal {
    const copy = Object.create(ShareOfTotal.prototype) as ShareOfTotal;
    copy.totals = this.totals;
    copy.rareRule = rule;
    return copy;
  }

  /** This value's share of its board's total, or undefined when the board has no share, the value is zero, or the
   *  board is rare and the host's rule leaves it out. */
  share(value: number, boardID: string): Share | undefined {
    const found = this.totals.get(boardID);
    if (!(value > 0) || !found) return undefined;
    if (RARE_BOARD_IDS.has(boardID) && !allows(this.rareRule, found.total)) return undefined;
    return { value, total: found.total, phrase: found.phrase };
  }
}
