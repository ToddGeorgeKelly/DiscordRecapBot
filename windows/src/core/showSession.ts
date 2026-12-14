// One server's show as it runs on stage: the prediction game plus which screen is up and the finale's haikus.
// Pure state shared by the stage window and the host's control page. Ported from ShowSession.swift.
import type { Haiku } from './types';
import type { AwardShow, Chart } from './awardShow';
import type { GuessMode, Tile } from './showTile';
import type { RareRule } from './shareOfTotal';
import { formatValue } from './text';

/** A chat message from the vote channel, read as a possible vote. */
export interface ChatMessage {
  id: string;
  authorID: string;
  /** Server nickname, else Discord display name, else username. */
  authorName: string;
  content: string;
  /** Milliseconds since 1970. */
  date: number;
}

/** Every column of award tiles; zoomed into one award (predictions, then the reveal); the finale's haiku slides, by
 *  index into `finaleHaikus`; or the prediction scoreboard that closes the show. */
export type Screen =
  | { kind: 'grid' }
  | { kind: 'award'; id: string }
  | { kind: 'haiku'; index: number }
  | { kind: 'scoreboard' };

export class ShowSession {
  private _show: AwardShow;
  private _screen: Screen = { kind: 'grid' };
  /** Picked haiku IDs, in the order they were picked. */
  private pickedHaikuIDs: string[] = [];
  private _isShowingChart = false;

  /** `haikus` is every haiku the host can pick for the finale. */
  constructor(show: AwardShow, readonly haikus: Haiku[]) {
    this._show = show;
  }

  /** A copy that can change without touching this one, like copying the Swift struct. */
  clone(): ShowSession {
    const copy = new ShowSession(this._show.clone(), this.haikus);
    copy._screen = this._screen;
    copy.pickedHaikuIDs = [...this.pickedHaikuIDs];
    copy._isShowingChart = this._isShowingChart;
    return copy;
  }

  get show() { return this._show; }
  get screen() { return this._screen; }
  /** The award on screen shows its full chart instead of the winners. Only after its reveal. */
  get isShowingChart() { return this._isShowingChart; }

  // MARK: Grid and awards

  /** The award on screen, if the stage is zoomed into one. */
  get currentTile(): Tile | undefined {
    return this._screen.kind === 'award' ? this._show.tile(this._screen.id) : undefined;
  }

  /** Zooms into a tile. An unrun tile goes into play first with votes closed, which fails while another tile is
   *  still in play. Revealed and in-play tiles just zoom in. */
  select(awardID: string): boolean {
    const tile = this._show.tile(awardID);
    if (!tile) return false;
    if (tile.state === 'notRun' && !this._show.open(awardID)) return false;
    this._screen = { kind: 'award', id: awardID };
    this._isShowingChart = false;
    return true;
  }

  /** Whether the award on screen is revealed and has a chart to show. */
  get canShowChart(): boolean {
    const tile = this.currentTile;
    return tile?.state === 'revealed' && this._show.chart(tile.award.id) !== undefined;
  }

  /** The chart on screen, if the award on screen shows it. */
  get currentChart(): Chart | undefined {
    const tile = this.currentTile;
    return this._isShowingChart && tile ? this._show.chart(tile.award.id) : undefined;
  }

  /** Swaps the revealed award's winners for its full chart. */
  showChart() {
    if (this.canShowChart) this._isShowingChart = true;
  }

  /** Back from the chart to the winners. */
  hideChart() {
    this._isShowingChart = false;
  }

  /** Picks Winner or Number for the award in play, while its voting isn't open. */
  setGuessMode(mode: GuessMode) { return this._show.setGuessMode(mode); }

  /** Starts taking guesses on the award in play; the announcement slide goes up now. After a stop it resumes,
   *  keeping the guesses in (announced again only if the mode changed). */
  openVoting() { return this._show.openVoting(); }

  /** Stops taking guesses without revealing; the guesses in are kept. */
  stopVoting() { return this._show.stopVoting(); }

