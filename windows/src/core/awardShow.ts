// The live prediction game: the host opens award tiles one at a time, chat votes on who'll win, then the winner is
// revealed. Pure state; polling Discord and drawing the stage live elsewhere. Ported from AwardShow.swift (with the
// grid columns), FullChart.swift (`chart`), and the AwardShow helpers in ShowSession.swift.
import {
  AFTER_HOURS_AWARDS, ALL_AWARDS, type Award, type AwardSettings, COLUMNS, MENTIONS_RECEIVED_BOARD_ID, MOST_LIKED_BOARD_ID,
  defaultAwardSettings, visibility,
} from './awards';
import type { ArchivedUser, Entry, Leaderboard } from './types';
import { type CapOutcome, type Capped, applyCap, capKey } from './awardCap';
import { type ScoringSettings, activeSpotlight, contests, defaultScoringSettings, modeOf, rateBoards, usesTotals } from './scoring';
import { type SpotlightContest, swapped } from './spotlight';
import { type Share, ShareOfTotal } from './shareOfTotal';
import { type RateBoard, type RateRow, rowEntry, valueText } from './rateBoard';
import { type MostsCard, MOSTS_STAT_EMOJI, mostsCard } from './mostsCard';
import { type GIFRef, type ShowGIFs, emptyShowGIFs } from './showGIFs';
import { type Example, type LikedMessage, AwardExamples, Mentioners, MostLiked, countLabel } from './likes';
import {
  type Call, type GuessMode, type NumberScore, type Person, type Tile, type TileState, everyWinner, isMosts, rateLeads, revealLayout,
} from './showTile';
import { numberAnswer, numberGuess, numberPoints } from './numberRound';
import { compareTuples, formatValue, graphemes } from './text';

// MARK: Columns

/** A themed column on the awards show grid. Every award belongs to exactly one. House Rules holds the host's custom awards. */
export type AwardColumn =
  | 'volumeAndTiming' | 'crowdFavorites' | 'style' | 'accidental' | 'pairs' | 'leastOfUs' | 'houseRules' | 'afterHours';

const COLUMN_ORDER: AwardColumn[] = ['volumeAndTiming', 'crowdFavorites', 'style', 'accidental', 'pairs', 'leastOfUs', 'houseRules', 'afterHours'];

export function columnTitle(column: AwardColumn): string {
  return column === 'houseRules' ? 'House Rules' : COLUMNS.find((c) => c.id === column)!.title;
}

const columnIDs = (column: AwardColumn) => COLUMNS.find((c) => c.id === column)?.awardIDs ?? [];

/** The award's column: House Rules for a custom award, else the first column that lists it. */
export function columnOf(award: Award): AwardColumn | undefined {
  if (award.isCustom) return 'houseRules';
  return COLUMN_ORDER.find((c) => columnIDs(c).includes(award.id));
}

/** This column's awards out of a server's full set (renamed built-ins plus custom awards), top to bottom.
 *  Custom awards keep the order the host made them in. */
export function columnAwards(column: AwardColumn, catalog: Award[]): Award[] {
  if (column === 'houseRules') return catalog.filter((a) => a.isCustom);
  return columnIDs(column).flatMap((id) => catalog.filter((a) => a.id === id).slice(0, 1));
}

/** A column on tonight's grid: an award column, the Server Mosts column, or Other, which holds the tiles of award
 *  columns with only one or two tiles tonight. */
export type GridColumn = { kind: 'award'; column: AwardColumn } | { kind: 'serverMosts' } | { kind: 'other' };

export function gridColumnTitle(column: GridColumn): string {
  switch (column.kind) {
    case 'award': return columnTitle(column.column);
    case 'serverMosts': return 'Server Mosts';
    case 'other': return 'Other';
  }
}

export interface ColumnTiles {
  column: GridColumn;
  tiles: Tile[];
}

// MARK: Candidates

/** Someone chat can vote for, matched by mention or by any of their names. */
export interface Candidate {
  id: string;
  /** Display name first, then username, Discord display name, and server nickname. */
  names: string[];
}

/** A user's names in the order the Mac app lists them, without repeats. */
export function userNames(user: ArchivedUser): string[] {
  const names: string[] = [];
  for (const name of [user.displayName, user.username, user.globalName, user.nickname]) {
    if (name !== undefined && !names.includes(name)) names.push(name);
  }
  return names;
}

/** Case- and accent-insensitive, ignoring a leading "@" and trailing or leading ".!?,". */
export function normalizedName(text: string): string {
  let folded = text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().trim();
  if (folded.startsWith('@')) folded = folded.slice(1).trim();
  return folded.replace(/^[.!?,]+|[.!?,]+$/g, '');
}

/** Whether a typed message is one of this person's names. */
export function candidateMatches(candidate: Candidate, typed: string): boolean {
  const wanted = normalizedName(typed);
  return wanted !== '' && candidate.names.some((n) => normalizedName(n) === wanted);
}

// MARK: Results the stage reads

/** The most-predicted pick so far, shown before the reveal. */
export interface Tally {
  /** The picks with the most votes, sorted by name. More than one when tied. */
  leaders: Person[];
  /** Votes each leader got. */
  votes: number;
  /** Votes cast in all. */
  total: number;
}

