// Each server's running awards show, kept in the results worker beside its results. The host page and the stage
// window send actions here and get back a snapshot to draw. Ported from the show half of RecapModel.swift (startShow,
// updateShow, stand by, and reading votes from chat); slide posting and winner roles aren't in the Windows port.
import type { ArchiveStore } from '../core/store';
import type { ServerResults } from '../core/results';
import { ShowSession } from '../core/showSession';
import { type ShowSnapshot, showSnapshot } from '../core/showSnapshot';
import type { GuessMode } from '../core/showTile';
import { VotePoller } from '../core/votePoller';
import { DiscordClient } from '../core/discord';
import type { RareRule } from '../core/shareOfTotal';
import type { ScoringSettings } from '../core/scoring';
import { suggestionHeadline, suggestionSummary } from '../core/showBalance';

/** A change the host page or the stage asks for, by the `ShowSession` method's name. */
export type ShowAction =
  | { kind: 'select'; id: string } | { kind: 'runAgain'; id: string } | { kind: 'toggleHaiku'; id: string }
  | { kind: 'setGuessMode'; mode: GuessMode } | { kind: 'enterPrediction'; voterID: string; text: string }
  | { kind: 'showChart' | 'hideChart' | 'openVoting' | 'stopVoting' | 'restartVoting' | 'reveal' | 'backToGrid'
      | 'advance' | 'previous' | 'startFinale' };

/** The host's setup for one server, as the Settings pane shows it. */
export interface ShowSettings {
  hostID: string | null;
  voteChannelID: string | null;
  maxAwardsPerPerson: number | null;
  rareShares: RareRule;
  scoring: ScoringSettings;
}

export interface SuggestionView {
  headline: string;
  summary: string;
  scoring: ScoringSettings;
  maxAwards: number | null;
  suggestsMax: boolean;
}

interface Running {
  session: ShowSession;
  poller: VotePoller | null;
}

export class ShowHost {
  private shows = new Map<string, Running>();
  /** Servers whose stage shows "Please stand by" over whatever's on it. Kept in memory only. */
  private standingBy = new Set<string>();
  private token = '';

  /** `push` sends a snapshot to the windows when the show changes on its own: votes coming in, or a reveal that
   *  waited on its last read of the vote channel. */
  constructor(private store: ArchiveStore, private results: (guildID: string) => ServerResults,
    private push: (guildID: string, snapshot: ShowSnapshot | null) => void) {}

  setToken(token: string) {
    this.token = token.trim();
    for (const guildID of this.shows.keys()) this.syncVotePoller(guildID);
  }

  snapshot(guildID: string): ShowSnapshot | null {
    const running = this.shows.get(guildID);
    if (!running) return null;
    const poller = running.poller;
    return showSnapshot(guildID, running.session, this.standingBy.has(guildID), poller?.state === 'finishing',
      poller && poller.state !== 'stopped' ? poller.status : undefined);
  }

  /** The stage's music and "Starting soon" before a show starts still need to know about Stand by. */
  isStandingBy(guildID: string) { return this.standingBy.has(guildID); }

  /** Starts (or restarts) a server's awards show from its current results, settings, host, and max awards per person. */
  start(guildID: string): ShowSnapshot | null {
    const results = this.results(guildID);
    const show = results.makeShow(this.store.showHostID(guildID) ?? '', this.store.maxAwardsPerPerson(guildID),
      this.store.rareShareRule(guildID), this.store.scoringSettings(guildID));
    this.shows.get(guildID)?.poller?.stop();
    this.shows.set(guildID, { session: new ShowSession(show, results.haikus), poller: null });
    this.syncVotePoller(guildID);
    return this.snapshot(guildID);
  }

  /** Puts "Please stand by" up on the stage, or takes it down so the stage is back where it was. */
  setStandingBy(guildID: string, on: boolean) {
    if (on) this.standingBy.add(guildID); else this.standingBy.delete(guildID);
    return this.snapshot(guildID);
  }

  /** Changes a running show in place. A change that reveals an award whose votes are being read from chat waits for
   *  one last read of the channel first, so votes from the final seconds count; that read is capped at a second.
   *  Returns the snapshot, and for a typed prediction who it counted for. */
  update(guildID: string, action: ShowAction): { snapshot: ShowSnapshot | null; matched?: string } {
    const running = this.shows.get(guildID);
    if (!running) return { snapshot: null };
    const { session, poller } = running;
    const change = (s: ShowSession) => apply(s, action);
    if (poller && poller.awardID === session.show.votingAward && poller.state !== 'stopped' && session.reveals(change)) {
      if (poller.state !== 'listening') return { snapshot: this.snapshot(guildID) }; // Already revealing.
      const finishing = poller.finish().then(() => {
        const now = this.shows.get(guildID);
        if (now?.session !== session) return;
        session.reveal();
        this.syncVotePoller(guildID);
        this.push(guildID, this.snapshot(guildID));
      });
      void finishing;
      return { snapshot: this.snapshot(guildID) };
    }
    const matched = apply(session, action);
    this.syncVotePoller(guildID);
    return { snapshot: this.snapshot(guildID), matched };
  }

