// A rate-able award's per-message board, for the Per message and Both scoring modes (see scoring.ts).
// Ported from RateBoard.swift.
//
// The rules:
// - Only the awards in `SPECS` are rate-able: style and timing awards where a bigger count mostly means more messages.
//   Volume (Yapper, Crowd Pleaser), rare "accidental", After Hours, and custom awards are never rates.
// - Rate = their count ÷ their messages (the Messages sent board, so the same messages Yapper counts).
// - Counts that can pile up in one message (images, emoji, @mentions) use "messages with at least one", so the rate
//   is a true share of their messages and never passes 100%. Mentions and replies *received* can, so they read
//   "1.4 replies per message" instead of a percent.
// - Only people with at least `minMessages` messages are on the board; someone who qualifies but never did it is on at 0.
// - Ranked like count boards: highest first, equal rates alphabetical. Pass boards that already have hidden people
//   taken out, as count boards do, and they're left out here too.
import type { Entry, Leaderboard } from './types';
import { standardCompare } from './text';

/** "53%" of their messages, or "1.4" received per message. */
export type RateDisplay = 'percentOfMessages' | 'perMessage';

/** What a per-message rate counts, e.g. ("reply", "replies"). Unused for percents. */
export interface RateUnit {
  one: string;
  many: string;
}

export interface RateRow {
  id: string;
  label: string;
  people: string[];
  rate: number;
  numerator: number;
  /** Their messages. */
  denominator: number;
  display: RateDisplay;
  unit: RateUnit;
}

export interface RateBoard {
  awardID: string;
  /** The count board the numerators come from. */
  boardID: string;
  display: RateDisplay;
  minMessages: number;
  /** Best rate first. */
  rows: RateRow[];
}

interface Spec {
  boardID: string;
  display?: RateDisplay;
  unit?: RateUnit;
}

/** Every rate-able award by ID, with where its numerator comes from. The one list of rate-able awards. */
const SPECS: Record<string, Spec> = {
  night_owl: { boardID: 'nightOwl' },
  early_bird: { boardID: 'earlyBird' },
  hard_at_work: { boardID: 'workHours' },
  weekend: { boardID: 'weekend' },
  meme_lord: { boardID: 'imageMessages' },
  gif: { boardID: 'gifs' },
  links: { boardID: 'links' },
  caps: { boardID: 'allCaps' },
  questions: { boardID: 'questions' },
  laughs: { boardID: 'laughs' },
  emojis: { boardID: 'emojiMessages' },
  pinger: { boardID: 'mentionMessages' },
  pins: { boardID: 'pins' },
  most_wanted: { boardID: 'mentionsReceived', display: 'perMessage', unit: { one: '@mention', many: '@mentions' } },
  starter: { boardID: 'repliesReceived', display: 'perMessage', unit: { one: 'reply', many: 'replies' } },
};

const MESSAGE_UNIT: RateUnit = { one: 'message', many: 'messages' };

export const RATEABLE_AWARD_IDS: ReadonlySet<string> = new Set(Object.keys(SPECS));

export const isRateable = (awardID: string) => SPECS[awardID] !== undefined;

/** The count board a rate-able award's numerator comes from, or undefined for an award that isn't rate-able. */
export const numeratorBoardID = (awardID: string) => SPECS[awardID]?.boardID;

const count = (n: number) => n.toLocaleString('en-US');

/** The big number: "53%" ("<1%" for a sliver), or "1.4". */
export function valueText(row: RateRow): string {
  if (row.display === 'perMessage') {
    return row.rate.toLocaleString('en-US', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  }
  const percent = Math.round(row.rate * 100);
  return percent === 0 && row.numerator > 0 ? '<1%' : `${percent}%`;
}

/** Under the big number: "of their messages" or "replies per message". */
export function captionText(row: RateRow): string {
  return row.display === 'percentOfMessages' ? 'of their messages' : `${row.unit.many} per message`;
}

/** The faint raw line: "412 of 777" or "1,088 replies on 777 messages". */
export function detailText(row: RateRow): string {
  if (row.display === 'percentOfMessages') return `${count(row.numerator)} of ${count(row.denominator)}`;
  return `${count(row.numerator)} ${row.numerator === 1 ? row.unit.one : row.unit.many} on `
    + `${count(row.denominator)} ${row.denominator === 1 ? 'message' : 'messages'}`;
}

/** A runner-up's line: "41% · 230 of 561", or "1.2 per message". */
export function runnerUpText(row: RateRow): string {
  return row.display === 'percentOfMessages' ? `${valueText(row)} · ${detailText(row)}` : `${valueText(row)} per message`;
}

/** The row as a plain leaderboard entry: value = the rate, detail = the raw line. */
export function rowEntry(row: RateRow): Entry {
  return { id: row.id, label: row.label, value: row.rate, detail: detailText(row), people: row.people };
}

/** The rate-able award's per-message board, or undefined when the award isn't rate-able or there's no Messages sent board. */
export function rateBoardFor(awardID: string, boards: Leaderboard[], minMessages: number): RateBoard | undefined {
  const spec = SPECS[awardID];
  const messages = boards.find((b) => b.id === 'messages');
  if (!spec || !messages) return undefined;
  const display = spec.display ?? 'percentOfMessages';
  const unit = spec.unit ?? MESSAGE_UNIT;
  const counts = new Map((boards.find((b) => b.id === spec.boardID)?.entries ?? []).map((e) => [e.id, e.value]));
  const rows: RateRow[] = [];
  for (const entry of messages.entries) {
    if (entry.value < Math.max(minMessages, 1)) continue;
    const numerator = Math.trunc(counts.get(entry.id) ?? 0);
    const denominator = Math.trunc(entry.value);
    rows.push({ id: entry.id, label: entry.label, people: entry.people, rate: numerator / denominator, numerator, denominator, display, unit });
  }
  rows.sort((x, y) => (x.rate !== y.rate ? y.rate - x.rate : standardCompare(x.label, y.label)));
  return { awardID, boardID: spec.boardID, display, minMessages, rows };
}

/** The board as a plain leaderboard (value = the rate, detail = the raw line), for `winner`-style picks and the
 *  award cap. Its ID is the count board's plus ".perMessage". */
export function rateLeaderboard(board: RateBoard): Leaderboard {
  return {
    id: board.boardID + '.perMessage', title: 'Per message', blurb: `Min. ${board.minMessages} messages.`, category: 'Style',
    entries: board.rows.map(rowEntry),
  };
}