export interface Score {
  /** Ties share a rank: 1, 1, 3. */
  rank: number;
  /** The predictor's user ID. */
  id: string;
  name: string;
  points: number;
}

/** The full chart the host can put up after a reveal: everyone with a number on the award's board, as bars. */
export interface Chart {
  /** The shown bars, best first. */
  bars: ChartBar[];
  /** How many more people have a number but don't fit. */
  more: number;
  /** What the bars measure: the award's line, or "Per message · 100+ messages". */
  caption: string;
}

export interface ChartBar {
  id: string;
  label: string;
  /** Who the bar is about, for avatars. Empty for a row that isn't a person. */
  people: string[];
  value: number;
  /** "1,234", "53%", or "1.4". */
  valueText: string;
  isWinner: boolean;
}

/** The longest bar's value, for scaling. At least a sliver above zero so empty boards don't divide by zero. */
export const chartMaxValue = (chart: Chart) => Math.max(...chart.bars.map((b) => b.value), Number.MIN_VALUE);

// MARK: Rounds

/** A guess: a person in a winner round, a number in a number round. */
type Guess = { person: string } | { number: number };

interface Vote {
  guess: Guess;
  at: number;
}

/** A round's guesses and what kind they are: one award's, kept when the host leaves it or once it's revealed. */
interface Round {
  mode: GuessMode;
  votes: Map<string, Vote>;
  /** The mode voting last opened in; null when voting never opened. */
  announcedMode: GuessMode | null;
}

const newRound = (): Round => ({ mode: 'winner', votes: new Map(), announcedMode: null });
const personOf = (g: Guess) => ('person' in g ? g.person : undefined);
const numberOf = (g: Guess) => ('number' in g ? g.number : undefined);

export interface AwardShowOptions {
  boards: Leaderboard[];
  afterHoursBoards: Leaderboard[];
  users: Record<string, ArchivedUser>;
  /** Everyone left out of the results (omitted, and former members if the host hides them); they can't win or vote. */
  hidden: Set<string>;
  hostID: string;
  awardSettings?: AwardSettings;
  /** The server's full set: built-ins with the host's renames, custom awards, and After Hours. */
  awards?: Award[];
  maxAwardsPerPerson?: number | null;
  /** One Server Mosts tile per board. */
  serverMosts?: Leaderboard[];
  gifs?: ShowGIFs;
  mentioners?: Mentioners;
  mostLiked?: MostLiked;
  shares?: ShareOfTotal;
  scoring?: ScoringSettings;
  examples?: AwardExamples;
}

export const SMALLEST_COLUMN = 3;
/** Server Mosts tile IDs are the stat's ID with this in front, so they never clash with award IDs. */
export const MOSTS_PREFIX = 'mosts-';
export const isMostsID = (id: string) => id.startsWith(MOSTS_PREFIX);
/** How many messages follow Certified Banger's winning one. */
export const LIKED_RUNNERS_UP = 2;
/** Reaction GIF Dispenser, whose reveal plays each person's go-to GIF. */
export const GIF_AWARD_ID = 'gif';
/** The most bars a chart shows. */
export const CHART_LIMIT = 25;

export class AwardShow {
  /** How the rate-able awards are scored: Totals, Per message, or Both. Set when the show is made; changing it takes a restart. */
  readonly scoring: ScoringSettings;
  /** Show the Server Mosts column. On by default; the host can leave it out. */
  includesServerMosts = true;
  /** Server-wide totals for each row's "17% of all messages". The host can change the rare-award rule mid-show. */
  shares: ShareOfTotal;

  private _includesAfterHours = false;
  private _awardSettings: AwardSettings;
  private _maxAwardsPerPerson: number | null;

  private _predicting: string | null = null;
  private _isVotingOpen = false;
  private _guessMode: GuessMode = 'winner';
  private _isVotingRestarted = false;
  private _reannouncements = 0;

  private readonly awards: Award[];
  /** Every board, After Hours included, for judging which awards are cut. */
  private readonly boards: Leaderboard[];
  /** The rate-able awards' per-message boards by award ID, when the mode uses rates. */
  private readonly rates: Map<string, RateBoard>;
  /** The show's winners after the limit, by cap key (award ID, or its per-message slot); awards not on the grid are missing. */
  private winners = new Map<string, Entry[]>();
  /** Slot key → people the limit leaves out of it: not winners, not runners-up. */
  private leftOut = new Map<string, Set<string>>();
  /** People the limit kicked in for, in the order they were capped. */
  private capped: Capped[] = [];
  /** Both awards whose big spot the spotlight threshold handed to the per-message winner. */
  private spotlit = new Set<string>();
  /** Server Mosts stats with data, one tile each. */
  private readonly mostsBoards: Leaderboard[];
  private readonly gifs: ShowGIFs;
  private readonly mentioners?: Mentioners;
  private readonly mostLiked?: MostLiked;
  private readonly examples?: AwardExamples;
  private readonly candidates: Candidate[];
  private readonly hostID: string;
  private readonly botIDs: Set<string>;
  private readonly hidden: Set<string>;
  private names: Map<string, string>;
  /** Every guess held for the award in play, of either kind. Only the ones of the current mode count (`openVotes`). */
  private heldVotes = new Map<string, Vote>();
  /** The mode the award in play's voting last opened in; null until it first opens. */
  private announcedMode: GuessMode | null = null;
  /** Guesses sent before this (the last restart) don't count. */
  private acceptsGuessesFrom = -Infinity;
  /** Guesses (and their mode) for awards the host left before revealing, picked back up when they reopen. */
  private leftVotes = new Map<string, Round>();
  /** Each revealed award's final guesses. A revealed Server Mosts tile has none, so it adds nobody to the scoreboard. */
  private revealed = new Map<string, Round>();