  // MARK: Settings

  settings(guildID: string): ShowSettings {
    return {
      hostID: this.store.showHostID(guildID),
      voteChannelID: this.store.voteChannelID(guildID),
      maxAwardsPerPerson: this.store.maxAwardsPerPerson(guildID),
      rareShares: this.store.rareShareRule(guildID),
      scoring: this.store.scoringSettings(guildID),
    };
  }

  /** Saves one setting. The vote channel and rare shares reach a running show right away; the rest wait for
   *  Restart Show, as on the Mac. */
  saveSetting(guildID: string, change: Partial<ShowSettings>): ShowSettings {
    if ('hostID' in change) this.store.saveShowHostID(guildID, change.hostID ?? null);
    if ('maxAwardsPerPerson' in change) this.store.saveMaxAwardsPerPerson(guildID, change.maxAwardsPerPerson ?? null);
    if (change.scoring) this.store.saveScoringSettings(guildID, change.scoring);
    if (change.rareShares) {
      this.store.saveRareShareRule(guildID, change.rareShares);
      this.shows.get(guildID)?.session.setRareShares(change.rareShares);
    }
    if ('voteChannelID' in change) {
      const id = change.voteChannelID?.trim();
      this.store.saveVoteChannelID(guildID, id ? id : null);
      this.syncVotePoller(guildID);
    }
    if (this.shows.has(guildID)) this.push(guildID, this.snapshot(guildID));
    return this.settings(guildID);
  }

  /** The suggested settings when the show would be lopsided under the saved ones, or null. About 15 dry runs. */
  suggestion(guildID: string): SuggestionView | null {
    const s = this.results(guildID).suggestion(this.store.scoringSettings(guildID), this.store.maxAwardsPerPerson(guildID));
    return s ? { headline: suggestionHeadline(s), summary: suggestionSummary(s), scoring: s.scoring, maxAwards: s.maxAwards, suggestsMax: s.suggestsMax } : null;
  }

  // MARK: Reading votes from chat

  /** Reads chat while an award takes predictions in a picked channel, and stops otherwise. */
  private syncVotePoller(guildID: string) {
    const running = this.shows.get(guildID);
    if (!running) return;
    const awardID = running.session.show.votingAward;
    const channelID = this.store.voteChannelID(guildID);
    const current = running.poller;
    if (current && current.state !== 'stopped' && current.awardID === awardID && current.channelID === channelID) return;
    // A poller finishing its last read before a reveal is left to finish; the reveal syncs again after.
    if (current?.state === 'finishing') return;
    current?.stop();
    running.poller = null;
    if (!awardID || !channelID || !this.token) return;
    const client = new DiscordClient(this.token);
    const name = this.results(guildID).archive.channels.find((c) => c.id === channelID)?.name ?? channelID;
    const poller = new VotePoller(channelID, name, awardID, Date.now(), (id, after) => client.messagesAfter(id, after), (messages) => {
      const now = this.shows.get(guildID);
      if (!now || now.poller !== poller) return;
      if (now.session.receive(messages, awardID) > 0) this.push(guildID, this.snapshot(guildID));
    });
    running.poller = poller;
    poller.start();
    // Status lines change as reads succeed or fail; send them now and then while the poller runs.
    const tick = setInterval(() => {
      if (running.poller !== poller || poller.state === 'stopped') { clearInterval(tick); return; }
      this.push(guildID, this.snapshot(guildID));
    }, 4_000);
  }
}

/** Runs one action on the session. Returns who a typed prediction counted for. */
function apply(s: ShowSession, a: ShowAction): string | undefined {
  switch (a.kind) {
    case 'select': s.select(a.id); break;
    case 'runAgain': s.runAgain(a.id); break;
    case 'toggleHaiku': s.toggleHaiku(a.id); break;
    case 'setGuessMode': s.setGuessMode(a.mode); break;
    case 'enterPrediction': return s.enterPrediction(a.voterID, a.text);
    case 'showChart': s.showChart(); break;
    case 'hideChart': s.hideChart(); break;
    case 'openVoting': s.openVoting(); break;
    case 'stopVoting': s.stopVoting(); break;
    case 'restartVoting': s.restartVoting(); break;
    case 'reveal': s.reveal(); break;
    case 'backToGrid': s.backToGrid(); break;
    case 'advance': s.advance(); break;
    case 'previous': s.previous(); break;
    case 'startFinale': s.startFinale(); break;
  }
  return undefined;
}
