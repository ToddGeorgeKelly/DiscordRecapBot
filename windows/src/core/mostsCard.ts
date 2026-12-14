// One Server Mosts card: the top pick shown big, and the next few runners-up. Ported from MostsPages.swift.
// The Windows port doesn't compute the Server Mosts boards yet (ServerMosts.swift), so a show made here has none;
// the card and its stat names are here so the show's Server Mosts column works as soon as it does.
import type { Entry, Leaderboard } from './types';

export type MostsStat =
  | 'mostUsedEmoji' | 'popularGames' | 'pingedGames' | 'busiestChats' | 'busiestDay' | 'busiestMonth' | 'topSites' | 'topGIFs'
  | 'topWords';

/** The stat's emoji on its show tile. */
export const MOSTS_STAT_EMOJI: Record<MostsStat, string> = {
  mostUsedEmoji: '😀',
  popularGames: '🎮',
  pingedGames: '📣',
  busiestChats: '💬',
  busiestDay: '📅',
  busiestMonth: '🗓️',
  topSites: '🔗',
  topGIFs: '🎞️',
  topWords: '📝',
};

export interface MostsCard {
  /** The stat the board is for; undefined for boards that aren't one of the main stats (like the typed/reaction halves). */
  stat?: MostsStat;
  title: string;
  blurb: string;
  top: Entry;
  runnersUp: Entry[];
}

export const MOSTS_RUNNER_UP_COUNT = 4;

/** Undefined when the board has no entries. */
export function mostsCard(board: Leaderboard, runnersUp = MOSTS_RUNNER_UP_COUNT): MostsCard | undefined {
  const top = board.entries[0];
  if (!top) return undefined;
  const stat = board.id in MOSTS_STAT_EMOJI ? (board.id as MostsStat) : undefined;
  return { stat, title: board.title, blurb: board.blurb, top, runnersUp: board.entries.slice(1, 1 + runnersUp) };
}

/** "st", "nd", "rd", or "th" after a rank. */
export function ordinalSuffix(rank: number): string {
  if (rank % 100 >= 11 && rank % 100 <= 13) return 'th';
  switch (rank % 10) {
    case 1: return 'st';
    case 2: return 'nd';
    case 3: return 'rd';
    default: return 'th';
  }
}