  constructor(o: AwardShowOptions) {
    this.boards = [...o.boards, ...o.afterHoursBoards];
    this.scoring = o.scoring ?? defaultScoringSettings();
    this.awards = o.awards ?? [...ALL_AWARDS, ...AFTER_HOURS_AWARDS];
    this.rates = rateBoards(this.scoring, this.awards, o.boards);
    this.shares = o.shares ?? new ShareOfTotal();
    this.gifs = o.gifs ?? emptyShowGIFs();
    this.mentioners = o.mentioners;
    this.mostLiked = o.mostLiked;
    this.examples = o.examples;
    this.mostsBoards = (o.serverMosts ?? []).filter((b) => b.entries.length > 0);
    this._awardSettings = o.awardSettings ?? defaultAwardSettings();
    this._maxAwardsPerPerson = o.maxAwardsPerPerson ?? null;
    const users = Object.values(o.users);
    this.candidates = users.filter((u) => !u.isBot && !o.hidden.has(u.id))
      .sort((a, b) => compareTuples([a.id], [b.id]))
      .map((u) => ({ id: u.id, names: userNames(u) }));
    this.hostID = o.hostID;
    this.botIDs = new Set(users.filter((u) => u.isBot).map((u) => u.id));
    this.hidden = o.hidden;
    this.names = new Map(users.map((u) => [u.id, u.displayName]));
    this.applyCap();
  }

  /** A copy whose game state can change without touching this one, like copying the Swift struct. The boards,
   *  winners, and other derived data are shared, since nothing changes them in place. */
  clone(): AwardShow {
    const copy = Object.create(AwardShow.prototype) as AwardShow;
    Object.assign(copy, this);
    copy.shares = this.shares.withRareRule({ ...this.shares.rareRule });
    copy.names = new Map(this.names);
    copy.heldVotes = new Map(this.heldVotes);
    copy.leftVotes = new Map([...this.leftVotes].map(([k, r]) => [k, { ...r, votes: new Map(r.votes) }]));
    copy.revealed = new Map([...this.revealed].map(([k, r]) => [k, { ...r, votes: new Map(r.votes) }]));
    return copy;
  }

  // MARK: Settings that recompute the winners

  /** Show the After Hours column's tiles. Off by default. */
  get includesAfterHours() { return this._includesAfterHours; }
  set includesAfterHours(value: boolean) { this._includesAfterHours = value; this.applyCap(); }

  /** Which awards the host cuts or forces; the same settings as the sidebar. */
  get awardSettings() { return this._awardSettings; }
  set awardSettings(value: AwardSettings) { this._awardSettings = value; this.applyCap(); }

  /** The host's max awards per person in the show; null or zero is no limit. See awardCap.ts for who keeps what. */
  get maxAwardsPerPerson() { return this._maxAwardsPerPerson; }
  set maxAwardsPerPerson(value: number | null) { this._maxAwardsPerPerson = value; this.applyCap(); }

  /** The award in play: opened and not yet revealed. Its votes may not be open yet (see `isVotingOpen`). */
  get predicting() { return this._predicting; }
  /** Whether the award in play is taking guesses. Opening a tile leaves this off until the host presses Open Voting. */
  get isVotingOpen() { return this._isVotingOpen; }
  /** What the award in play guesses. The host picks it before voting opens, or while it's stopped. */
  get guessMode() { return this._guessMode; }
  /** The award in play had its voting restarted and is taking fresh guesses. Off again once voting stops. */
  get isVotingRestarted() { return this._isVotingRestarted; }
  /** Goes up each time an announcement is due again for an award that already had one: a restart, or a reopen in
   *  a different mode. The stage reads it to put the announcement up afresh. */
  get reannouncements() { return this._reannouncements; }

  /** Works out the winners of the awards that could be on the grid, with the host's limit. */
  private applyCap() {
    const allowed = COLUMN_ORDER.flatMap((c) => columnAwards(c, this.awards)).filter((a) => this.isAllowed(a));
    const outcome: CapOutcome = applyCap(contests(this.scoring, allowed, this.boards, this.rates), this._maxAwardsPerPerson);
    this.winners = outcome.winners;
    this.leftOut = outcome.leftOut;
    this.capped = outcome.capped;
    this.spotlit = swapped(this.spotlightContests(allowed), activeSpotlight(this.scoring));
  }

  /** The awards on the grid as the spotlight sees them, after the cap: count winners, the next count, and the share. */
  private spotlightContests(allowed: Award[]): SpotlightContest[] {
    if (activeSpotlight(this.scoring) === null) return [];
    return allowed.flatMap((award) => {
      const countWinners = this.winners.get(award.id);
      if (!countWinners || countWinners.length === 0) return [];
      const share = this.shares.share(countWinners[0].value, award.boardID);
      return [{
        awardID: award.id, countWinners, runnerUp: this.runnersUp(award.id, 1)[0]?.value, share: share ? share.value / share.total : 0,
        perMessageWinners: new Set((this.winners.get(capKey(award.id, 'perMessage')) ?? []).flatMap((e) => e.people)),
      }];
    });
  }

