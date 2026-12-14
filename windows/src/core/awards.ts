// Awards, their columns, which ones make the cut, and per-message rate boards.
// Ported from Award.swift, AwardShow.swift (columns), AwardFilter.swift, and RateBoard.swift.
import type { Entry, Leaderboard } from './types';
import { rateBoardFor, rateLeaderboard } from './rateBoard';

export type Pick = 'most' | 'least' | 'leastAllowingZero';

export interface Award {
  id: string;
  emoji: string;
  name: string;
  goesTo: string;
  boardID: string;
  pick: Pick;
  singleMessageBoardID?: string;
  /** One of the host's House Rules awards. The Windows port doesn't make these yet, so it's always unset here. */
  isCustom?: boolean;
}

const a = (id: string, emoji: string, name: string, goesTo: string, boardID: string,
  pick: Pick = 'most', singleMessageBoardID?: string): Award => ({ id, emoji, name, goesTo, boardID, pick, singleMessageBoardID });

export const MOST_LIKED_BOARD_ID = 'mostLikedMessages';
export const MENTIONS_RECEIVED_BOARD_ID = 'mentionsReceived';

export const ALL_AWARDS: Award[] = [
  a('yapper', '🗣️', 'Certified Yapper', 'Most messages sent', 'messages'),
  a('novelist', '📜', 'The Novelist', 'Longest average message', 'averageLength', 'most', 'longestMessages'),
  a('few_words', '🤐', 'Few Words Needed', 'Shortest average message', 'averageLength', 'least'),
  a('night_owl', '🦉', 'Night Owl', 'Most messages between midnight and 5 AM', 'nightOwl'),
  a('early_bird', '🐦', 'Early Bird', 'Most messages between 5 and 8 AM', 'earlyBird'),
  a('hard_at_work', '💼', 'Definitely Working Hard', 'Most messages Monday to Friday, 9 to 5', 'workHours'),
  a('weekend', '🎉', 'Weekend Warrior', 'Most Saturday and Sunday messages', 'weekend'),
  a('crowd_pleaser', '⭐', 'Crowd Pleaser', 'Most reactions received', 'reactionsReceived'),
  a('most_liked', '🫶', 'Certified Banger', 'Most-liked single message', MOST_LIKED_BOARD_ID),
  a('hit_rate', '🎯', 'All Killer No Filler', 'Most reactions per message', 'reactionsPerMessage', 'most', 'mostReactedMessages'),
  a('tough_crowd', '🦗', 'crickets', 'Fewest reactions per message', 'reactionsPerMessage', 'least'),
  a('meme_lord', '🖼️', 'Meme Lord', 'Most images posted', 'images'),
  a('gif', '📼', 'Reaction GIF Dispenser', 'Most GIFs posted', 'gifs'),
  a('links', '🔗', 'Link Dumper', 'Most links shared', 'links'),
  a('caps', '📢', 'INDOOR VOICE AWARD', 'Most all-caps messages', 'allCaps'),
  a('questions', '❓', 'Asks Too Many Questions', 'Most messages with a question mark', 'questions'),
  a('laughs', '😂', 'Easiest Audience', 'Most laughing messages', 'laughs'),
  a('emojis', '🤩', 'Emoji Enthusiast', 'Most emoji typed in messages', 'emojis'),
  a('editor', '✏️', 'Second Thoughts', 'Highest share of messages edited', 'editRate'),
  a('pins', '📌', 'Quotable', 'Most messages pinned', 'pins'),
  a('pinger', '🔔', 'Ping Machine', 'Most @mentions made', 'mentionsGiven'),
  a('most_wanted', '💌', 'Most Wanted', 'Most @mentioned', MENTIONS_RECEIVED_BOARD_ID),
  a('starter', '💬', 'Conversation Starter', 'Most replies received', 'repliesReceived'),
  a('monologue', '🎤', 'TED Talk Speaker', 'Most runs of 5+ messages in a row', 'monologues'),
  a('killer', '🔪', 'Conversation Killer', 'Chat went quiet for 4+ hours right after them', 'chatKills'),
  a('reviver', '⚡', 'Defibrillator', 'Most dead chats revived', 'chatRevivals'),
  a('streak', '🔥', 'Touch Grass? Never Heard Of It', 'Longest daily posting streak', 'streak'),
  a('tourist', '🧭', 'Server Tourist', 'Posted in the most channels', 'channelsPosted'),
  a('main_character', '🎬', 'Main Character Day', 'Most messages in a single day', 'bestDay'),
  a('ghost', '👻', 'The Ghost', 'Fewest messages (10+ to qualify)', 'messagesTenPlus', 'least'),
  a('accidental_poet', '🌸', 'Accidental Poet', 'Most messages that are secretly haikus', 'haikus'),
  a('pangram', '🔤', 'Accidental Pangram', 'Most messages that use every letter from A to Z', 'pangrams'),
  a('palindrome', '🔁', 'Accidental Palindrome', 'Most messages that read the same backward', 'palindromes'),
  a('keyboard_smash', '⌨️', 'Keyboard Smash', 'Most asdfjkl-style keyboard smashes', 'keyboardSmashes'),
  a('nice', '😏', 'Nice.', 'Most messages with a 69 or 420 in them', 'nice'),
  a('make_a_wish', '🌠', 'Make a Wish', 'Most messages sent at exactly 11:11', 'wishes'),
  a('talking_to_myself', '🪞', 'Talking to Myself', 'Most replies to their own messages', 'selfReplies'),
  a('trendsetter', '📈', 'Trendsetter', 'Started the phrase the most people copied', 'trendsetters'),
  a('emoji_trendsetter', '🪄', 'Started a Trend', 'First to use the emoji or GIF the most people copied', 'emojiTrendsetters'),
  a('duo', '💞', 'Server Couple of the Year', 'The pair who reply to and ping each other most', 'duos'),
  a('jinx', '👯', 'Jinx!', 'The pair who send the same message within 10 seconds most', 'jinxes'),
];

