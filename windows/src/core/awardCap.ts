// The host's "max awards per person" for the show. Pure: fed the show's awards, returns who wins each one.
// Ported from AwardCap.swift.
//
// The rule:
// - Only awards in the show count (cut and hidden awards aren't passed in). Custom awards count like any other.
// - A shared win counts toward each tied person. A pair win counts toward both people in the pair.
// - Someone who would win more than the limit keeps the awards they lead most clearly. The lead is relative to the next
//   eligible person: (winner − next) / winner for "most" awards, (next − winner) / next for "least" awards.
//   A tie is no lead at all; an outright win with nobody behind is the biggest lead. Equal leads go to the award earlier in the grid.
//   A pair award their partner already kept comes before any lead, so capping one person doesn't take it from the other.
// - Their other awards pass to the next eligible person, as if the capped person weren't on that board, so they're not
//   the winner or a runner-up there. That can push the next person over the limit too, so the rule repeats until nobody
//   is over: each round caps one person (whoever wins the most, then whoever's first win comes earliest in the grid, then by ID)
//   and recomputes every award.
// - An award where everyone with data is capped out has no winner and is cut from the show.
// - Scoring mode Both gives a rate-able award two slots, most overall and per message, each its own contest. Winning
//   both slots of one award (a sweep) is one award toward the limit, and a capped person who keeps an award keeps
//   both its slots. Per-message slots can be left out of the limit (`countsTowardCap` false): they never count toward
//   anyone's total and nobody is capped out of them.
import type { Pick } from './awards';
import type { Entry } from './types';
import { compareTuples } from './text';

/** Which of an award's winners a contest picks: most overall (every award has this one in Totals), or best per
 *  message (rate-able awards in the Per message and Both modes). */
export type Slot = 'count' | 'perMessage';

/** The outcome key for an award's slot: the award ID for the count slot, "<awardID>.perMessage" for the rate slot. */
export const capKey = (awardID: string, slot: Slot) => (slot === 'count' ? awardID : awardID + '.perMessage');

/** One award slot in the show, in grid order. */
export interface Contest {
  awardID: string;
  slot: Slot;
  pick: Pick;
  /** The slot's board, highest first: the count board, or a rate board's leaderboard. */
  entries: Entry[];
  /** Whether a win here counts toward the limit. Only per-message slots can be left out. */
  countsTowardCap: boolean;
}

export function contest(awardID: string, pick: Pick, entries: Entry[],
  { slot = 'count', countsTowardCap = true }: { slot?: Slot; countsTowardCap?: boolean } = {}): Contest {
  return { awardID, slot, pick, entries, countsTowardCap };
}

/** Someone the limit kicked in for: kept `kept` of the `wouldWin` awards they were winning when capped. */
export interface Capped {
  id: string;
  kept: number;
  wouldWin: number;
}

export interface CapOutcome {
  /** Slot key (see `capKey`) → everyone tied for it. Slots nobody can win are missing. */
  winners: Map<string, Entry[]>;
  /** Slot key → capped people left out of it. Only slots someone was left out of. */
  leftOut: Map<string, Set<string>>;
  /** In the order they were capped. */
  capped: Capped[];
}

export const winnersOf = (o: CapOutcome, awardID: string, slot: Slot) => o.winners.get(capKey(awardID, slot)) ?? [];
export const leftOutOf = (o: CapOutcome, awardID: string, slot: Slot) => o.leftOut.get(capKey(awardID, slot)) ?? new Set<string>();

interface Result {
  awardID: string;
  key: string;
  /** Whether a win here counts toward the limit. */
  counts: boolean;
  winners: Entry[];
  lead: number;
  leftOut: Set<string>;
}