  // MARK: Running the show

  /** Puts a tile that's on the grid and not yet run in play, votes closed, with any guesses (and their mode) from
   *  when it was left. A Server Mosts tile has nothing to vote on, so it's revealed straight away.
   *  Fails while another tile is in play. */
  open(awardID: string): boolean {
    if (this._predicting !== null || this.revealed.has(awardID) || !this.isOnGrid(awardID)) return false;
    if (isMostsID(awardID)) {
      this.revealed.set(awardID, newRound());
      return true;
    }
    const round = this.leftVotes.get(awardID) ?? newRound();
    this.leftVotes.delete(awardID);
    this._predicting = awardID;
    this._isVotingOpen = false;
    this._guessMode = round.mode;
    this.heldVotes = round.votes;
    this.announcedMode = round.announcedMode;
    return true;
  }

  /** The award in play isn't taking guesses: before Open Voting, or stopped. Guesses held of the other kind stay
   *  held but don't count in the new mode; switching back brings them back. */
  get canChangeGuessMode() { return this._predicting !== null && !this._isVotingOpen; }

  /** Picks what the award in play guesses. Fails while voting is open. */
  setGuessMode(mode: GuessMode): boolean {
    if (!this.canChangeGuessMode) return false;
    this._guessMode = mode;
    return true;
  }

  /** Starts (or, after a stop, resumes) taking guesses on the award in play, keeping any already in.
   *  Fails when nothing's in play or voting is already open. */
  openVoting(): boolean {
    if (this._predicting === null || this._isVotingOpen) return false;
    if (this.announcedMode !== null && this.announcedMode !== this._guessMode) this._reannouncements += 1;
    this.announcedMode = this._guessMode;
    this._isVotingOpen = true;
    return true;
  }

  /** Voting opened on the award in play and is closed again, not revealed. Its guesses are kept. */
  get isVotingStopped() { return this._predicting !== null && !this._isVotingOpen && this.announcedMode !== null; }

  /** Stops taking guesses without revealing; the guesses in are kept. Fails unless voting is open. */
  stopVoting(): boolean {
    if (!this._isVotingOpen) return false;
    this._isVotingOpen = false;
    this._isVotingRestarted = false;
    return true;
  }

  /** Wipes the award in play's guesses and opens voting again, open or stopped; guesses sent before `date` don't
   *  count. Fails before voting has ever opened (that's Open Voting). */
  restartVoting(date: number = Date.now()): boolean {
    if (this._predicting === null || this.announcedMode === null) return false;
    this.heldVotes = new Map();
    this.acceptsGuessesFrom = date;
    this.announcedMode = this._guessMode;
    this._isVotingOpen = true;
    this._isVotingRestarted = true;
    this._reannouncements += 1;
    return true;
  }

  /** The award taking guesses right now, if any. */
  get votingAward() { return this._isVotingOpen ? this._predicting : null; }

  /** Takes the award out of play without revealing; the tile goes back to not-yet-run and keeps its guesses for later. */
  close() {
    const awardID = this._predicting;
    if (awardID === null) return;
    this.leftVotes.set(awardID, { mode: this._guessMode, votes: this.heldVotes, announcedMode: this.announcedMode });
    this.endRound();
  }

  /** Reads a chat message as a guess. Returns whether it counted. The newest guess per person wins.
   *  Only while voting is open. A winner round reads a mention or a name, a number round the first number.
   *  Bots, the host, and hidden people can't vote. */
  receive(authorID: string, content: string, at: number, authorName?: string): boolean {
    if (!this._isVotingOpen || at < this.acceptsGuessesFrom || authorID === this.hostID || this.botIDs.has(authorID)
      || this.hidden.has(authorID)) return false;
    let guess: Guess | undefined;
    if (this._guessMode === 'winner') {
      const person = this.candidate(content);
      if (person !== undefined) guess = { person };
    } else {
      const number = numberGuess(content);
      if (number !== null) guess = { number };
    }
    if (!guess) return false;
    const earlier = this.heldVotes.get(authorID);
    if (earlier && earlier.at > at) return false;
    this.heldVotes.set(authorID, { guess, at });
    if (authorName !== undefined && !this.names.has(authorID)) this.names.set(authorID, authorName);
    return true;
  }

  /** Closes votes on the award in play and scores it. */
  reveal() {
    const awardID = this._predicting;
    if (awardID === null) return;
    this.revealed.set(awardID, { mode: this._guessMode, votes: this.openVotes, announcedMode: null });
    this.endRound();
  }

  /** Puts a revealed (or in-play) tile back to not-yet-run and takes back its points. */
  runAgain(awardID: string) {
    this.revealed.delete(awardID);
    this.leftVotes.delete(awardID);
    if (this._predicting === awardID) this.endRound();
  }

  private endRound() {
    this._predicting = null;
    this._isVotingOpen = false;
    this._isVotingRestarted = false;
    this._guessMode = 'winner';
    this.heldVotes = new Map();
    this.announcedMode = null;
    this.acceptsGuessesFrom = -Infinity;
  }