export const AFTER_HOURS_AWARDS: Award[] = [
  a('thirstiest', '🔥', 'Thirstiest', 'Most messages in NSFW channels', 'nsfwMessages'),
  a('down_bad', '📸', 'Down Bad Photographer', 'Most images and GIFs posted in NSFW channels', 'nsfwImages'),
  a('nsfw_crowd_pleaser', '🥵', 'Crowd Pleaser', 'Most reactions received in NSFW channels', 'nsfwReactionsReceived'),
  a('after_dark', '🌙', 'After Dark', 'Most NSFW posts between midnight and 4 AM', 'nsfwAfterDark'),
  a('no_shame', '🫣', 'No Shame', 'Highest share of their messages in NSFW channels (20+ messages)', 'nsfwShare'),
  a('silent_witness', '👀', 'Silent Witness', 'Reacts the most in NSFW channels, posts the least', 'nsfwLurker'),
  a('enabler', '🤝', 'Enabler', 'Most reactions given in NSFW channels', 'nsfwReactionsGiven'),
  a('eggplant', '🍆', 'Produce Section Regular', 'Most 🍆 typed or reacted in NSFW channels', 'nsfwEggplant'),
  a('peach', '🍑', 'Just Peachy', 'Most 🍑 typed or reacted in NSFW channels', 'nsfwPeach'),
  a('splash', '💦', 'Hydration Station', 'Most 💦 typed or reacted in NSFW channels', 'nsfwSplash'),
];

/** The winning entry, or undefined when nobody qualifies. `most` and `least` skip zeros. */
export function winner(award: Award, boards: Leaderboard[]): Entry | undefined {
  const board = boards.find((b) => b.id === award.boardID);
  if (!board) return undefined;
  const entries = board.entries;
  switch (award.pick) {
    case 'most':
      return entries[0] && entries[0].value > 0 ? entries[0] : undefined;
    case 'least':
      for (let i = entries.length - 1; i >= 0; i--) if (entries[i].value > 0) return entries[i];
      return undefined;
    case 'leastAllowingZero':
      return entries[entries.length - 1];
  }
}

// MARK: Columns

export interface Column {
  id: string;
  title: string;
  awardIDs: string[];
}

