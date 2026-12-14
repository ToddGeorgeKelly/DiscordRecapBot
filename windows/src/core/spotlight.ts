// Both mode's spotlight threshold (`ScoringSettings.spotlight`). Pure: fed the show's awards after the max-awards cap,
// returns the awards whose per-message winner takes the big spot on stage. Ported from Spotlight.swift.
//
// The rule:
// - Each person's big wins are the awards they win most overall (a shared win counts for each tied person).
// - Someone with more than N keeps the big spot only on N. Awards that can't swap come out of the N first; the rest
//   of the N go to their most deserved: the biggest lead over #2, scored (theirs + 2) ÷ (#2's + 2) so a tiny count
//   with nobody behind doesn't beat a big clear lead. Equal leads go to the bigger share of the server total, then grid order.
// - On their other awards the per-message winner becomes the main winner and they show second, as "Most overall".
// - An award swaps only when they're its only count winner and its per-message winner is someone else. With nobody
//   qualifying per message, a sweep, or a shared count win, nothing swaps.
// - Both winners still get the winner role and count for the prediction game; only the stage order changes.
import type { Entry } from './types';

/** One award on the grid, in grid order. */
export interface SpotlightContest {
  awardID: string;
  /** Everyone tied for most overall. */
  countWinners: Entry[];
  /** The next count below the winners, or undefined when nobody's behind them. */
  runnerUp?: number;
  /** The count winner's share of the server-wide total (0–1), 0 when the award isn't a slice of a total. */
  share: number;
  /** The people tied for best per message. Empty when nobody qualifies. */
  perMessageWinners: Set<string>;
}

/** The awards whose per-message winner takes the big spot. Undefined, null, or zero is Off. */
export function swapped(contests: SpotlightContest[], limit?: number | null): Set<string> {
  const result = new Set<string>();
  if (!limit || limit <= 0) return result;
  const bigWins = new Map<string, number[]>();
  contests.forEach((c, index) => {
    for (const person of new Set(c.countWinners.flatMap((e) => e.people))) {
      const list = bigWins.get(person) ?? [];
      list.push(index);
      bigWins.set(person, list);
    }
  });
  for (const [person, wins] of bigWins) {
    if (wins.length <= limit) continue;
    const movable = wins.filter((i) => canSwap(contests[i], person));
    const slots = Math.max(0, limit - (wins.length - movable.length));
    const ranked = [...movable].sort((a, b) => {
      const [first, second] = [contests[a], contests[b]];
      const [lead1, lead2] = [lead(first), lead(second)];
      if (lead1 !== lead2) return lead2 - lead1;
      if (first.share !== second.share) return second.share - first.share;
      return a - b;
    });
    for (const index of ranked.slice(slots)) result.add(contests[index].awardID);
  }
  return result;
}

/** Their lead over #2, smoothed: (theirs + 2) ÷ (#2's + 2). */
export function lead(c: SpotlightContest): number {
  return ((c.countWinners[0]?.value ?? 0) + 2) / ((c.runnerUp ?? 0) + 2);
}

function canSwap(c: SpotlightContest, person: string): boolean {
  return c.countWinners.length === 1 && c.countWinners[0].people.length === 1 && c.countWinners[0].people[0] === person
    && c.perMessageWinners.size > 0 && !c.perMessageWinners.has(person);
}