  /** The award in play's guesses that count: the ones of its current mode. */
  private get openVotes(): Map<string, Vote> {
    const kind = this._guessMode === 'winner' ? personOf : numberOf;
    return new Map([...this.heldVotes].filter(([, v]) => kind(v.guess) !== undefined));
  }

  // MARK: Reading the state

  /** Current winner picks for the award in play: voter → pick. Empty in a number round. */
  get votes(): Map<string, string> {
    return new Map([...this.openVotes].flatMap(([voter, v]) => { const p = personOf(v.guess); return p === undefined ? [] : [[voter, p]]; }));
  }

  /** Current number guesses for the award in play: voter → guess. Empty in a winner round. */
  get numberGuesses(): Map<string, number> {
    return new Map([...this.openVotes].flatMap(([voter, v]) => { const n = numberOf(v.guess); return n === undefined ? [] : [[voter, n]]; }));
  }

  /** Everyone whose vote is in on the predicting tile, in the order their current votes came in (newest last),
   *  so voters can see theirs land. Empty when no tile is predicting. */
  get votesIn(): Person[] {
    return [...this.openVotes].map(([id, v]) => ({ person: this.person(id), at: v.at }))
      .sort((a, b) => compareTuples([a.at, a.person.name], [b.at, b.person.name]))
      .map((x) => x.person);
  }

  get tally(): Tally | undefined {
    const picks = [...this.openVotes.values()].flatMap((v) => { const p = personOf(v.guess); return p === undefined ? [] : [p]; });
    if (this._predicting === null || picks.length === 0) return undefined;
    const counts = new Map<string, number>();
    for (const p of picks) counts.set(p, (counts.get(p) ?? 0) + 1);
    const top = Math.max(...counts.values());
    const leaders = [...counts].filter(([, n]) => n === top).map(([id]) => this.person(id))
      .sort((a, b) => compareTuples([a.name, a.id], [b.name, b.id]));
    return { leaders, votes: top, total: picks.length };
  }

  /** The grid: the award columns in show order, then Server Mosts, then Other, then After Hours. Empty columns are
   *  left out. An award column with only one or two tiles tonight folds into Other, keeping show order then tile
   *  order; After Hours and Server Mosts never fold. */
  get tiles(): ColumnTiles[] {
    const columns: ColumnTiles[] = [];
    let other: Tile[] = [];
    let afterHours: ColumnTiles | undefined;
    for (const column of COLUMN_ORDER) {
      const tiles = columnAwards(column, this.awards).flatMap((award) => {
        const tile = this.makeTile(award);
        return tile ? [tile] : [];
      });
      if (tiles.length === 0) continue;
      if (column === 'afterHours') afterHours = { column: { kind: 'award', column }, tiles };
      else if (tiles.length < SMALLEST_COLUMN) other = [...other, ...tiles];
      else columns.push({ column: { kind: 'award', column }, tiles });
    }
    const mosts = this.mostsTiles;
    if (mosts.length > 0) columns.push({ column: { kind: 'serverMosts' }, tiles: mosts });
    if (other.length > 0) columns.push({ column: { kind: 'other' }, tiles: other });
    if (afterHours) columns.push(afterHours);
    return columns;
  }

  private makeTile(award: Award): Tile | undefined {
    const id = award.id;
    if (!this.isOnGrid(id)) return undefined;
    const calls: Call[] = this.correctGuessers(id).map((c) => ({ guesser: this.person(c.guesser), pick: this.person(c.pick) }))
      .sort((a, b) => compareTuples([a.guesser.name, a.guesser.id], [b.guesser.name, b.guesser.id]));
    const rateRows = this.rates.get(id)?.rows ?? [];
    const rateWinners = (this.winners.get(capKey(id, 'perMessage')) ?? []).flatMap((e) => rateRows.filter((r) => r.id === e.id).slice(0, 1));
    const tile: Tile = {
      award, state: this.state(id), winners: this.winners.get(id) ?? [], correctGuessers: calls.map((c) => c.guesser),
      scoring: modeOf(this.scoring, id, this.rates), rateWinners, correctCalls: calls, perMessageLeads: this.spotlit.has(id),
      guessMode: this.guessModeOf(id), numberScores: [],
    };
    const round = this.revealed.get(id);
    const answer = numberAnswer(tile);
    if (tile.guessMode === 'number' && round && answer) {
      const guesses = new Map([...round.votes].flatMap(([voter, v]) => { const n = numberOf(v.guess); return n === undefined ? [] : [[voter, n]]; }));
      tile.numberScores = this.numberScores(guesses, answer.value);
      tile.correctGuessers = tile.numberScores.map((s) => s.guesser);
      tile.correctCalls = [];
    }
    return tile;
  }

  /** One tile per Server Mosts stat, in stat order, when the host has the column on. */
  private get mostsTiles(): Tile[] {
    if (!this.includesServerMosts) return [];
    return this.mostsBoards.flatMap((board) => {
      const card: MostsCard | undefined = mostsCard(board);
      if (!card) return [];
      const id = MOSTS_PREFIX + board.id;
      const award: Award = {
        id, emoji: card.stat ? MOSTS_STAT_EMOJI[card.stat] : '🏆', name: board.title, goesTo: board.blurb, boardID: board.id, pick: 'most',
      };
      return [{
        award, state: this.state(id), winners: [], correctGuessers: [], mosts: card, scoring: 'totals', rateWinners: [], correctCalls: [],
        perMessageLeads: false, guessMode: 'winner', numberScores: [],
      } satisfies Tile];
    });
  }