/** Who wins each award with at most `limit` awards per person. Undefined, null, or zero means no limit. */
export function applyCap(contests: Contest[], limit?: number | null): CapOutcome {
  // Capped person → the award IDs they keep. They're left out of every other award's counted slots.
  const keeps = new Map<string, Set<string>>();
  // Capped people in order, with how many awards they were winning when capped.
  const capped: { id: string; wouldWin: number }[] = [];
  for (;;) {
    const results = contests.map((c) => result(c, keeps));
    const person = limit && limit > 0 ? overTheLimit(results, limit, new Set(keeps.keys())) : undefined;
    if (!limit || limit <= 0 || person === undefined) return outcome(results, capped);
    // A pair award a partner capped earlier chose to keep. Dropping it would take it away from them too.
    const partnerKept = (r: Result) => r.winners.some((entry) =>
      entry.people.includes(person) && entry.people.some((p) => p !== person && keeps.get(p)?.has(r.awardID) === true));
    // The awards they win in counted slots, in grid order, each with its best slot's standing.
    const won: { awardID: string; partnerKept: boolean; lead: number }[] = [];
    for (const r of results) {
      if (!r.counts || !r.winners.some((e) => e.people.includes(person))) continue;
      const existing = won.find((w) => w.awardID === r.awardID);
      if (existing) {
        existing.partnerKept = existing.partnerKept || partnerKept(r);
        existing.lead = Math.max(existing.lead, r.lead);
      } else {
        won.push({ awardID: r.awardID, partnerKept: partnerKept(r), lead: r.lead });
      }
    }
    // Partners' kept pairs first, then biggest lead; equal leads keep grid order (Array.sort is stable).
    const kept = [...won].sort((x, y) => compareTuples([y.partnerKept ? 1 : 0, y.lead], [x.partnerKept ? 1 : 0, x.lead])).slice(0, limit);
    keeps.set(person, new Set(kept.map((k) => k.awardID)));
    capped.push({ id: person, wouldWin: won.length });
  }
}

/** The slot's winners among people not capped out of it, and how clearly they lead. */
function result(c: Contest, keeps: Map<string, Set<string>>): Result {
  const out = new Set<string>();
  if (c.countsTowardCap) for (const [id, kept] of keeps) if (!kept.has(c.awardID)) out.add(id);
  const leftOut = new Set(c.entries.flatMap((e) => e.people).filter((p) => out.has(p)));
  const eligible = c.entries.filter((e) => !e.people.some((p) => out.has(p)));
  // Best first, as `winner` picks: "least" counts up from the bottom, skipping zeros unless zero can win.
  const ordered = c.pick === 'most' ? eligible.filter((e) => e.value > 0)
    : c.pick === 'least' ? [...eligible].reverse().filter((e) => e.value > 0)
    : [...eligible].reverse();
  const top = ordered[0];
  const key = capKey(c.awardID, c.slot);
  if (!top) return { awardID: c.awardID, key, counts: c.countsTowardCap, winners: [], lead: 0, leftOut };
  // In board order, as the sidebar lists a tie.
  const winners = eligible.filter((e) => e.value === top.value);
  let lead: number;
  if (winners.length > 1) {
    lead = 0;
  } else if (ordered[1]) {
    const next = ordered[1];
    const [best, behind] = c.pick === 'most' ? [top.value, next.value] : [next.value, top.value];
    lead = best === 0 ? 0 : (best - behind) / best;
  } else {
    lead = Infinity;
  }
  return { awardID: c.awardID, key, counts: c.countsTowardCap, winners, lead, leftOut };
}

/** The next person to cap: whoever's over the limit with the most wins, then the earliest first win, then by ID.
 *  Wins are awards, not slots: a sweep is one. */
function overTheLimit(results: Result[], limit: number, alreadyCapped: Set<string>): string | undefined {
  const wins = new Map<string, { awards: Set<string>; first: number }>();
  results.forEach((r, index) => {
    if (!r.counts) return;
    for (const person of new Set(r.winners.flatMap((e) => e.people))) {
      if (alreadyCapped.has(person)) continue;
      let w = wins.get(person);
      if (!w) { w = { awards: new Set(), first: index }; wins.set(person, w); }
      w.awards.add(r.awardID);
    }
  });
  let best: { id: string; count: number; first: number } | undefined;
  for (const [id, w] of wins) {
    if (w.awards.size <= limit) continue;
    const candidate = { id, count: w.awards.size, first: w.first };
    if (!best || compareTuples([-candidate.count, candidate.first, candidate.id], [-best.count, best.first, best.id]) < 0) best = candidate;
  }
  return best?.id;
}

/** `kept` counts what each capped person really ends up with: a pair award can still be lost when their partner
 *  had more kept pairs than the limit allows. */
function outcome(results: Result[], capped: { id: string; wouldWin: number }[]): CapOutcome {
  const o: CapOutcome = { winners: new Map(), leftOut: new Map(), capped: [] };
  o.capped = capped.map((person) => {
    const kept = new Set(results.filter((r) => r.counts && r.winners.some((e) => e.people.includes(person.id))).map((r) => r.awardID));
    return { id: person.id, kept: kept.size, wouldWin: person.wouldWin };
  });
  for (const r of results) {
    if (r.winners.length > 0) o.winners.set(r.key, r.winners);
    if (r.leftOut.size > 0) o.leftOut.set(r.key, r.leftOut);
  }
  return o;
}