  /** Wipes the award in play's guesses and opens voting again; the announcement goes up again. */
  restartVoting(date: number = Date.now()) { return this._show.restartVoting(date); }

  /** Reveals the winner of the award on screen, if it's in play. Voting closes, open or not. */
  reveal() {
    if (this.currentTile?.state === 'predicting') this._show.reveal();
  }

  /** Back to the grid. An unrevealed award's votes close; its guesses come back if it's reopened. */
  backToGrid() {
    this._show.close();
    this._screen = { kind: 'grid' };
    this._isShowingChart = false;
  }

  /** Resets a tile and takes back its points. On that award's own screen, votes reopen right away. */
  runAgain(awardID: string) {
    this._show.runAgain(awardID);
    if (this._screen.kind === 'award' && this._screen.id === awardID) {
      this._show.open(awardID);
      this._isShowingChart = false;
    }
  }

  /** Shows or leaves out the Server Mosts column. Leaving it out while one of its tiles is on stage goes back to the grid.
   *  Revealed Mosts tiles stay revealed for when the column comes back. */
  setIncludesServerMosts(includes: boolean) {
    this._show.includesServerMosts = includes;
    if (this._screen.kind === 'award' && !this._show.tile(this._screen.id)) this._screen = { kind: 'grid' };
  }

  /** When the rare awards show their share of the total. Takes effect on the stage right away. */
  setRareShares(rule: RareRule) {
    this._show.shares.rareRule = rule;
  }

  /** The stage's Space key: reveal, then back to the grid; in the finale, the next slide. */
  advance() {
    switch (this._screen.kind) {
      case 'grid': case 'scoreboard': break;
      case 'award':
        if (this.currentTile?.state === 'predicting') this.reveal(); else this.backToGrid();
        break;
      case 'haiku': {
        const index = this._screen.index;
        if (index + 1 < this.finaleHaikus.length) this._screen = { kind: 'haiku', index: index + 1 };
        else if (this.hasScoreboard) this._screen = { kind: 'scoreboard' };
        break;
      }
    }
  }

  /** The previous finale slide. */
  previous() {
    if (this._screen.kind === 'haiku' && this._screen.index > 0) this._screen = { kind: 'haiku', index: this._screen.index - 1 };
    else if (this._screen.kind === 'scoreboard' && this.finaleHaikus.length > 0) this._screen = { kind: 'haiku', index: this.finaleHaikus.length - 1 };
  }

  // MARK: Predictions

  /** A prediction the host typed in for someone, read the same way as a chat message.
   *  Returns who it now counts for (a winner round) or the number read (a number round), or undefined when it didn't count. */
  enterPrediction(voterID: string, text: string, date: number = Date.now()): string | undefined {
    if (!this._show.receive(voterID, text, date)) return undefined;
    const pick = this._show.votes.get(voterID);
    if (pick !== undefined) return this._show.name(pick);
    const guess = this._show.numberGuesses.get(voterID);
    return guess === undefined ? undefined : formatValue(guess);
  }

  /** Chat messages read from the vote channel for `awardID`, oldest first. Ignored unless that award is still taking
   *  predictions. Returns how many counted. */
  receive(messages: ChatMessage[], awardID: string): number {
    if (this._show.votingAward !== awardID) return 0;
    return messages.filter((m) => this._show.receive(m.authorID, m.content, m.date, m.authorName)).length;
  }

  /** Whether `change` would reveal the award taking predictions, so the channel can be read one last time first. */
  reveals(change: (session: ShowSession) => void): boolean {
    const awardID = this._show.predicting;
    if (awardID === null) return false;
    const after = this.clone();
    change(after);
    return after.show.tile(awardID)?.state === 'revealed';
  }

  // MARK: Finale

  /** The picked haikus in the order they'll play. */
  get finaleHaikus(): Haiku[] {
    return this.pickedHaikuIDs.flatMap((id) => this.haikus.filter((h) => h.messageID === id).slice(0, 1));
  }

