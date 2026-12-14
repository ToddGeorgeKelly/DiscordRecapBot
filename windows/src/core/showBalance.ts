// How evenly a show would hand out its awards, from a dry run of the show under some settings, and the smallest
// settings change that spreads a lopsided one out. Pure; the Settings pane shows it as a suggestion banner.
// Ported from ShowBalance.swift.
//
// The rules:
// - A person's big wins are the awards where they have the big spot on stage (`mainWinners`); their roles are every
//   award they win, per message included. Server Mosts tiles aren't awards.
// - With A awards and T = max(3, round(A × 10%)), the show is lopsided when anyone has more than T big wins or the
//   top two together have more than A ÷ 3.
// - The suggestion: switch to Both, then the largest spotlight from T − 1 down to 1 that clears it (Both with the
//   spotlight Off first, as the smallest change). Then, only if someone's roles still pass T, the largest max awards
//   per person ≤ T that brings everyone's roles to T or under. If nothing clears it, the best spotlight found.
import type { AwardShow } from './awardShow';
import type { ScoringSettings } from './scoring';
import { isMosts, mainWinners } from './showTile';
import { compareTuples } from './text';

export interface BalancePerson {
  id: string;
  name: string;
  /** Awards where they have the big spot. */
  bigWins: number;
  /** Every award they win, either way. */
  roles: number;
}

export class ShowBalance {
  /** Most big wins first, then most roles, then by name. */
  readonly people: BalancePerson[];

  /** `awards` is the awards on the grid, Server Mosts left out. */
  constructor(readonly awards: number, people: BalancePerson[]) {
    this.people = [...people].sort((a, b) => compareTuples([-a.bigWins, -a.roles, a.name], [-b.bigWins, -b.roles, b.name]));
  }

  /** The dry run: who'd have the big spot and who'd get a role on each award in this show. */
  static of(show: AwardShow): ShowBalance {
    const tiles = show.tiles.flatMap((c) => c.tiles).filter((t) => !isMosts(t));
    const big = new Map<string, number>();
    const roles = new Map<string, number>();
    for (const tile of tiles) {
      for (const person of new Set(mainWinners(tile).flatMap((e) => e.people))) big.set(person, (big.get(person) ?? 0) + 1);
      for (const person of show.roleWinners(tile)) roles.set(person, (roles.get(person) ?? 0) + 1);
    }
    const ids = new Set([...big.keys(), ...roles.keys()]);
    return new ShowBalance(tiles.length, [...ids].map((id) => ({ id, name: show.name(id), bigWins: big.get(id) ?? 0, roles: roles.get(id) ?? 0 })));
  }

  static threshold(awards: number): number { return Math.max(3, Math.round(awards * 0.1)); }

  get threshold() { return ShowBalance.threshold(this.awards); }

  get isLopsided(): boolean {
    const top = this.people.slice(0, 2).map((p) => p.bigWins);
    return (top[0] ?? 0) > this.threshold || top.reduce((a, b) => a + b, 0) > this.awards / 3;
  }

  /** How many people have at least one big spot. */
  get bigSpotPeople() { return this.people.filter((p) => p.bigWins > 0).length; }

  get mostRoles() { return Math.max(0, ...this.people.map((p) => p.roles)); }

  /** "Mochi would win 14 of 42 awards.", or both names when it's the top two together. */
  get lopsidedLine() { return this.people.length === 0 ? '' : `${this.whoWouldWin} of ${this.awards} awards.`; }

  /** "Mochi would win 14", or "Mochi and Bean would win 20" when it's the top two together. */
  get whoWouldWin(): string {
    const top = this.people[0];
    if (!top) return '';
    if (top.bigWins <= this.threshold && this.people.length > 1) {
      const second = this.people[1];
      return `${top.name} and ${second.name} would win ${top.bigWins + second.bigWins}`;
    }
    return `${top.name} would win ${top.bigWins}`;
  }
}

// MARK: The suggestion

export interface Suggestion {
  scoring: ScoringSettings;
  maxAwards: number | null;
  /** The current settings' dry run. */
  before: ShowBalance;
  /** The suggested settings' dry run. */
  after: ShowBalance;
  /** Whether `after` is no longer lopsided. */
  clears: boolean;
  /** Whether the max awards is part of the suggestion (it changes it). */
  suggestsMax: boolean;
}

export const suggestionHeadline = (s: Suggestion) => s.before.lopsidedLine;

/** "Suggested: Both · Spotlight 3 · Max 5 → 27 people get a big spot (was 15)". */
export function suggestionSummary(s: Suggestion): string {
  const parts = ['Both'];
  if (s.scoring.spotlight !== null) parts.push(`Spotlight ${s.scoring.spotlight}`);
  if (s.suggestsMax && s.maxAwards !== null) parts.push(`Max ${s.maxAwards}`);
  const count = s.after.bigSpotPeople;
  let text = `Suggested: ${parts.join(' · ')} → ${count} ${count === 1 ? 'person gets' : 'people get'} a big spot (was ${s.before.bigSpotPeople})`;
  if (!s.clears) text += ` (still lopsided: ${s.after.whoWouldWin})`;
  return text;
}

/** The smallest change that spreads out a lopsided show, or undefined when the current settings are fine.
 *  `dryRun` builds the show under some scoring and max awards per person and returns its balance. */
export function suggestion(scoring: ScoringSettings, maxAwards: number | null,
  dryRun: (scoring: ScoringSettings, maxAwards: number | null) => ShowBalance): Suggestion | undefined {
  const before = dryRun(scoring, maxAwards);
  if (!before.isLopsided) return undefined;
  const threshold = before.threshold;
  const both: ScoringSettings = { ...scoring, mode: 'both' };
  let best: { scoring: ScoringSettings; balance: ShowBalance } | undefined;
  const spotlights: (number | null)[] = [null];
  for (let s = threshold - 1; s >= 1; s--) spotlights.push(s);
  for (const spotlight of spotlights) {
    const candidate: ScoringSettings = { ...both, spotlight };
    const balance = dryRun(candidate, maxAwards);
    if (!balance.isLopsided) {
      best = { scoring: candidate, balance };
      break;
    }
    if (!best || isBetter(balance, best.balance)) best = { scoring: candidate, balance };
  }
  if (!best) return undefined;
  let { scoring: chosen, balance: after } = best;
  let max = maxAwards;
  if (after.mostRoles > threshold) {
    for (let limit = threshold; limit >= 1; limit--) {
      const capped = dryRun(chosen, limit);
      if (capped.mostRoles <= threshold) {
        max = limit;
        after = capped;
        break;
      }
    }
  }
  return { scoring: chosen, maxAwards: max, before, after, clears: !after.isLopsided, suggestsMax: max !== maxAwards };
}

/** Fewer big wins at the top, then more people with a big spot. */
function isBetter(a: ShowBalance, b: ShowBalance): boolean {
  const [topA, topB] = [a.people[0]?.bigWins ?? 0, b.people[0]?.bigWins ?? 0];
  return topA !== topB ? topA < topB : a.bigSpotPeople > b.bigSpotPeople;
}
