// One tile on the award show's grid, and everything worked out from it. Ported from AwardShow.Tile in AwardShow.swift.
// A tile is plain data so it can cross from the main process to the host page and the stage; Swift's computed
// properties on it are the functions below.
import type { Award } from './awards';
import type { Entry } from './types';
import type { MostsCard } from './mostsCard';
import type { ScoringMode } from './scoring';
import { type RateRow, rowEntry, valueText } from './rateBoard';
import { formatValue } from './text';

export type TileState = 'notRun' | 'predicting' | 'revealed';

/** What chat guesses in a round: who wins (+1 for a right pick), or the main winner's number (3/2/1 for the closest). */
export type GuessMode = 'winner' | 'number';
export const GUESS_MODE_TITLES: Record<GuessMode, string> = { winner: 'Winner', number: 'Number' };

/** Someone on the stage by name, with their user ID for their avatar. */
export interface Person {
  id: string;
  name: string;
}

/** A correct guess: who made it and the winner they picked. */
export interface Call {
  guesser: Person;
  pick: Person;
}

/** One scorer in a number round: their guess and the points it got. */
export interface NumberScore {
  guesser: Person;
  guess: number;
  points: number;
}

export interface Tile {
  /** The award, or for a Server Mosts tile a stand-in carrying the stat's emoji, title, and blurb, so
   *  everything that labels a tile works the same for both. */
  award: Award;
  state: TileState;
  /** Everyone tied for the award most overall (the count). A pair award's entry holds both people. Empty for a
   *  Server Mosts tile, a tile scored per message only, and in Both when nobody has a count. */
  winners: Entry[];
  /** Everyone who called it, sorted by name. Empty until revealed. */
  correctGuessers: Person[];
  /** The stat's top pick and runners-up, for a Server Mosts tile. These skip voting: opening one reveals it. */
  mosts?: MostsCard;
  /** How this award is scored tonight: the show's mode for a rate-able award, Totals for every other one. */
  scoring: ScoringMode;
  /** Everyone tied for the best rate per message. Empty unless the award is scored per message (or Both) and someone
   *  has the minimum messages. */
  rateWinners: RateRow[];
  /** Each correct guess and who it picked, sorted by guesser name. In Both a guess for either winner counts. */
  correctCalls: Call[];
  /** The spotlight threshold handed this Both award's big spot to the per-message winner (see spotlight.ts). */
  perMessageLeads: boolean;
  /** What chat guesses on this round: who wins, or the main winner's number. */
  guessMode: GuessMode;
  /** A number round's points, best first then by name. Empty until revealed, and in a winner round. */
  numberScores: NumberScore[];
}

export const tileID = (tile: Tile) => tile.award.id;
export const isMosts = (tile: Tile) => tile.mosts !== undefined;

/** "✅ Sam, Jo, Al" for up to three names; past that, the first two and "+N more". */
export function guessersLine(names: string[]): string {
  if (names.length === 0) return 'Nobody saw it coming';
  const shown = names.length <= 3 ? names : [...names.slice(0, 2), `+${names.length - 2} more`];
  return '✅ ' + shown.join(', ');
}

/** "🎯 Sam 3 · Jo 2 · Al 1" for up to three scorers; past that, the first two and "+N more". */
export function numberScoresLine(scores: NumberScore[]): string {
  if (scores.length === 0) return 'Nobody guessed';
  const line = (s: NumberScore) => `${s.guesser.name} ${s.points}`;
  const shown = scores.length <= 3 ? scores.map(line) : [...scores.slice(0, 2).map(line), `+${scores.length - 2} more`];
  return '🎯 ' + shown.join(' · ');
}

/** "✅ Sam, Jo, +4 more", or in a number round "🎯 Sam 3 · Jo 2 · Al 1". */
export function tileGuessersLine(tile: Tile): string {
  return tile.guessMode === 'number' ? numberScoresLine(tile.numberScores) : guessersLine(tile.correctGuessers.map((p) => p.name));
}

/** The same people won most overall and per message. */
export function isSweep(tile: Tile): boolean {
  if (tile.winners.length === 0) return false;
  const counts = new Set(tile.winners.map((e) => e.id));
  const rates = new Set(tile.rateWinners.map((r) => r.id));
  return counts.size === rates.size && [...counts].every((id) => rates.has(id));
}

/** Different people won most overall and per message, so the tile has two winners to show. */
export const isSplit = (tile: Tile) => tile.winners.length > 0 && tile.rateWinners.length > 0 && !isSweep(tile);

/** How the stage lays out the reveal: the count winners as always; the per-message winners with their rates; two
 *  winners side by side; or the same winners both ways, shown once with both stats. */
export type RevealLayout = 'counts' | 'rates' | 'split' | 'sweep';

export function revealLayout(tile: Tile): RevealLayout {
  if (isSweep(tile)) return 'sweep';
  if (isSplit(tile)) return 'split';
  return tile.winners.length === 0 && tile.rateWinners.length > 0 ? 'rates' : 'counts';
}

/** Every winner once, the big spot's first: the count winners, then rate winners who aren't also count winners, or
 *  the other way round when the per-message winner has the spotlight. For avatars, names, and the profile backdrop. */
export function everyWinner(tile: Tile): Entry[] {
  const countIDs = new Set(tile.winners.map((e) => e.id));
  const rated = tile.rateWinners.filter((r) => !countIDs.has(r.id)).map(rowEntry);
  return tile.perMessageLeads ? [...rated, ...tile.winners] : [...tile.winners, ...rated];
}

/** The winners with the big spot: per message on a tile scored by rate only or handed the spotlight, most overall otherwise. */
export function mainWinners(tile: Tile): Entry[] {
  const layout = revealLayout(tile);
  if (layout === 'rates' || (layout === 'split' && tile.perMessageLeads)) return tile.rateWinners.map(rowEntry);
  return tile.winners;
}

/** Whether the per-message side has the big spot: a rate-only tile, or a split one handed the spotlight. */
export function rateLeads(tile: Tile): boolean {
  const layout = revealLayout(tile);
  return layout === 'rates' || (layout === 'split' && tile.perMessageLeads);
}

/** A Both award's two ways to win. */
export type Side = 'overall' | 'perMessage';

/** A two-winner tile's sides, the big spot first: per message first when it has the spotlight. */
export const sides = (tile: Tile): Side[] => (tile.perMessageLeads ? ['perMessage', 'overall'] : ['overall', 'perMessage']);

/** One side of a two-winner tile: "Σ Alice 889" or "÷ Bob 53%". */
export interface SideLine {
  side: Side;
  winners: Entry[];
  stat: string;
}

/** The grid tile's rows for two different winners, in `sides` order. Empty unless the tile is split. */
export function sideLines(tile: Tile): SideLine[] {
  const count = tile.winners[0];
  const rate = tile.rateWinners[0];
  if (!isSplit(tile) || !count || !rate) return [];
  return sides(tile).map((side) => side === 'overall'
    ? { side, winners: tile.winners, stat: formatValue(count.value) }
    : { side, winners: tile.rateWinners.map(rowEntry), stat: valueText(rate) });
}

/** "Bean (Mochi)" for each correct call, for the stage's "Called it" line. */
export const callLabels = (tile: Tile) => tile.correctCalls.map((c) => `${c.guesser.name} (${c.pick.name})`);

/** The stage's "Called it" line: who each caller picked when there are two winners, names only otherwise. */
export function stageGuessersLine(tile: Tile): string {
  return isSplit(tile) && tile.guessMode === 'winner' ? guessersLine(callLabels(tile)) : tileGuessersLine(tile);
}