  /** The mode of the round in play, revealed, or left with guesses; Winner for a fresh tile. */
  private guessModeOf(id: string): GuessMode {
    if (this._predicting === id) return this._guessMode;
    return (this.revealed.get(id) ?? this.leftVotes.get(id))?.mode ?? 'winner';
  }

  /** A number round's scorers, best first then by name. */
  private numberScores(guesses: Map<string, number>, answer: number): NumberScore[] {
    return [...numberPoints(guesses, answer)]
      .map(([voter, points]) => ({ guesser: this.person(voter), guess: guesses.get(voter) ?? 0, points }))
      .sort((a, b) => compareTuples([-a.points, a.guesser.name, a.guesser.id], [-b.points, b.guesser.name, b.guesser.id]));
  }

  private state(id: string): TileState {
    return this._predicting === id ? 'predicting' : this.revealed.has(id) ? 'revealed' : 'notRun';
  }

  /** The line under the grid's title, counting only tiles on the grid:
   *  "41 awards tonight", "12 of 41 awards revealed", "All 41 awards revealed". */
  get progress(): string {
    const onGrid = this.tiles.flatMap((c) => c.tiles);
    const total = onGrid.length;
    const done = onGrid.filter((t) => t.state === 'revealed').length;
    if (done === 0) return `${total} ${total === 1 ? 'award' : 'awards'} tonight`;
    if (done === total) return total === 1 ? 'The award is revealed' : `All ${total} awards revealed`;
    return `${done} of ${total} awards revealed`;
  }

  /** The tile for this award, if it's on the grid. */
  tile(awardID: string): Tile | undefined {
    for (const column of this.tiles) {
      const found = column.tiles.find((t) => t.award.id === awardID);
      if (found) return found;
    }
    return undefined;
  }

  /** Everyone who can predict: not a bot, not hidden, not the host. Sorted by name, for the host's voter picker. */
  get voters(): Candidate[] {
    return this.candidates.filter((c) => c.id !== this.hostID)
      .sort((a, b) => compareTuples([a.names[0] ?? a.id, a.id], [b.names[0] ?? b.id, b.id]));
  }

  /** The next people below the count winners, best first. "Least" awards count up from the bottom; nobody with zero
   *  is a runner-up unless zero can win. Certified Banger's are the next two messages, which can be the winner's own.
   *  None on an award scored per message only (see `rateRunnersUp`). */
  runnersUp(awardID: string, count?: number): Entry[] {
    const award = this.awards.find((a) => a.id === awardID);
    const board = award && this.boards.find((b) => b.id === award.boardID);
    if (!usesTotals(modeOf(this.scoring, awardID, this.rates)) || !award || !board) return [];
    const limit = count ?? (award.boardID === MOST_LIKED_BOARD_ID ? LIKED_RUNNERS_UP : 4);
    const winnerIDs = new Set((this.winners.get(awardID) ?? []).map((e) => e.id));
    const out = this.leftOut.get(awardID) ?? new Set<string>();
    const ordered = award.pick === 'most' ? board.entries.filter((e) => e.value > 0)
      : award.pick === 'least' ? [...board.entries].reverse().filter((e) => e.value > 0)
      : [...board.entries].reverse();
    return ordered.filter((e) => !winnerIDs.has(e.id) && !e.people.some((p) => out.has(p))).slice(0, limit);
  }

  /** The next people below the per-message winners, best rate first, nobody at 0%. Empty unless the award is
   *  scored per message (or Both). */
  rateRunnersUp(awardID: string, count = 4): RateRow[] {
    const board = this.rates.get(awardID);
    if (!board) return [];
    const key = capKey(awardID, 'perMessage');
    const winnerIDs = new Set((this.winners.get(key) ?? []).map((e) => e.id));
    const out = this.leftOut.get(key) ?? new Set<string>();
    return board.rows.filter((r) => r.rate > 0 && !winnerIDs.has(r.id) && !r.people.some((p) => out.has(p))).slice(0, count);
  }

  /** The stage's pill under a rate-able award's name: "Two ways to win" with both winners, "Per message · 100+
   *  messages" with only per-message ones. Undefined for a tile shown as counts. */
  scoringLabel(tile: Tile): string | undefined {
    switch (revealLayout(tile)) {
      case 'counts': return undefined;
      case 'rates': return `Per message · ${this.scoring.minMessages.toLocaleString('en-US')}+ messages`;
      case 'split': case 'sweep': return 'Two ways to win';
    }
  }

  /** A rate-able award's whole per-message board (everyone with the minimum messages), when it's scored per message. */
  rateBoard(awardID: string): RateBoard | undefined { return this.rates.get(awardID); }

  /** The people who'd get a revealed tile's winner role: every tied winner on both sides and both halves of a
   *  pair, never a bot or a hidden person. Empty for a Server Mosts tile. */
  roleWinners(tile: Tile): Set<string> {
    return new Set(everyWinner(tile).flatMap((e) => e.people).filter((p) => !this.botIDs.has(p) && !this.hidden.has(p)));
  }

  // MARK: Most Wanted

