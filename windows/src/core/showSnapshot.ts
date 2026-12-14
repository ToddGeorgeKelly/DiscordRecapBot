// A running show as plain data for the host page and the stage window. The show itself lives in the results worker;
// the windows only draw this and send actions back, so the host page and the stage never disagree.
// Windows only: the Mac app's views read `ShowSession` directly. Everything here is worked out by the same model
// calls the Mac views make (runnersUp, share, example…), just ahead of time.
import type { Entry, Haiku } from './types';
import type { LikedMessage, Example } from './likes';
import {
  type Chart, type GridColumn, type Score, type Tally, chartMaxValue, columnOf, gridColumnTitle, newestVotesIn,
} from './awardShow';
import type { ShowSession } from './showSession';
import {
  type GuessMode, type NumberScore, type Person, type RevealLayout, type Side, type SideLine, type Tile, type TileState,
  everyWinner, isSplit, isSweep, revealLayout, sideLines, sides, stageGuessersLine, tileGuessersLine,
} from './showTile';
import { type RateRow, captionText, detailText, rowEntry, runnerUpText, valueText } from './rateBoard';
import { type Share, outOfText, percentOnlyText, percentText } from './shareOfTotal';
import { numberAnswer } from './numberRound';
import { type MusicSection, sectionFor } from './showMusic';
import { formatValue } from './text';

/** A per-message row with its texts: "53%", "of their messages", "412 of 777", and the runner-up line. */
export interface RateView {
  entry: Entry;
  valueText: string;
  captionText: string;
  detailText: string;
  runnerUpText: string;
}

export interface ShareView {
  percentText: string;
  percentOnlyText: string;
  outOfText: string;
}

/** A grid tile, with what the grid and the host's award list show for it. */
export interface TileView {
  id: string;
  emoji: string;
  name: string;
  goesTo: string;
  state: TileState;
  /** The award's column, for its color on stage. */
  column: string;
  layout: RevealLayout;
  winners: Entry[];
  rateWinners: RateView[];
  everyWinner: Entry[];
  sideLines: SideLine[];
  /** Big spot first. */
  sides: Side[];
  perMessageLeads: boolean;
  correctGuessers: Person[];
  guessersLine: string;
  stageGuessersLine: string;
  guessMode: GuessMode;
  numberScores: NumberScore[];
  numberAnswer?: { question: string; text: string };
}

export interface ColumnView {
  /** The award column's ID, or "serverMosts" / "other". */
  key: string;
  title: string;
  tiles: TileView[];
}

/** A winner or runner-up on the one-sided reveal, with everything shown beside them. */
export interface RevealRowView {
  entry: Entry;
  rate?: RateView;
  share?: ShareView;
  example?: Example;
  liked?: LikedMessage;
}

/** Under a winner: a big number, a line under it, their share of the total, and a faint raw line. */
export interface StatView {
  big: string;
  caption?: string;
  share?: string;
  faint?: string;
}

/** The award on screen, worked out for its reveal. */
export interface AwardView {
  tile: TileView;
  scoringLabel?: string;
  soloWinners: RevealRowView[];
  soloRunnersUp: RevealRowView[];
  /** Most Wanted's "pinged most by", for a lone winner. */
  mentioners: Entry[];
  /** Both sides' stats and their two runners-up each, for a two-sided reveal. */
  countStat?: StatView;
  rateStat?: StatView;
  countSideRunnersUp: { entry: Entry; text: string }[];
  rateSideRunnersUp: { entry: Entry; text: string }[];
  likeCountLabels: Record<string, string>;
  chart?: Chart & { maxValue: number };
}

export interface VotingView {
  predicting: string | null;
  isVotingOpen: boolean;
  isVotingStopped: boolean;
  isVotingRestarted: boolean;
  canChangeGuessMode: boolean;
  guessMode: GuessMode;
  tally?: Tally;
  /** The newest voters, oldest of them first, and how many earlier ones don't fit. */
  votesIn: { shown: Person[]; earlier: number; total: number };
  numberGuessCount: number;
  votes: { voter: Person; pick: Person }[];
  numberGuesses: { voter: Person; guess: string }[];
  /** Everyone who can be typed in as a voter: id and first name. */
  voters: { id: string; name: string }[];
}