export const COLUMNS: Column[] = [
  { id: 'volumeAndTiming', title: 'Volume & Timing',
    awardIDs: ['yapper', 'novelist', 'night_owl', 'early_bird', 'hard_at_work', 'weekend', 'streak', 'main_character', 'make_a_wish'] },
  { id: 'crowdFavorites', title: 'Crowd Favorites',
    awardIDs: ['crowd_pleaser', 'most_liked', 'hit_rate', 'pins', 'most_wanted', 'starter', 'reviver', 'killer', 'monologue'] },
  { id: 'style', title: 'Style',
    awardIDs: ['meme_lord', 'gif', 'links', 'caps', 'questions', 'laughs', 'emojis', 'editor', 'pinger', 'tourist'] },
  { id: 'accidental', title: 'Accidental',
    awardIDs: ['accidental_poet', 'pangram', 'palindrome', 'keyboard_smash', 'nice', 'talking_to_myself', 'trendsetter', 'emoji_trendsetter'] },
  { id: 'pairs', title: 'Pairs', awardIDs: ['duo', 'jinx'] },
  { id: 'leastOfUs', title: 'The Least Of Us', awardIDs: ['few_words', 'tough_crowd', 'ghost'] },
  { id: 'afterHours', title: '🔞 After Hours', awardIDs: AFTER_HOURS_AWARDS.map((x) => x.id) },
];

const isPairAward = (award: Award) => award.id === 'duo' || award.id === 'jinx';

// MARK: Which awards make the cut

export type Override = 'show' | 'hide';

export interface AwardSettings {
  minimumPeople: number;
  overrides: Record<string, Override>;
}

export const defaultAwardSettings = (): AwardSettings => ({ minimumPeople: 1, overrides: {} });

export type Visibility =
  | { kind: 'shown' }
  | { kind: 'cutTooFewPeople'; count: number }
  | { kind: 'cutNoData' }
  | { kind: 'hiddenByHost' };

export function peopleCount(award: Award, boards: Leaderboard[]): number {
  const board = boards.find((b) => b.id === award.boardID);
  if (!board) return 0;
  return award.pick === 'leastAllowingZero' ? board.entries.length : board.entries.filter((e) => e.value > 0).length;
}

export function visibility(award: Award, boards: Leaderboard[], settings: AwardSettings): Visibility {
  const override = settings.overrides[award.id];
  if (override === 'hide') return { kind: 'hiddenByHost' };
  const count = peopleCount(award, boards);
  if (count === 0) return { kind: 'cutNoData' };
  if (override === 'show' || count >= settings.minimumPeople) return { kind: 'shown' };
  return { kind: 'cutTooFewPeople', count };
}

export function noun(award: Award, count: number): string {
  return isPairAward(award) ? (count === 1 ? 'pair' : 'pairs') : count === 1 ? 'person' : 'people';
}

export function statusText(v: Visibility, award: Award): string {
  switch (v.kind) {
    case 'shown': return 'Shown';
    case 'cutTooFewPeople': return `Cut: only ${v.count} ${noun(award, v.count)}`;
    case 'cutNoData': return 'Cut: no data';
    case 'hiddenByHost': return 'Hidden by you';
  }
}

// MARK: Per-message rates

export const DEFAULT_MIN_MESSAGES = 100;

/** A rate-able award's per-message board as a plain leaderboard, value = the rate, detail = "412 of 777". */
export function rateBoard(awardID: string, boards: Leaderboard[], minMessages: number): Leaderboard | undefined {
  const board = rateBoardFor(awardID, boards, minMessages);
  return board && rateLeaderboard(board);
}

// MARK: CSV

function csvNumber(value: number): string {
  if (Number.isInteger(value)) return String(value);
  const r = Math.round(value * 100) / 100;
  return Number.isInteger(r) ? r.toFixed(1) : String(r);
}

function csvEscape(field: string): string {
  if (!/[",\r\n]/.test(field)) return field;
  return '"' + field.replace(/"/g, '""') + '"';
}

/** Every leaderboard as one spreadsheet-friendly CSV, with each rate-able award's per-message board after its count board. */
export function csv(boards: Leaderboard[], awards: Award[] = [], minMessages = DEFAULT_MIN_MESSAGES): string {
  const lines = ['Leaderboard,Rank,Name,Value,Detail'];
  const add = (board: Leaderboard) => {
    board.entries.forEach((e, i) => {
      lines.push([board.title, String(i + 1), e.label, csvNumber(e.value), e.detail ?? ''].map(csvEscape).join(','));
    });
  };
  for (const board of boards) {
    add(board);
    for (const award of awards) {
      if (award.boardID !== board.id) continue;
      const rates = rateBoard(award.id, boards, minMessages);
      if (rates) add({ ...rates, title: `${award.name} per message` });
    }
  }
  return lines.join('\n') + '\n';
}
