// One saved server's archive plus everything computed from it, minus omitted people. Ported from ServerResults in RecapModel.swift.
import type { ArchivedUser, Entry, Haiku, Leaderboard, ServerArchive } from './types';
import { formerMemberIDs, nsfwChannelIDs, omitting } from './types';
import * as Stats from './recapStats';
import {
  AFTER_HOURS_AWARDS, ALL_AWARDS, type Award, type AwardSettings, MENTIONS_RECEIVED_BOARD_ID, MOST_LIKED_BOARD_ID,
  csv, defaultAwardSettings, visibility, winner,
} from './awards';
import {
  AwardExamples, type Example, type LikeRule, type LikedMessage, Mentioners, MostLiked, type ReactionOption,
  canCountPeople, defaultLikeRule, reactionOptions,
} from './likes';
import { AwardShow } from './awardShow';
import { type RareRule, ShareOfTotal, defaultRareRule } from './shareOfTotal';
import { type ScoringSettings, defaultScoringSettings } from './scoring';
import { ShowBalance, type Suggestion, suggestion } from './showBalance';

export interface UserInfo {
  id: string;
  name: string;
  isBot: boolean;
  avatarURL?: string;
}

export interface ChannelInfo {
  id: string;
  name: string;
  status: string;
  messageCount: number;
  isNSFW: boolean;
}

/** Everything the window needs to draw one server. Plain data, so it can cross from the worker to the window. */
export interface ResultsSnapshot {
  guildID: string;
  guildName: string;
  lastUpdated: number;
  messageCount: number;
  includesReactors: boolean;
  users: UserInfo[];
  channels: ChannelInfo[];
  boards: Leaderboard[];
  afterHoursBoards: Leaderboard[];
  haikus: Haiku[];
  omitted: string[];
  omitsFormerMembers: boolean;
  formerMemberCount: number | null;
  awardSettings: AwardSettings;
  shownAwardIDs: string[];
  nsfwOverride: string[] | null;
  nsfwChannelIDs: string[];
  likeRule: LikeRule;
  canCountPeople: boolean;
  reactionOptions: ReactionOption[];
  likedPreview: LikedMessage[];
}

export interface AwardDetails {
  topMentioners: Entry[];
  likedMessages: LikedMessage[];
  matches: { winner: Entry; matches: Example[] }[];
}

export function avatarURL(user: ArchivedUser, guildID: string): string | undefined {
  if (user.guildAvatarHash) return `https://cdn.discordapp.com/guilds/${guildID}/users/${user.id}/avatars/${user.guildAvatarHash}.png?size=64`;
  if (user.avatarHash) return `https://cdn.discordapp.com/avatars/${user.id}/${user.avatarHash}.png?size=64`;
  return undefined;
}

export interface ResultsSettings {
  omitted: Set<string>;
  omitsFormerMembers: boolean;
  nsfwOverride: Set<string> | null;
  awardSettings: AwardSettings;
  likeRule: LikeRule;
}

export class ServerResults {
  private allBoards: Leaderboard[];
  private allHaikus: Haiku[];
  private allAfterHoursBoards: Leaderboard[] = [];
  private mentioners: Mentioners;
  private examples: AwardExamples;
  private mostLiked!: MostLiked;
  private canCount: boolean;
  private options: ReactionOption[];

  omitted: Set<string>;
  omitsFormerMembers: boolean;
  nsfwOverride: Set<string> | null = null;
  awardSettings: AwardSettings;
  likeRule: LikeRule;

  boards: Leaderboard[] = [];
  afterHoursBoards: Leaderboard[] = [];
  haikus: Haiku[] = [];
  private shareTotals = new ShareOfTotal();

  constructor(readonly archive: ServerArchive, settings: Partial<ResultsSettings> = {}) {
    this.allBoards = Stats.leaderboards(archive);
    this.allHaikus = Stats.haikus(archive);
    this.mentioners = new Mentioners(archive);
    this.examples = new AwardExamples(archive);
    this.canCount = canCountPeople(archive);
    this.options = reactionOptions(archive).slice(0, 60);
    this.omitted = settings.omitted ?? new Set();
    this.omitsFormerMembers = settings.omitsFormerMembers ?? false;
    this.awardSettings = settings.awardSettings ?? defaultAwardSettings();
    this.likeRule = settings.likeRule ?? defaultLikeRule();
    this.setNSFWChannels(settings.nsfwOverride ?? null);
  }

  get nsfwChannelIDs() { return nsfwChannelIDs(this.archive, this.nsfwOverride); }

  /** Everyone left out of the results: the host's picks, plus former members if those are hidden too. */
  get hidden(): Set<string> {
    if (!this.omitsFormerMembers) return this.omitted;
    return new Set([...this.omitted, ...formerMemberIDs(this.archive)]);
  }

  setOmitted(ids: Set<string>) {
    this.omitted = ids;
    const hidden = this.hidden;
    this.boards = [...this.allBoards, this.mostLiked.board()].map((b) => omitting(b, hidden));
    this.haikus = this.allHaikus.filter((h) => !hidden.has(h.authorID));
    this.afterHoursBoards = this.allAfterHoursBoards.map((b) => omitting(b, hidden));
    // Totals come from the boards before hidden people are taken out, so hidden people still count.
    this.shareTotals = new ShareOfTotal([...this.allBoards, ...this.allAfterHoursBoards]);
  }

  // MARK: The award show

  /** Each winner's share of the server-wide total, hidden people counted, with this rule for the rare awards. */
  shares(rareRule: RareRule = defaultRareRule()): ShareOfTotal {
    return this.shareTotals.withRareRule(rareRule);
  }