  get currentHaiku(): Haiku | undefined {
    return this._screen.kind === 'haiku' ? this.finaleHaikus[this._screen.index] : undefined;
  }

  isPicked(haikuID: string) { return this.pickedHaikuIDs.includes(haikuID); }

  toggleHaiku(haikuID: string) {
    const index = this.pickedHaikuIDs.indexOf(haikuID);
    if (index >= 0) this.pickedHaikuIDs.splice(index, 1);
    else this.pickedHaikuIDs.push(haikuID);
  }

  /** Whether anyone voted on a revealed award. With no votes the whole show, the finale skips the empty scoreboard. */
  get hasScoreboard() { return this._show.scoreboard.length > 0; }

  /** Whether the scoreboard screen is up with nothing to score, so the stage shows "That's a wrap!" instead.
   *  Only reached by starting a finale with no picked haikus and no votes. */
  get isWrapScreen() { return this._screen.kind === 'scoreboard' && !this.hasScoreboard; }

  /** What the host's Finale button will play, for its help text. */
  get finalePlan(): string {
    const count = this.finaleHaikus.length;
    const haikus = `Plays ${count} ${count === 1 ? 'haiku' : 'haikus'}`;
    const scoreboard = this.hasScoreboard;
    if (count > 0 && scoreboard) return `${haikus}, then the prediction scoreboard.`;
    if (count > 0) return `${haikus}, then ends the show.`;
    if (scoreboard) return 'Shows the prediction scoreboard.';
    return 'Ends the show on a “That\'s a wrap!” screen. Pick haikus below, or get votes on a revealed award, to show more.';
  }

  /** Whether the stage is on the finale's last slide, so there's no Next. */
  get isLastSlide(): boolean {
    switch (this._screen.kind) {
      case 'scoreboard': return true;
      case 'haiku': return this._screen.index + 1 >= this.finaleHaikus.length && !this.hasScoreboard;
      default: return false;
    }
  }

  /** Closes votes and starts the finale: the first haiku slide, or the scoreboard when none are picked.
   *  With no haikus and no votes, the scoreboard screen shows "That's a wrap!" instead of an empty table. */
  startFinale() {
    this._show.close();
    this._screen = this.finaleHaikus.length === 0 ? { kind: 'scoreboard' } : { kind: 'haiku', index: 0 };
  }

  // MARK: Status

  /** What's on stage, for the host's control page. */
  get status(): string {
    switch (this._screen.kind) {
      case 'grid': return 'The grid';
      case 'award': {
        const tile = this.currentTile;
        if (!tile) return 'The grid';
        const title = `${tile.award.emoji} ${tile.award.name}`;
        const show = this._show;
        switch (tile.state) {
          case 'predicting': {
            if (show.isVotingStopped) {
              const kept = show.guessMode === 'number' ? show.numberGuesses.size : show.votes.size;
              const noun = show.guessMode === 'number' ? (kept === 1 ? 'guess' : 'guesses') : (kept === 1 ? 'vote' : 'votes');
              return `${title}: voting stopped (${kept} ${noun} kept)`;
            }
            if (!show.isVotingOpen) return `${title}: voting not open yet`;
            if (show.guessMode === 'number') {
              const guesses = show.numberGuesses.size;
              return `${title}: taking number guesses (${guesses} ${guesses === 1 ? 'guess' : 'guesses'})`;
            }
            const votes = show.votes.size;
            return `${title}: taking predictions (${votes} ${votes === 1 ? 'vote' : 'votes'})`;
          }
          case 'revealed': return `${title}: revealed`;
          case 'notRun': return title;
        }
        break;
      }
      case 'haiku': return `Finale: haiku ${this._screen.index + 1} of ${this.finaleHaikus.length}`;
      case 'scoreboard': return this.isWrapScreen ? "Finale: that's a wrap" : 'Finale: scoreboard';
    }
    return 'The grid';
  }
}
