// How the show scores the rate-able awards (see rateBoard.ts). Saved per server. Ported from ScoringSettings.swift.
//
// - Totals (the default): every award goes to the biggest count, as always.
// - Per message: rate-able awards go to the best rate among people with at least `minMessages` messages.
// - Both: each rate-able award has two winners, most overall and best per message.
// Volume, rare, After Hours, and custom awards always stay counts. The max-awards cap is a separate setting.
import type { Award } from './awards';
import type { Leaderboard } from './types';
import { type Contest, contest } from './awardCap';
import { type RateBoard, rateBoardFor, rateLeaderboard } from './rateBoard';

export type ScoringMode = 'totals' | 'perMessage' | 'both';

export const SCORING_MODES: ScoringMode[] = ['totals', 'perMessage', 'both'];

export const SCORING_MODE_TITLES: Record<ScoringMode, string> = { totals: 'Totals', perMessage: 'Per message', both: 'Both' };

/** Whether rate-able awards have a most-overall winner. */
export const usesTotals = (mode: ScoringMode) => mode !== 'perMessage';
/** Whether rate-able awards have a per-message winner. */
export const usesRates = (mode: ScoringMode) => mode !== 'totals';

export const DEFAULT_SCORING_MIN_MESSAGES = 100;
export const SPOTLIGHT_RANGE = { min: 1, max: 20 };

export interface ScoringSettings {
  mode: ScoringMode;
  /** The fewest messages someone needs to be on a per-message board. Kept while Totals is picked. */
  minMessages: number;
  /** Whether per-message wins count toward the max awards per person. */
  perMessageWinsCountTowardCap: boolean;
  /** Both mode's spotlight threshold: someone who'd win more than this many awards most overall keeps the big spot
   *  only on their most deserved ones (see spotlight.ts). Null is Off. Kept while another mode is picked. */
  spotlight: number | null;
}

export const defaultScoringSettings = (): ScoringSettings => ({
  mode: 'totals', minMessages: DEFAULT_SCORING_MIN_MESSAGES, perMessageWinsCountTowardCap: true, spotlight: null,
});

export const sameScoring = (a: ScoringSettings, b: ScoringSettings) =>
  a.mode === b.mode && a.minMessages === b.minMessages && a.perMessageWinsCountTowardCap === b.perMessageWinsCountTowardCap
  && a.spotlight === b.spotlight;

/** The spotlight threshold when it has an effect: only in Both. */
export const activeSpotlight = (s: ScoringSettings) => (s.mode === 'both' ? s.spotlight : null);

/** The rate-able awards' per-message boards by award ID, when this mode uses rates. `boards` should have hidden
 *  people taken out and include Messages sent. */
export function rateBoards(s: ScoringSettings, awards: Award[], boards: Leaderboard[]): Map<string, RateBoard> {
  const result = new Map<string, RateBoard>();
  if (!usesRates(s.mode)) return result;
  for (const award of awards) {
    if (result.has(award.id)) continue;
    const board = rateBoardFor(award.id, boards, s.minMessages);
    if (board) result.set(award.id, board);
  }
  return result;
}

/** How one award is scored: this mode for a rate-able award with a per-message board, Totals for every other award. */
export const modeOf = (s: ScoringSettings, awardID: string, boards: Map<string, RateBoard>): ScoringMode =>
  boards.has(awardID) ? s.mode : 'totals';

/** The award-cap contests for these awards, in the order given: each award's count slot unless it's scored per
 *  message only, and a rate-able award's per-message slot when the mode uses rates. */
export function contests(s: ScoringSettings, awards: Award[], boards: Leaderboard[], rates: Map<string, RateBoard>): Contest[] {
  return awards.flatMap((award) => {
    const mode = modeOf(s, award.id, rates);
    const list: Contest[] = [];
    const board = boards.find((b) => b.id === award.boardID);
    if (usesTotals(mode) && board) list.push(contest(award.id, award.pick, board.entries));
    const rate = rates.get(award.id);
    if (usesRates(mode) && rate) {
      list.push(contest(award.id, 'most', rateLeaderboard(rate).entries,
        { slot: 'perMessage', countsTowardCap: s.perMessageWinsCountTowardCap }));
    }
    return list;
  });
}

// MARK: The saved file

/** Read from e.g. "both 100 cap", plus the spotlight threshold when it's on ("both 100 cap 3"). The defaults when
 *  the text is missing or unreadable. */
export function parseScoring(text: string | null): ScoringSettings {
  const settings = defaultScoringSettings();
  if (text === null) return settings;
  const parts = text.split(/\s+/).filter(Boolean);
  if (!SCORING_MODES.includes(parts[0] as ScoringMode)) return settings;
  settings.mode = parts[0] as ScoringMode;
  const minimum = wholeNumber(parts[1]);
  if (minimum !== null && minimum > 0) settings.minMessages = minimum;
  if (parts.length > 2) settings.perMessageWinsCountTowardCap = parts[2] !== 'nocap';
  const spotlight = wholeNumber(parts[3]);
  if (spotlight !== null && spotlight >= SPOTLIGHT_RANGE.min && spotlight <= SPOTLIGHT_RANGE.max) settings.spotlight = spotlight;
  return settings;
}

/** The file's text, or null for the defaults, which delete the file. */
export function serializeScoring(s: ScoringSettings): string | null {
  if (sameScoring(s, defaultScoringSettings())) return null;
  let text = `${s.mode} ${s.minMessages} ${s.perMessageWinsCountTowardCap ? 'cap' : 'nocap'}`;
  if (s.spotlight !== null) text += ` ${s.spotlight}`;
  return text;
}

/** Swift's `Int(String)`: an optional sign and digits only. */
export function wholeNumber(text: string | undefined): number | null {
  return text !== undefined && /^[+-]?\d+$/.test(text) ? Number(text) : null;
}