export interface HaikuView extends Haiku {
  /** Its place in the finale, from 1, or null when it's not picked. */
  order: number | null;
}

export interface ShowSnapshot {
  guildID: string;
  status: string;
  progress: string;
  screen: ShowSession['screen'];
  standingBy: boolean;
  /** True while a reveal waits on its last read of the vote channel. */
  isRevealing: boolean;
  musicSection: MusicSection;
  columns: ColumnView[];
  award?: AwardView;
  isShowingChart: boolean;
  canShowChart: boolean;
  voting: VotingView;
  haikus: HaikuView[];
  finaleCount: number;
  currentHaiku?: { haiku: Haiku; number: number };
  isWrapScreen: boolean;
  isLastSlide: boolean;
  finalePlan: string;
  scoreboard: Score[];
  maxAwardsPerPerson: number | null;
  cappedPeople: string[];
  /** The vote reader's status line, when one is running. */
  chatVotes?: { text: string; isProblem: boolean; note?: string };
}

/** The most voters the stage lists by name. */
const VOTES_IN_LIMIT = 24;

export function rateView(row: RateRow): RateView {
  return { entry: rowEntry(row), valueText: valueText(row), captionText: captionText(row), detailText: detailText(row), runnerUpText: runnerUpText(row) };
}

const shareView = (share: Share | undefined): ShareView | undefined =>
  share && { percentText: percentText(share), percentOnlyText: percentOnlyText(share), outOfText: outOfText(share) };

const columnKey = (column: GridColumn) => (column.kind === 'award' ? column.column : column.kind);

export function tileView(tile: Tile): TileView {
  const answer = numberAnswer(tile);
  return {
    id: tile.award.id, emoji: tile.award.emoji, name: tile.award.name, goesTo: tile.award.goesTo, state: tile.state,
    column: columnOf(tile.award) ?? 'other', layout: revealLayout(tile), winners: tile.winners,
    rateWinners: tile.rateWinners.map(rateView), everyWinner: everyWinner(tile), sideLines: sideLines(tile),
    sides: sides(tile), perMessageLeads: tile.perMessageLeads, correctGuessers: tile.correctGuessers,
    guessersLine: tileGuessersLine(tile), stageGuessersLine: stageGuessersLine(tile), guessMode: tile.guessMode,
    numberScores: tile.numberScores, numberAnswer: answer && { question: answer.question, text: answer.text },
  };
}

function awardView(session: ShowSession, tile: Tile): AwardView {
  const show = session.show;
  const id = tile.award.id;
  const layout = revealLayout(tile);
  const twoSided = layout === 'split' || layout === 'sweep';
  const row = (entry: Entry, rate?: RateRow): RevealRowView => ({
    entry, rate: rate && rateView(rate), share: shareView(show.share(entry, tile)), liked: show.likedMessage(entry, tile),
  });
  const soloWinners = layout === 'rates' ? tile.rateWinners.map((r) => row(rowEntry(r), r)) : tile.winners.map((e) => row(e));
  // A message award quotes one of the winner's matches; there's only room when one or two win, on a one-sided reveal.
  if (!twoSided && soloWinners.length <= 2) {
    for (const w of soloWinners) w.example = show.example(w.entry, tile);
  }
  const soloRunnersUp = layout === 'rates'
    ? show.rateRunnersUp(id).map((r) => row(rowEntry(r), r))
    : show.runnersUp(id).map((e) => row(e));
  const countText = (e: Entry) => {
    const share = show.share(e, tile);
    return formatValue(e.value) + (share ? ` · ${percentOnlyText(share)}` : '');
  };
  const count = tile.winners[0];
  const countShare = count && show.share(count, tile);
  const rate = tile.rateWinners[0];
  const liked = [...soloWinners, ...soloRunnersUp].map((r) => r.liked).filter((m): m is LikedMessage => !!m);
  const chart = session.currentChart;
  return {
    tile: tileView(tile),
    scoringLabel: show.scoringLabel(tile),
    soloWinners,
    soloRunnersUp,
    mentioners: soloWinners.length === 1 ? show.topMentioners(soloWinners[0].entry, tile) : [],
    countStat: count && {
      big: formatValue(count.value), caption: countShare ? undefined : count.detail,
      share: countShare && percentText(countShare), faint: countShare && outOfText(countShare),
    },
    rateStat: rate && { big: valueText(rate), caption: captionText(rate), faint: detailText(rate) },
    countSideRunnersUp: show.runnersUp(id).slice(0, 2).map((e) => ({ entry: e, text: countText(e) })),
    rateSideRunnersUp: show.rateRunnersUp(id, 2).map((r) => ({ entry: rowEntry(r), text: runnerUpText(r) })),
    likeCountLabels: Object.fromEntries(liked.map((m) => [m.id, show.likeCountLabel(m.likes)])),
    chart: chart && { ...chart, maxValue: chartMaxValue(chart) },
  };
}