  /** Who pinged a Most Wanted winner the most: the top three, hidden people left out. Empty on other tiles. */
  topMentioners(winner: Entry, tile: Tile): Entry[] {
    if (tile.award.boardID !== MENTIONS_RECEIVED_BOARD_ID || isMosts(tile) || winner.people.length !== 1 || !this.mentioners) return [];
    return this.mentioners.top(winner.people[0], this.hidden);
  }

  // MARK: Certified Banger

  /** The message behind a Certified Banger row (winner or runner-up), to quote. Undefined on other tiles. */
  likedMessage(entry: Entry, tile: Tile): LikedMessage | undefined {
    if (tile.award.boardID !== MOST_LIKED_BOARD_ID || isMosts(tile)) return undefined;
    return this.mostLiked?.message(entry.id);
  }

  /** The Certified Banger messages the stage quotes (winners and runners-up) that may have a picture, to download
   *  before the reveal. */
  get likedMessagesToPrefetch(): LikedMessage[] {
    return this.tiles.flatMap((c) => c.tiles).filter((t) => t.award.boardID === MOST_LIKED_BOARD_ID && !isMosts(t)).flatMap((tile) =>
      [...everyWinner(tile), ...this.runnersUp(tile.award.id)]
        .flatMap((e) => { const m = this.likedMessage(e, tile); return m && m.mayHaveImage ? [m] : []; }));
  }

  /** A like count in the host's unit, e.g. "312 reactions". */
  likeCountLabel(count: number): string {
    return this.mostLiked ? countLabel(this.mostLiked.rule, count) : count.toLocaleString('en-US');
  }

  // MARK: Message awards

  /** One of the row's matching messages to quote under them on a message award (Accidental Pangram, Nice., Jinx!…).
   *  Undefined on other tiles, or when none of their matches can be quoted. */
  example(entry: Entry, tile: Tile): Example | undefined {
    if (isMosts(tile)) return undefined;
    return this.examples?.quote(tile.award.boardID, entry);
  }

  // MARK: Share of total

  /** A count row's share of the award's server-wide total, e.g. "17% of all messages". Undefined for a Server Mosts
   *  tile, a pair, an award that isn't a slice of a total, or a tile scored per message only. Per-message rows
   *  never have one: show their rate row's text instead. */
  share(entry: Entry, tile: Tile): Share | undefined {
    if (isMosts(tile) || !usesTotals(tile.scoring) || entry.people.length !== 1 || entry.people[0] !== entry.id) return undefined;
    return this.shares.share(entry.value, tile.award.boardID);
  }

  // MARK: GIFs

  /** Whether a tile's reveal plays GIFs: Most-posted GIF, and Reaction GIF Dispenser. */
  playsGIFs(tile: Tile): boolean {
    return tile.mosts?.stat === 'topGIFs' || tile.award.id === GIF_AWARD_ID;
  }

  /** The GIF to play next to a row on a GIF slide: the row's own GIF on Most-posted GIF, the person's go-to GIF
   *  on Reaction GIF Dispenser. Undefined on other tiles, or when there's none. */
  gif(entry: Entry, tile: Tile): GIFRef | undefined {
    if (tile.mosts?.stat === 'topGIFs') return this.gifs.byKey.get(entry.id);
    if (tile.award.id !== GIF_AWARD_ID) return undefined;
    return this.gifs.byPerson.get(entry.people[0] ?? entry.id);
  }

  /** Every GIF tonight's GIF slides could play, in grid order without repeats, so they can be downloaded before
   *  they're revealed. */
  get gifsToPrefetch(): GIFRef[] {
    const refs: GIFRef[] = [];
    for (const tile of this.tiles.flatMap((c) => c.tiles)) {
      if (!this.playsGIFs(tile)) continue;
      const entries = tile.mosts ? [tile.mosts.top, ...tile.mosts.runnersUp]
        : [...everyWinner(tile), ...this.runnersUp(tile.award.id), ...this.rateRunnersUp(tile.award.id).map(rowEntry)];
      for (const entry of entries) {
        const ref = this.gif(entry, tile);
        if (ref && !refs.some((r) => r.key === ref.key)) refs.push(ref);
      }
    }
    return refs;
  }

  /** Who the limit kicked in for, as "Alice: kept 3 of 5", in the order they were capped. */
  get cappedPeople(): string[] {
    return this.capped.map((c) => `${this.name(c.id)}: kept ${c.kept} of ${c.wouldWin}`);
  }

  /** Everyone who voted on a revealed award, ranked by points. */
  get scoreboard(): Score[] {
    const points = new Map<string, number>();
    const anyNumberRound = [...this.revealed.values()].some((r) => r.mode === 'number');
    const revealedTiles = anyNumberRound ? this.tiles.flatMap((c) => c.tiles) : [];
    for (const [awardID, round] of this.revealed) {
      for (const voter of round.votes.keys()) if (!points.has(voter)) points.set(voter, 0);
      if (round.mode === 'winner') {
        for (const call of this.correctGuessers(awardID)) points.set(call.guesser, (points.get(call.guesser) ?? 0) + 1);
      } else {
        for (const score of revealedTiles.find((t) => t.award.id === awardID)?.numberScores ?? []) {
          points.set(score.guesser.id, (points.get(score.guesser.id) ?? 0) + score.points);
        }
      }
    }
    const sorted = [...points].map(([id, p]) => ({ id, name: this.name(id), points: p }))
      .sort((a, b) => compareTuples([-a.points, a.name, a.id], [-b.points, b.name, b.id]));
    return sorted.map((row, index) => {
      const first = sorted.findIndex((r) => r.points === row.points);
      return { rank: (first >= 0 ? first : index) + 1, id: row.id, name: row.name, points: row.points };
    });
  }