  /** A fresh awards show with this server's awards, cut settings, and hidden people. After Hours tiles are on when the
   *  server has NSFW channels, as in the sidebar. `maxAwardsPerPerson` is the host's limit for the show only (null =
   *  none); the sidebar keeps the true winners. `rareShares` is when the rare awards show their share of the total.
   *  `scoring` is how the rate-able awards are scored. No Server Mosts or GIFs yet: the Windows port doesn't compute them. */
  makeShow(hostID: string, maxAwardsPerPerson: number | null = null, rareShares: RareRule = defaultRareRule(),
    scoring: ScoringSettings = defaultScoringSettings()): AwardShow {
    const show = new AwardShow({
      boards: this.boards, afterHoursBoards: this.afterHoursBoards, users: this.archive.users, hidden: this.hidden, hostID,
      awardSettings: this.awardSettings, awards: [...ALL_AWARDS, ...AFTER_HOURS_AWARDS], maxAwardsPerPerson,
      mentioners: this.mentioners, mostLiked: this.mostLiked, shares: this.shares(rareShares), scoring, examples: this.examples,
    });
    show.includesAfterHours = this.nsfwChannelIDs.size > 0;
    return show;
  }

  /** The dry run: this server's show under these settings, built by the same `makeShow` that starts the real one. */
  balance(scoring: ScoringSettings, maxAwards: number | null): ShowBalance {
    return ShowBalance.of(this.makeShow('', maxAwards, defaultRareRule(), scoring));
  }

  /** The suggested settings for a lopsided show, or undefined when these settings already spread it out. About 15
   *  dry runs, so it runs in the results worker, off the window's thread. */
  suggestion(scoring: ScoringSettings, maxAwards: number | null): Suggestion | undefined {
    return suggestion(scoring, maxAwards, (s, m) => this.balance(s, m));
  }

  setOmitsFormerMembers(omits: boolean) {
    this.omitsFormerMembers = omits;
    this.setOmitted(this.omitted);
  }

  setNSFWChannels(override: Set<string> | null) {
    this.nsfwOverride = override;
    this.examples.nsfwChannels = this.nsfwChannelIDs;
    this.mostLiked = new MostLiked(this.archive, this.likeRule, this.nsfwChannelIDs);
    this.allAfterHoursBoards = Stats.afterHoursBoards(this.archive, this.nsfwChannelIDs);
    this.setOmitted(this.omitted);
  }

  setLikeRule(rule: LikeRule) {
    this.likeRule = rule;
    this.mostLiked = new MostLiked(this.archive, rule, this.nsfwChannelIDs);
    this.setOmitted(this.omitted);
  }

  setAwardSettings(settings: AwardSettings) {
    this.awardSettings = settings;
  }

  private get everyBoard() { return [...this.boards, ...this.afterHoursBoards]; }

  details(awardID: string): AwardDetails {
    const award = [...ALL_AWARDS, ...AFTER_HOURS_AWARDS].find((a) => a.id === awardID);
    const board = award && this.everyBoard.find((b) => b.id === award.boardID);
    const empty: AwardDetails = { topMentioners: [], likedMessages: [], matches: [] };
    if (!award || !board) return empty;
    const best = winner(award, [board]);
    if (!best) return empty;
    const details = { ...empty };
    if (award.boardID === MENTIONS_RECEIVED_BOARD_ID && best.people[0]) {
      details.topMentioners = this.mentioners.top(best.people[0], this.hidden);
    }
    if (award.boardID === MOST_LIKED_BOARD_ID) {
      const top = board.entries[0]?.value;
      details.likedMessages = board.entries.filter((e) => e.value === top)
        .map((e) => this.mostLiked.message(e.id)).filter((m): m is LikedMessage => !!m);
    }
    details.matches = board.entries.filter((e) => e.value === best.value)
      .map((w) => ({ winner: w, matches: this.examples.matches(award.boardID, w) }))
      .filter((g) => g.matches.length > 0);
    return details;
  }

  csv(minMessages: number): string {
    return csv(this.boards, ALL_AWARDS, minMessages);
  }

  snapshot(): ResultsSnapshot {
    const a = this.archive;
    const nsfw = this.nsfwChannelIDs;
    const every = this.everyBoard;
    const shown = (list: Award[]) => list.filter((x) => visibility(x, every, this.awardSettings).kind === 'shown').map((x) => x.id);
    return {
      guildID: a.guildID,
      guildName: a.guildName,
      lastUpdated: a.lastUpdated,
      messageCount: a.messages.length,
      includesReactors: a.includesReactors,
      users: Object.values(a.users).map((u) => ({ id: u.id, name: u.displayName, isBot: u.isBot, avatarURL: avatarURL(u, a.guildID) })),
      channels: a.channels.map((c) => ({ id: c.id, name: c.name, status: c.status, messageCount: c.messageCount, isNSFW: c.isNSFW })),
      boards: this.boards,
      afterHoursBoards: this.afterHoursBoards,
      haikus: this.haikus,
      omitted: Array.from(this.omitted),
      omitsFormerMembers: this.omitsFormerMembers,
      formerMemberCount: a.memberIDs ? formerMemberIDs(a).size : null,
      awardSettings: this.awardSettings,
      shownAwardIDs: [...shown(ALL_AWARDS), ...shown(AFTER_HOURS_AWARDS)],
      nsfwOverride: this.nsfwOverride ? Array.from(this.nsfwOverride) : null,
      nsfwChannelIDs: Array.from(nsfw),
      likeRule: this.likeRule,
      canCountPeople: this.canCount,
      reactionOptions: this.options,
      likedPreview: this.mostLiked.top(5, this.hidden),
    };
  }
}