function votingView(session: ShowSession): VotingView {
  const show = session.show;
  const person = (id: string): Person => ({ id, name: show.name(id) });
  const byName = <T extends { voter: Person }>(list: T[]) => list.sort((a, b) => a.voter.name.localeCompare(b.voter.name));
  const voters = show.votesIn;
  return {
    predicting: show.predicting,
    isVotingOpen: show.isVotingOpen,
    isVotingStopped: show.isVotingStopped,
    isVotingRestarted: show.isVotingRestarted,
    canChangeGuessMode: show.canChangeGuessMode,
    guessMode: show.guessMode,
    tally: show.tally,
    votesIn: { ...newestVotesIn(voters, VOTES_IN_LIMIT), total: voters.length },
    numberGuessCount: show.numberGuesses.size,
    votes: byName([...show.votes].map(([voter, pick]) => ({ voter: person(voter), pick: person(pick) }))),
    numberGuesses: byName([...show.numberGuesses].map(([voter, guess]) => ({ voter: person(voter), guess: formatValue(guess) }))),
    voters: show.voters.map((c) => ({ id: c.id, name: c.names[0] ?? c.id })),
  };
}

/** Everything the windows draw for one server's running show. */
export function showSnapshot(guildID: string, session: ShowSession, standingBy: boolean, isRevealing: boolean,
  chatVotes?: ShowSnapshot['chatVotes']): ShowSnapshot {
  const show = session.show;
  const tile = session.currentTile;
  const finale = session.finaleHaikus;
  const order = new Map(finale.map((h, i) => [h.messageID, i + 1]));
  const screen = session.screen;
  return {
    guildID,
    status: session.status,
    progress: show.progress,
    screen,
    standingBy,
    isRevealing,
    musicSection: sectionFor(session, standingBy),
    columns: show.tiles.map((c) => ({ key: columnKey(c.column), title: gridColumnTitle(c.column), tiles: c.tiles.map(tileView) })),
    award: tile && !tile.mosts ? awardView(session, tile) : undefined,
    isShowingChart: session.isShowingChart,
    canShowChart: session.canShowChart,
    voting: votingView(session),
    haikus: session.haikus.map((h) => ({ ...h, order: order.get(h.messageID) ?? null })),
    finaleCount: finale.length,
    currentHaiku: screen.kind === 'haiku' && session.currentHaiku ? { haiku: session.currentHaiku, number: screen.index + 1 } : undefined,
    isWrapScreen: session.isWrapScreen,
    isLastSlide: session.isLastSlide,
    finalePlan: session.finalePlan,
    scoreboard: show.scoreboard,
    maxAwardsPerPerson: show.maxAwardsPerPerson,
    cappedPeople: show.cappedPeople,
    chatVotes,
  };
}

/** A tile's winners for one line: "Alice and Bob". */
export function namesList(entries: { label: string }[]): string {
  const names = entries.map((e) => e.label);
  if (names.length <= 1) return names[0] ?? '';
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names.slice(0, -1).join(', ')}, and ${names[names.length - 1]}`;
}

export { isSplit, isSweep };