  // MARK: The full chart

  /** A revealed (or any) award tile's full chart: the big spot's board, the winners first (highlighted), then everyone
   *  the reveal could list as a runner-up, best first. At most `CHART_LIMIT` bars; the rest are counted as "N more".
   *  Undefined for a Server Mosts tile, an award not on the grid, or no data. */
  chart(awardID: string): Chart | undefined {
    const tile = this.tile(awardID);
    if (!tile || isMosts(tile)) return undefined;
    let bars: ChartBar[];
    let caption: string;
    if (rateLeads(tile)) {
      const rows: [RateRow, boolean][] = [
        ...tile.rateWinners.map((r): [RateRow, boolean] => [r, true]),
        ...this.rateRunnersUp(awardID, Infinity).map((r): [RateRow, boolean] => [r, false]),
      ];
      bars = rows.map(([row, isWinner]) => ({
        id: row.id, label: row.label, people: row.people, value: row.rate, valueText: valueText(row), isWinner,
      }));
      caption = `Per message · ${this.scoring.minMessages.toLocaleString('en-US')}+ messages`;
    } else {
      const entries: [Entry, boolean][] = [
        ...tile.winners.map((e): [Entry, boolean] => [e, true]),
        ...this.runnersUp(awardID, Infinity).map((e): [Entry, boolean] => [e, false]),
      ];
      bars = entries.map(([entry, isWinner]) => ({
        id: entry.id, label: entry.label, people: entry.people, value: entry.value, valueText: formatValue(entry.value), isWinner,
      }));
      caption = tile.award.goesTo;
    }
    if (bars.length === 0) return undefined;
    return { bars: bars.slice(0, CHART_LIMIT), more: Math.max(0, bars.length - CHART_LIMIT), caption };
  }

  // MARK: Helpers

  /** On the grid: allowed, and someone wins it after the limit. A Server Mosts tile: the column is on and the stat has data. */
  private isOnGrid(awardID: string): boolean {
    if (isMostsID(awardID)) return this.includesServerMosts && this.mostsBoards.some((b) => MOSTS_PREFIX + b.id === awardID);
    if (!this.winners.has(awardID) && !this.winners.has(capKey(awardID, 'perMessage'))) return false;
    const award = this.awards.find((a) => a.id === awardID);
    return award !== undefined && this.isAllowed(award);
  }

  /** Not cut or hidden by the host's award settings, and not an After Hours award when those are off. */
  private isAllowed(award: Award): boolean {
    return visibility(award, this.boards, this._awardSettings).kind === 'shown'
      && (this._includesAfterHours || columnOf(award) !== 'afterHours');
  }

  /** Each voter who picked a winner on either side, with their pick. */
  private correctGuessers(awardID: string): { guesser: string; pick: string }[] {
    const round = this.revealed.get(awardID);
    if (!round || round.mode !== 'winner') return [];
    const winning = new Set([...(this.winners.get(awardID) ?? []), ...(this.winners.get(capKey(awardID, 'perMessage')) ?? [])]
      .flatMap((e) => e.people));
    return [...round.votes].flatMap(([voter, v]) => {
      const pick = personOf(v.guess);
      return pick !== undefined && winning.has(pick) ? [{ guesser: voter, pick }] : [];
    });
  }

  /** A user's display name, or the ID when they're unknown. */
  name(userID: string): string { return this.names.get(userID) ?? userID; }

  private person(userID: string): Person { return { id: userID, name: this.name(userID) }; }

  /** The first mentioned candidate, else the candidate the whole message names. Undefined when nobody (or more than one) matches. */
  private candidate(content: string): string | undefined {
    const ids = new Set(this.candidates.map((c) => c.id));
    for (const match of content.matchAll(/<@!?([^>\s]+)>/g)) if (ids.has(match[1])) return match[1];
    const named = this.candidates.filter((c) => candidateMatches(c, content));
    return named.length === 1 ? named[0].id : undefined;
  }
}

/** The newest `limit` voters for the stage, and how many earlier ones are left off ("+N more"). */
export function newestVotesIn<T>(names: T[], limit: number): { shown: T[]; earlier: number } {
  return { shown: limit > 0 ? names.slice(-limit) : [], earlier: Math.max(0, names.length - limit) };
}

/** Up to two initials for an avatar circle: "Alice Smith" → "AS", "ally_cat" → "AC".
 *  Falls back to the first character (e.g. an emoji name), or "?" when blank. */
export function initials(name: string): string {
  const words = name.split(/[\s_\-.&]+/).filter(Boolean);
  const letters = words.flatMap((w) => graphemes(w).filter((g) => /^[\p{L}\p{N}]/u.test(g)).slice(0, 1));
  if (letters.length > 0) return letters.slice(0, 2).map((l) => l.toUpperCase()).join('');
  return words[0] ? graphemes(words[0])[0] : '?';
}

/** A board value for the stage: whole numbers plain, others to one decimal place. */
export const format = formatValue;
