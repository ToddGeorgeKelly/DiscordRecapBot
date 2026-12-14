// Ported from the Mac app's AwardCapTests, SpotlightTests, ShareOfTotalTests, RateBoardTests, and ScoringModeTests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { applyCap, contest as capContest, type CapOutcome, type Contest } from '../src/core/awardCap';
import { swapped, type SpotlightContest } from '../src/core/spotlight';
import {
  type CustomAwardRule, type RareRule, RARE_BOARD_IDS, ShareOfTotal, customPhrase, defaultRareRule, outOfText, percentText, phraseFor,
} from '../src/core/shareOfTotal';
import {
  RATEABLE_AWARD_IDS, captionText, detailText, isRateable, numeratorBoardID, rateBoardFor, rateLeaderboard, rowEntry, valueText,
} from '../src/core/rateBoard';
import { type ScoringMode, type ScoringSettings, activeSpotlight, defaultScoringSettings, usesRates, usesTotals } from '../src/core/scoring';
import { AwardShow } from '../src/core/awardShow';
import { everyWinner, mainWinners, sideLines, sides, type Tile } from '../src/core/showTile';
import { ALL_AWARDS, type AwardSettings, type Pick, defaultAwardSettings } from '../src/core/awards';
import { ArchiveStore } from '../src/core/store';
import { ServerResults } from '../src/core/results';
import { ShowSession } from '../src/core/showSession';
import { leaderboards, sorted } from '../src/core/recapStats';
import { omitting, type ArchivedAttachment, type ArchivedMessage, type ArchivedUser, type Category, type Leaderboard, type ServerArchive } from '../src/core/types';

// MARK: Fixtures (AwardShowTests, RecapStatsTests, ScoringModeTests)

const capitalized = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

function board(id: string, values: [string, number][], category: Category = 'Activity'): Leaderboard {
  return { id, title: id, blurb: '', category, entries: values.map(([p, v]) => ({ id: p, label: capitalized(p), value: v, people: [p] })) };
}

function pairBoard(id: string, values: [string[], number][]): Leaderboard {
  return {
    id, title: id, blurb: '', category: 'Pairs',
    entries: values.map(([people, v]) => ({ id: people.join('+'), label: people.map(capitalized).join(' & '), value: v, people })),
  };
}

function gameUsers(): Record<string, ArchivedUser> {
  const users: Record<string, ArchivedUser> = {};
  for (const name of ['alice', 'bob', 'carl', 'dana', 'eve', 'fred', 'gina', 'host']) {
    users[name] = { id: name, displayName: capitalized(name), isBot: false };
  }
  users.robo = { id: 'robo', displayName: 'Robo', isBot: true };
  return users;
}

/** 2026-03-04 (a Wednesday) at the given UTC hour. */
const wednesday = (hour: number) => (1_772_582_400 + hour * 3600) * 1000;

function message(id: string, author: string, content = 'hello there',
  { mentions = [] as string[], replyTo = undefined as string | undefined, files = [] as ArchivedAttachment[] } = {}): ArchivedMessage {
  return {
    id, channelID: 'general', authorID: author, timestamp: wednesday(12), content, attachmentCount: 0, stickerCount: 0,
    mentionedUserIDs: mentions, replyToAuthorID: replyTo, isEdited: false, isPinned: false, reactions: [], attachments: files, embeds: [],
  };
}

function archive(messages: ArchivedMessage[], users = ['alice', 'bob', 'carl']): ServerArchive {
  return {
    guildID: 'g', guildName: 'Test Server', rangeStart: wednesday(0), rangeEnd: wednesday(0) + 86400_000 * 365,
    users: Object.fromEntries(users.map((u) => [u, { id: u, displayName: capitalized(u), isBot: false }])),
    channels: [{ id: 'general', name: 'general', status: 'complete', messageCount: 0, isNSFW: false }],
    messages, includesReactors: false, lastUpdated: wednesday(0),
  };
}

const findBoard = (id: string, boards: Leaderboard[]) => boards.find((b) => b.id === id)!;
const valueOf = (label: string, b: Leaderboard) => b.entries.find((e) => e.label === label)?.value;

const tempStore = () => new ArchiveStore(fs.mkdtempSync(path.join(os.tmpdir(), 'showRules-')));

const scoring = (s: Partial<ScoringSettings> = {}): ScoringSettings => ({ ...defaultScoringSettings(), ...s });

const ids = (entries: { id: string }[] | undefined) => entries?.map((e) => e.id);

// MARK: AwardCapTests

const contest = (awardID: string, values: [string, number][], pick: Pick = 'most'): Contest =>
  capContest(awardID, pick, board(awardID, values).entries);

const pairContest = (awardID: string, values: [string[], number][]): Contest => capContest(awardID, 'most', pairBoard(awardID, values).entries);

const winners = (o: CapOutcome) => Object.fromEntries([...o.winners].map(([k, v]) => [k, v.map((e) => e.id)]));
const leftOut = (o: CapOutcome) => Object.fromEntries([...o.leftOut].map(([k, v]) => [k, [...v].sort()]));

test('AwardCap.noLimitKeepsTheTrueWinners', () => {
  const contests = [contest('a', [['alice', 10], ['bob', 5]]), contest('b', [['alice', 3], ['bob', 1]])];
  for (const limit of [null, 0]) {
    const outcome = applyCap(contests, limit);
    assert.deepEqual(winners(outcome), { a: ['alice'], b: ['alice'] });
    assert.equal(outcome.capped.length, 0);
    assert.equal(outcome.leftOut.size, 0);
  }
});

test('AwardCap.aCappedPersonKeepsTheAwardsTheyLeadMostClearly', () => {
  const outcome = applyCap([
    contest('a', [['alice', 100], ['bob', 50]]), // leads by 50%
    contest('b', [['alice', 100], ['bob', 90]]), // leads by 10%
    contest('c', [['alice', 10], ['carl', 1]]), // leads by 90%
  ], 2);
  assert.deepEqual(winners(outcome), { a: ['alice'], b: ['bob'], c: ['alice'] });
  assert.deepEqual(leftOut(outcome), { b: ['alice'] });
  assert.deepEqual(outcome.capped, [{ id: 'alice', kept: 2, wouldWin: 3 }]);
});

test('AwardCap.anOutrightWinIsTheBiggestLead', () => {
  const outcome = applyCap([contest('a', [['alice', 10], ['bob', 1]]), contest('b', [['alice', 2]])], 1);
  assert.deepEqual(winners(outcome), { a: ['bob'], b: ['alice'] });
});

test('AwardCap.leastAwardsMeasureTheLeadFromTheBottom', () => {
  const outcome = applyCap([
    contest('most', [['alice', 100], ['bob', 50]]), // 50% lead
    contest('least', [['bob', 10], ['alice', 2], ['carl', 0]], 'least'), // 2 vs 10: 80% lead, zero skipped
  ], 1);
  assert.deepEqual(winners(outcome), { most: ['bob'], least: ['alice'] });
});

test('AwardCap.aPassedLeastAwardSkipsZerosUnlessZeroCanWin', () => {
  const outcome = applyCap([
    contest('keep', [['alice', 10]]),
    contest('least', [['bob', 5], ['alice', 1], ['carl', 0]], 'least'),
    contest('zero', [['bob', 5], ['alice', 1], ['carl', 0]], 'leastAllowingZero'),
  ], 1);
  assert.deepEqual(winners(outcome).least, ['bob']);
  assert.deepEqual(winners(outcome).zero, ['carl']);
});

test('AwardCap.aPassedAwardCanPushTheNextPersonOverTheCapToo', () => {
  const outcome = applyCap([
    contest('a', [['alice', 10], ['bob', 9], ['carl', 5]]),
    contest('b', [['alice', 10], ['dana', 1]]),
    contest('c', [['bob', 4]]),
  ], 1);
  // Alice keeps b (90% lead), a passes to Bob, who keeps c (outright), so a passes on to Carl.
  assert.deepEqual(winners(outcome), { a: ['carl'], b: ['alice'], c: ['bob'] });
  assert.deepEqual(leftOut(outcome), { a: ['alice', 'bob'] });
  assert.deepEqual([...outcome.capped].sort((x, y) => x.id.localeCompare(y.id)),
    [{ id: 'alice', kept: 1, wouldWin: 2 }, { id: 'bob', kept: 1, wouldWin: 2 }]);
});

test('AwardCap.equalLeadsBreakOnGridOrder', () => {
  const outcome = applyCap([contest('first', [['alice', 10], ['bob', 5]]), contest('second', [['alice', 10], ['carl', 5]])], 1);
  assert.deepEqual(winners(outcome), { first: ['alice'], second: ['carl'] });
});

test('AwardCap.aSharedWinCountsForEachTiedPersonAndHasNoLead', () => {
  const outcome = applyCap([
    contest('tie', [['alice', 10], ['bob', 10], ['carl', 1]]),
    contest('solo', [['alice', 5], ['dana', 1]]),
  ], 1);
  // Alice is at 2 with the tie; the tie is no lead at all, so it goes and Bob holds it alone.
  assert.deepEqual(winners(outcome), { tie: ['bob'], solo: ['alice'] });
  assert.deepEqual(outcome.capped, [{ id: 'alice', kept: 1, wouldWin: 2 }]);
});

test('AwardCap.aPairWinCountsTowardBothPeople', () => {
  const outcome = applyCap([
    pairContest('duo', [[['alice', 'bob'], 12], [['carl', 'dana'], 4]]),
    contest('a', [['alice', 10], ['eve', 5]]),
    contest('b', [['bob', 10], ['fred', 9]]),
  ], 1);
  assert.deepEqual(winners(outcome), { duo: ['alice+bob'], a: ['eve'], b: ['fred'] });
});

test('AwardCap.aPairWithACappedPersonPassesToTheNextPair', () => {
  const outcome = applyCap([contest('a', [['alice', 10]]), pairContest('duo', [[['alice', 'bob'], 12], [['carl', 'dana'], 4]])], 1);
  assert.deepEqual(winners(outcome), { a: ['alice'], duo: ['carl+dana'] });
  assert.deepEqual(leftOut(outcome), { duo: ['alice'] });
});

test('AwardCap.aPairAwardOnePartnerKeptIsKeptByTheOtherToo', () => {
  const outcome = applyCap([
    contest('a', [['alice', 3], ['bob', 2], ['carl', 1]]), // Alice leads by 33%
    contest('b', [['bob', 4], ['eve', 1]]), // Bob leads by 75%
    pairContest('jinx', [[['alice', 'bob'], 2], [['carl', 'dana'], 1]]), // the pair leads by 50%
  ], 1);
  // Alice keeps jinx. Bob leads b more clearly, but keeps jinx rather than taking it away from her.
  assert.deepEqual(winners(outcome), { a: ['carl'], b: ['eve'], jinx: ['alice+bob'] });
  assert.equal(outcome.capped.find((c) => c.id === 'alice')?.kept, 1);
  assert.equal(outcome.capped.find((c) => c.id === 'bob')?.kept, 1);
});

test('AwardCap.anAwardWhereEveryoneWithDataIsCappedIsCut', () => {
  const outcome = applyCap([contest('a', [['alice', 10]]), contest('b', [['alice', 5], ['carl', 0]])], 1);
  assert.deepEqual(winners(outcome), { a: ['alice'] });
  assert.deepEqual(outcome.capped, [{ id: 'alice', kept: 1, wouldWin: 2 }]);
});

function cappedShow(limit: number | null, settings: AwardSettings = defaultAwardSettings()): AwardShow {
  return new AwardShow({
    boards: [
      board('messages', [['alice', 50], ['bob', 40], ['carl', 10]]), // yapper: 20% lead
      board('averageLength', [['alice', 40], ['bob', 4], ['carl', 2]]), // novelist: 90% lead
      board('weekend', [['alice', 9], ['carl', 3]]), // weekend: 67% lead
    ],
    afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host', awardSettings: settings, maxAwardsPerPerson: limit,
  });
}

test('AwardCap.theShowPassesAwardsOnAndLeavesTheCappedPersonOut', () => {
  const show = cappedShow(2);
  assert.deepEqual(ids(show.tile('novelist')?.winners), ['alice']);
  assert.deepEqual(ids(show.tile('weekend')?.winners), ['alice']);
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['bob']);
  assert.deepEqual(ids(show.runnersUp('yapper')), ['carl'], "the capped person isn't a runner-up");
  assert.deepEqual(show.cappedPeople, ['Alice: kept 2 of 3']);
});

test('AwardCap.aPredictionForTheCappedPersonIsWrong', () => {
  const show = cappedShow(1);
  assert.ok(show.open('yapper'));
  show.setGuessMode('winner');
  show.openVoting();
  show.receive('dana', 'alice', Date.now());
  show.receive('eve', 'bob', Date.now());
  show.reveal();
  assert.deepEqual(show.tile('yapper')?.correctGuessers, [{ id: 'eve', name: 'Eve' }]);
});

test('AwardCap.cutAndHiddenAwardsDontUseUpASlot', () => {
  const show = cappedShow(2, { ...defaultAwardSettings(), overrides: { yapper: 'hide' } });
  assert.deepEqual(show.cappedPeople, []);
  assert.deepEqual(ids(show.tile('weekend')?.winners), ['alice']);
});

test('AwardCap.noLimitLeavesTheShowAlone', () => {
  const show = cappedShow(null);
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['alice']);
  assert.deepEqual(show.cappedPeople, []);
});

test('AwardCap.aShowFromServerResultsUsesTheLimit', () => {
  const results = new ServerResults(archive([message('1', 'alice'), message('2', 'alice'), message('3', 'bob')]));
  const uncapped = results.makeShow('');
  const capped = results.makeShow('', 1);
  assert.deepEqual(uncapped.cappedPeople, []);
  const aliceWins = capped.tiles.flatMap((c) => c.tiles).filter((t) => t.winners.some((e) => e.people.includes('alice')));
  assert.equal(aliceWins.length, 1);
  assert.ok(capped.cappedPeople.some((line) => line.startsWith('Alice: kept 1 of ')));
});

test('AwardCap.theLimitIsSavedPerServerAndBlankOrZeroMeansNoLimit', () => {
  const store = tempStore();
  assert.equal(store.maxAwardsPerPerson('g1'), null);
  store.saveMaxAwardsPerPerson('g1', 3);
  assert.equal(store.maxAwardsPerPerson('g1'), 3);
  assert.equal(store.maxAwardsPerPerson('g2'), null);
  store.saveMaxAwardsPerPerson('g1', 0);
  assert.equal(store.maxAwardsPerPerson('g1'), null);
  store.saveMaxAwardsPerPerson('g1', 2);
  store.saveMaxAwardsPerPerson('g1', null);
  assert.equal(store.maxAwardsPerPerson('g1'), null);
});

// MARK: SpotlightTests

test('Spotlight.theSpotlightIsOffByDefault', () => {
  assert.equal(defaultScoringSettings().spotlight, null);
});

test('Spotlight.theSpotlightOnlyAppliesInBoth', () => {
  assert.equal(activeSpotlight(scoring({ mode: 'both', spotlight: 3 })), 3);
  assert.equal(activeSpotlight(scoring({ mode: 'totals', spotlight: 3 })), null);
  assert.equal(activeSpotlight(scoring({ mode: 'perMessage', spotlight: 3 })), null);
  assert.equal(activeSpotlight(scoring({ mode: 'both' })), null);
});

test('Spotlight.theSpotlightIsSavedAndLoaded', () => {
  const store = tempStore();
  const settings = scoring({ mode: 'both', minMessages: 150, perMessageWinsCountTowardCap: false, spotlight: 4 });
  store.saveScoringSettings('g1', settings);
  assert.deepEqual(store.scoringSettings('g1'), settings);
  store.saveScoringSettings('g1', scoring({ spotlight: 7 }));
  assert.deepEqual(store.scoringSettings('g1'), scoring({ spotlight: 7 }), 'kept while Totals is picked');
});

test('Spotlight.anOldFileWithoutASpotlightLoadsAsOff', () => {
  const store = tempStore();
  fs.mkdirSync(store.directory, { recursive: true });
  const file = path.join(store.directory, 'g1-scoring.txt');
  fs.writeFileSync(file, 'both 100 cap', 'utf8');
  assert.deepEqual(store.scoringSettings('g1'), scoring({ mode: 'both' }));
  fs.writeFileSync(file, 'both 100 cap 99', 'utf8');
  assert.deepEqual(store.scoringSettings('g1'), scoring({ mode: 'both' }), 'out of 1–20 is Off');
});

/** One award's count winner (with their lead over #2) and per-message winner. */
function spot(awardID: string, winner: string, value: number, runnerUp: number | undefined, perMessage: string | null,
  share = 0): SpotlightContest {
  return {
    awardID, countWinners: [{ id: winner, label: winner, value, people: [winner] }], runnerUp, share,
    perMessageWinners: new Set(perMessage === null ? [] : [perMessage]),
  };
}

test('Spotlight.theMostDeservedAwardsAreTheBiggestSmoothedLeads', () => {
  // (5+2)/(0+2) = 3.5, (100+2)/(60+2) ≈ 1.6, (10+2)/(1+2) = 4. Without the +2, 5 to nothing would be the biggest lead.
  const contests = [
    spot('a', 'alice', 5, undefined, 'bob'),
    spot('b', 'alice', 100, 60, 'bob'),
    spot('c', 'alice', 10, 1, 'bob'),
  ];
  assert.deepEqual(swapped(contests, 1), new Set(['a', 'b']));
  assert.deepEqual(swapped(contests, 2), new Set(['b']));
  assert.equal(swapped(contests, 3).size, 0);
  assert.equal(swapped(contests, null).size, 0);
});

test('Spotlight.equalLeadsGoToTheBiggerShareOfTheTotal', () => {
  // (8+2)/(3+2) = 2 and (18+2)/(8+2) = 2.
  const contests = [spot('a', 'alice', 8, 3, 'bob', 0.2), spot('b', 'alice', 18, 8, 'bob', 0.5)];
  assert.deepEqual(swapped(contests, 1), new Set(['a']));
});

test('Spotlight.nothingSwapsWithoutADifferentPerMessageWinner', () => {
  const contests = [spot('a', 'alice', 10, 9, null), spot('b', 'alice', 10, 9, 'alice')];
  assert.equal(swapped(contests, 1).size, 0);
});

test('Spotlight.awardsThatCantSwapUseUpTheSpotlightFirst', () => {
  // Yapper-style awards with no per-message winner always keep their big spot, so they come out of the N.
  const contests = [
    spot('yapper', 'alice', 900, 100, null),
    spot('a', 'alice', 50, 1, 'bob'),
    spot('b', 'alice', 50, 40, 'carl'),
  ];
  assert.deepEqual(swapped(contests, 2), new Set(['b']));
  assert.deepEqual(swapped(contests, 1), new Set(['a', 'b']));
});

test('Spotlight.aSharedCountWinNeverSwaps', () => {
  const tie: SpotlightContest = {
    awardID: 'a', countWinners: [
      { id: 'alice', label: 'alice', value: 10, people: ['alice'] },
      { id: 'dana', label: 'dana', value: 10, people: ['dana'] },
    ], runnerUp: 2, share: 0, perMessageWinners: new Set(['bob']),
  };
  assert.deepEqual(swapped([tie, spot('b', 'alice', 10, 9, 'bob')], 1), new Set(['b']));
});

test('Spotlight.onlyPeopleOverTheThresholdLoseTheirBigSpot', () => {
  const contests = [spot('a', 'alice', 10, 9, 'bob'), spot('b', 'alice', 10, 1, 'bob'), spot('c', 'carl', 10, 9, 'bob')];
  assert.deepEqual(swapped(contests, 1), new Set(['a']));
});

/** Alice wins Yapper, Night Owl, Early Bird, and Weekend Warrior most overall. Per message (100+ messages): Bob takes
 *  Night Owl (40%), Alice sweeps Early Bird, Dana takes Weekend (90%). Leads: Night Owl 102/82, Weekend 302/92. */
function spotlightShow(mode: ScoringMode, spotlight: number | null, limit: number | null = null): AwardShow {
  const boards = [
    board('messages', [['alice', 500], ['bob', 200], ['dana', 100]]),
    board('nightOwl', [['alice', 100], ['bob', 80]]),
    board('earlyBird', [['alice', 100], ['bob', 10]]),
    board('weekend', [['alice', 300], ['dana', 90]]),
  ];
  return new AwardShow({
    boards, afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host',
    maxAwardsPerPerson: limit, shares: new ShareOfTotal(boards), scoring: scoring({ mode, spotlight }),
  });
}

const swappedTiles = (show: AwardShow) => new Set(show.tiles.flatMap((c) => c.tiles).filter((t) => t.perMessageLeads).map((t) => t.award.id));

const tileOf = (show: AwardShow, id: string): Tile => {
  const tile = show.tile(id);
  assert.ok(tile, `no ${id} tile`);
  return tile;
};

test('Spotlight.theSpotlightHandsTheLeastDeservedBigSpotsToThePerMessageWinner', () => {
  assert.deepEqual(swappedTiles(spotlightShow('both', 3)), new Set(['night_owl']),
    "Yapper and the Early Bird sweep can't swap, so they use 2 of the 3");
  assert.deepEqual(swappedTiles(spotlightShow('both', 2)), new Set(['night_owl', 'weekend']));
  assert.equal(swappedTiles(spotlightShow('both', 4)).size, 0);
  assert.equal(swappedTiles(spotlightShow('both', null)).size, 0);
});

test('Spotlight.theSpotlightDoesNothingOutsideBoth', () => {
  assert.equal(swappedTiles(spotlightShow('totals', 1)).size, 0);
  assert.equal(swappedTiles(spotlightShow('perMessage', 1)).size, 0);
});

test('Spotlight.aSwappedAwardKeepsBothWinnersAndTheirRoles', () => {
  const show = spotlightShow('both', 3);
  const tile = tileOf(show, 'night_owl');
  assert.deepEqual(ids(tile.winners), ['alice']);
  assert.deepEqual(ids(tile.rateWinners), ['bob']);
  assert.deepEqual(show.roleWinners(tile), new Set(['alice', 'bob']));
});

test('Spotlight.theCapComesFirstThenTheSpotlight', () => {
  // Max 2: Alice keeps Early Bird (90% lead) and Weekend (70%); Bob takes Yapper and sweeps Night Owl.
  // Spotlight 1 then leaves Alice the Early Bird sweep, so Weekend goes to Dana's per-message win.
  const show = spotlightShow('both', 1, 2);
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['bob']);
  assert.deepEqual(swappedTiles(show), new Set(['weekend']));
});

test('Spotlight.aSwappedTileShowsPerMessageFirst', () => {
  const show = spotlightShow('both', 3);
  const swappedTile = tileOf(show, 'night_owl');
  const normal = tileOf(show, 'weekend');
  assert.deepEqual(sides(swappedTile), ['perMessage', 'overall']);
  assert.deepEqual(sides(normal), ['overall', 'perMessage']);
  assert.deepEqual(sideLines(swappedTile), [
    { side: 'perMessage', winners: swappedTile.rateWinners.map(rowEntry), stat: '40%' },
    { side: 'overall', winners: swappedTile.winners, stat: '100' },
  ]);
  assert.deepEqual(sideLines(normal).map((l) => l.side), ['overall', 'perMessage']);
  assert.deepEqual(ids(everyWinner(swappedTile)), ['bob', 'alice']);
  assert.deepEqual(ids(everyWinner(normal)), ['alice', 'dana']);
});

test('Spotlight.theMainWinnersAreWhoeverHasTheBigSpot', () => {
  const both = spotlightShow('both', 3);
  assert.deepEqual(ids(mainWinners(tileOf(both, 'night_owl'))), ['bob']);
  assert.deepEqual(ids(mainWinners(tileOf(both, 'weekend'))), ['alice']);
  assert.deepEqual(ids(mainWinners(tileOf(both, 'early_bird'))), ['alice']);
  assert.deepEqual(ids(mainWinners(tileOf(spotlightShow('perMessage', null), 'weekend'))), ['dana']);
});

test.skip('Spotlight.aSwappedRevealPostNamesThePerMessageWinnerFirst', () => {
  // Skipped: SlidePost.winnersText (the Discord reveal post text) isn't in the Windows port.
});

// MARK: ShareOfTotalTests

const shareOf = (shares: ShareOfTotal, value: number, boardID: string) => {
  const share = shares.share(value, boardID);
  assert.ok(share, `no share on ${boardID}`);
  return share;
};

test('ShareOfTotal.theShareIsAWholePercentWithThePhraseAndTheTotalUnderIt', () => {
  const share = shareOf(new ShareOfTotal([board('messages', [['alice', 2128], ['bob', 10391]])]), 2128, 'messages');
  assert.equal(percentText(share), '17% of all messages');
  assert.equal(outOfText(share), 'out of 12,519');
});

test('ShareOfTotal.aTinyShareSaysLessThanOnePercentAndAWholeShareIsAHundred', () => {
  const shares = new ShareOfTotal([board('messages', [['alice', 1], ['bob', 999]]), board('gifs', [['alice', 4]])]);
  assert.equal(percentText(shareOf(shares, 1, 'messages')), '<1% of all messages');
  assert.equal(percentText(shareOf(shares, 4, 'gifs')), '100% of all GIFs');
});

test('ShareOfTotal.halvesRoundUp', () => {
  const shares = new ShareOfTotal([board('links', [['alice', 1], ['bob', 7]])]);
  assert.equal(percentText(shareOf(shares, 1, 'links')), '13% of all links'); // 12.5%
});

test('ShareOfTotal.boardsThatArentASliceOfATotalHaveNoShare', () => {
  const shares = new ShareOfTotal([
    board('averageLength', [['alice', 40], ['bob', 3]]),
    board('streak', [['alice', 9]]),
    board('channelsPosted', [['alice', 4]]),
    board('bestDay', [['alice', 50]]),
    board('messagesTenPlus', [['alice', 50]]),
    board('monologues', [['alice', 5]]),
    board('trendsetters', [['alice', 5]]),
    board('duos', [['alice', 5]], 'Pairs'),
    board('activeDays', [['alice', 5]]),
    board('nsfwShare', [['alice', 50]]),
  ]);
  for (const id of ['averageLength', 'streak', 'channelsPosted', 'bestDay', 'messagesTenPlus', 'monologues', 'trendsetters', 'duos',
    'activeDays', 'nsfwShare', 'unknownBoard']) {
    assert.equal(shares.share(5, id), undefined, `${id} has no share`);
  }
});

test('ShareOfTotal.everyShareBoardHasAPhrase', () => {
  const boardIDs = ['messages', 'nightOwl', 'earlyBird', 'workHours', 'weekend', 'reactionsReceived', 'images', 'gifs', 'links',
    'allCaps', 'questions', 'laughs', 'emojis', 'pins', 'repliesReceived', 'mentionsGiven', 'mentionsReceived',
    'chatKills', 'chatRevivals', 'nsfwMessages', 'nsfwImages', 'nsfwReactionsReceived', 'nsfwAfterDark',
    'nsfwReactionsGiven', 'nsfwEggplant', 'nsfwPeach', 'nsfwSplash', 'words', 'attachments', 'repliesSent',
    'stickers', 'exclamations', 'oneWord', 'edits', 'reactionsGiven', 'selfReacts', 'haikus', 'pangrams',
    'palindromes', 'keyboardSmashes', 'nice', 'wishes', 'selfReplies'];
  for (const id of boardIDs) assert.equal(phraseFor(id)?.startsWith('of all '), true, `${id} has a phrase`);
  assert.equal(phraseFor('nsfwEggplant'), 'of all 🍆');
  assert.equal(phraseFor('mentionsGiven'), phraseFor('mentionsReceived'));
});

test('ShareOfTotal.noValueOrNoTotalMeansNoShare', () => {
  const shares = new ShareOfTotal([board('messages', [['alice', 0]]), board('gifs', [['alice', 3]])]);
  assert.equal(shares.share(0, 'messages'), undefined);
  assert.equal(shares.share(0, 'gifs'), undefined);
});

test('ShareOfTotal.customAwardsCountingMessagesOrEmojiHaveASharePhrase', () => {
  const custom = (id: string, rule: CustomAwardRule['rule'], extra: Partial<CustomAwardRule>): CustomAwardRule =>
    ({ id, rule, wordList: [], ruleEmoji: '', channelName: '', ...extra });
  const bro = custom('custom-bro', 'mostWords', { wordList: ['bro'] });
  const two = custom('custom-two', 'mostWords', { wordList: ['bro', 'dude'] });
  const many = custom('custom-many', 'mostWords', { wordList: ['bro', 'dude', 'man'] });
  const fire = custom('custom-fire', 'emoji', { ruleEmoji: '🔥' });
  const memes = custom('custom-memes', 'channel', { channelName: 'memes' });
  const least = custom('custom-least', 'leastWords', { wordList: ['damn'] });
  assert.equal(customPhrase(bro), 'of all messages saying bro');
  assert.equal(customPhrase(two), 'of all messages saying bro or dude');
  assert.equal(customPhrase(many), 'of all matching messages');
  assert.equal(customPhrase(fire), 'of all 🔥');
  assert.equal(customPhrase(memes), 'of all messages in #memes');
  assert.equal(customPhrase(least), undefined);

  const shares = new ShareOfTotal([board('custom-fire', [['alice', 3], ['bob', 1]]), board('custom-least', [['alice', 3]])], [fire, least]);
  assert.equal(percentText(shareOf(shares, 3, 'custom-fire')), '75% of all 🔥');
  assert.equal(shares.share(3, 'custom-least'), undefined);
});

test('ShareOfTotal.rareAwardsShowTheirShareAlwaysByDefault', () => {
  const shares = new ShareOfTotal([board('pangrams', [['alice', 1], ['bob', 1]])]);
  assert.equal(percentText(shareOf(shares, 1, 'pangrams')), '50% of all pangrams');
});

test('ShareOfTotal.rareAwardsCanShowTheirShareOnlyWhenTheTotalIsBigEnough', () => {
  const shares = new ShareOfTotal([board('pangrams', [['alice', 6], ['bob', 3]]), board('haikus', [['alice', 10]]),
    board('messages', [['alice', 2]])]);
  shares.rareRule = { mode: 'atLeast', minimum: 10 };
  assert.equal(shares.share(6, 'pangrams'), undefined, '9 pangrams is under 10');
  assert.notEqual(shares.share(10, 'haikus'), undefined, '10 haikus is enough');
  assert.notEqual(shares.share(2, 'messages'), undefined, 'the rule only touches rare awards');
});

test('ShareOfTotal.rareAwardsCanNeverShowTheirShare', () => {
  const shares = new ShareOfTotal([board('haikus', [['alice', 100]]), board('messages', [['alice', 2]])]);
  shares.rareRule = { ...defaultRareRule(), mode: 'never' };
  assert.equal(shares.share(100, 'haikus'), undefined);
  assert.notEqual(shares.share(2, 'messages'), undefined);
  for (const id of ['haikus', 'pangrams', 'palindromes', 'keyboardSmashes', 'nice', 'wishes', 'selfReplies']) {
    assert.ok(RARE_BOARD_IDS.has(id), id);
  }
});

test('ShareOfTotal.theRareRuleIsSavedPerServerAndAlwaysIsTheDefault', () => {
  const store = tempStore();
  assert.deepEqual(store.rareShareRule('g1'), defaultRareRule());
  assert.deepEqual(defaultRareRule(), { mode: 'always', minimum: 10 });
  store.saveRareShareRule('g1', { mode: 'atLeast', minimum: 25 });
  assert.deepEqual(store.rareShareRule('g1'), { mode: 'atLeast', minimum: 25 });
  assert.deepEqual(store.rareShareRule('g2'), defaultRareRule());
  store.saveRareShareRule('g1', { mode: 'never', minimum: 25 });
  assert.deepEqual(store.rareShareRule('g1'), { mode: 'never', minimum: 25 });
  store.saveRareShareRule('g1', defaultRareRule());
  assert.deepEqual(store.rareShareRule('g1'), defaultRareRule());
});

test('ShareOfTotal.totalsCountHiddenPeopleButNeverBots', () => {
  const server = archive([
    message('1', 'alice'), message('2', 'bob'), message('3', 'carl'), message('4', 'carl'), message('5', 'robot'),
  ]);
  server.users.robot = { id: 'robot', displayName: 'Robot', isBot: true };
  const results = new ServerResults(server, { omitted: new Set(['carl']) });
  const share = shareOf(results.shares(), 1, 'messages');
  assert.equal(outOfText(share), 'out of 4');
  assert.equal(percentText(share), '25% of all messages');
});

test('ShareOfTotal.theShowGivesEachPersonRowItsShare', () => {
  const server = archive([message('1', 'alice'), message('2', 'alice'), message('3', 'alice'), message('4', 'bob')]);
  const show = new ServerResults(server).makeShow('');
  const tile = tileOf(show, 'yapper');
  const winner = tile.winners[0];
  assert.ok(winner);
  const share = (entry: typeof winner) => { const s = show.share(entry, tile); return s && percentText(s); };
  assert.equal(share(winner), '75% of all messages');
  const runnerUp = show.runnersUp('yapper')[0];
  assert.ok(runnerUp);
  assert.equal(share(runnerUp), '25% of all messages');
});

const selfReplyServer = () => archive([message('1', 'alice', 'replying', { replyTo: 'alice' }), message('2', 'bob')]);

test('ShareOfTotal.theShowFollowsTheRareRule', () => {
  const results = new ServerResults(selfReplyServer());
  const always = results.makeShow('');
  const never = results.makeShow('', null, { ...defaultRareRule(), mode: 'never' });
  const tile = tileOf(always, 'talking_to_myself');
  const winner = tile.winners[0];
  assert.ok(winner);
  const share = always.share(winner, tile);
  assert.equal(share && percentText(share), '100% of all self-replies');
  assert.equal(never.share(winner, tile), undefined);
});

test('ShareOfTotal.theHostCanChangeTheRareRuleDuringTheShow', () => {
  const session = new ShowSession(new ServerResults(selfReplyServer()).makeShow(''), []);
  const tile = tileOf(session.show, 'talking_to_myself');
  const winner = tile.winners[0];
  assert.ok(winner);
  session.setRareShares({ ...defaultRareRule(), mode: 'never' });
  assert.equal(session.show.share(winner, tile), undefined);
  session.setRareShares(defaultRareRule());
  assert.notEqual(session.show.share(winner, tile), undefined);
});

test.skip('ShareOfTotal.recapRanksCarryTheirShareAndFollowTheRareRule', () => {
  // Skipped: ServerResults.recap(for:) / PersonalRecap ranks aren't in the Windows port.
});

// MARK: RateBoardTests

test('RateBoard.countsMessagesWithAtLeastOneImageEmojiOrMention', () => {
  const png: ArchivedAttachment = { filename: 'a.png', contentType: 'image/png' };
  const boards = leaderboards(archive([
    message('1', 'alice', 'two pics 😂😂 <:pog:123>', { mentions: ['bob', 'carl'], files: [png, png] }),
    message('2', 'alice', 'one more', { mentions: ['alice'], files: [png] }),
    message('3', 'alice', 'nothing here'),
    message('4', 'bob', 'hey 👋', { mentions: ['alice', 'alice'] }),
  ]));
  assert.equal(valueOf('Alice', findBoard('images', boards)), 3);
  assert.equal(valueOf('Alice', findBoard('imageMessages', boards)), 2);
  assert.equal(valueOf('Alice', findBoard('emojis', boards)), 3);
  assert.equal(valueOf('Alice', findBoard('emojiMessages', boards)), 1);
  assert.equal(valueOf('Bob', findBoard('emojiMessages', boards)), 1);
  // Mentions follow Ping Machine's rule: distinct humans, never yourself.
  assert.equal(valueOf('Alice', findBoard('mentionMessages', boards)), 1);
  assert.equal(valueOf('Bob', findBoard('mentionMessages', boards)), 1);
  assert.equal(valueOf('Carl', findBoard('mentionMessages', boards)), 0);
});

test.skip('RateBoard.theMessagesWithAtLeastOneBoardsNeverRankOnTheRecapSlide', () => {
  // Skipped: PersonalRecap.bestRanks (the personal recap slide) isn't in the Windows port.
});

test('RateBoard.exactlyTheStyleAndTimingAwardsAreRateable', () => {
  assert.deepEqual(RATEABLE_AWARD_IDS, new Set([
    'night_owl', 'early_bird', 'hard_at_work', 'weekend', 'meme_lord', 'gif', 'links', 'caps', 'questions',
    'laughs', 'emojis', 'pinger', 'most_wanted', 'starter', 'pins',
  ]));
  // Every rateable award is a real built-in award.
  const builtIn = new Set(ALL_AWARDS.map((a) => a.id));
  for (const id of RATEABLE_AWARD_IDS) assert.ok(builtIn.has(id), id);
});

/** Sorted like a real count board. */
const rateFixture = (id: string, values: [string, number][]) => ({ ...board(id, values), entries: sorted(board(id, values).entries) });

test('RateBoard.volumeRareNSFWAndCustomAwardsAreNeverRateable', () => {
  const boards = [rateFixture('messages', [['alice', 500]]), rateFixture('reactionsReceived', [['alice', 40]]), rateFixture('haikus', [['alice', 2]])];
  for (const id of ['yapper', 'crowd_pleaser', 'accidental_poet', 'nice', 'thirstiest', 'custom-123']) {
    assert.ok(!isRateable(id), id);
    assert.equal(rateBoardFor(id, boards, 1), undefined, id);
  }
});

const rates = (awardID: string, boards: Leaderboard[], minMessages = 100) => {
  const found = rateBoardFor(awardID, boards, minMessages);
  assert.ok(found, `no rate board for ${awardID}`);
  return found;
};

test('RateBoard.aRateIsTheirCountOverTheirMessagesBestFirst', () => {
  const board = rates('night_owl', [
    rateFixture('messages', [['alice', 777], ['bob', 2000], ['carl', 100]]),
    rateFixture('nightOwl', [['alice', 412], ['bob', 600], ['carl', 10]]),
  ]);
  assert.equal(board.display, 'percentOfMessages');
  assert.deepEqual(ids(board.rows), ['alice', 'bob', 'carl']);
  const alice = board.rows[0];
  assert.equal(alice.numerator, 412);
  assert.equal(alice.denominator, 777);
  assert.equal(alice.rate, 412 / 777);
  assert.deepEqual(alice.people, ['alice']);
  assert.equal(alice.label, 'Alice');
});

test('RateBoard.peopleUnderTheMinimumAreLeftOutAndTheMinimumIsInclusive', () => {
  const board = rates('weekend', [
    rateFixture('messages', [['alice', 100], ['bob', 99], ['carl', 0]]),
    rateFixture('weekend', [['alice', 10], ['bob', 99], ['carl', 0]]),
  ]);
  assert.deepEqual(ids(board.rows), ['alice']);
  assert.equal(board.minMessages, 100);
});

test('RateBoard.someoneWhoNeverDidItStaysOnTheBoardAtZero', () => {
  const board = rates('caps', [rateFixture('messages', [['alice', 200], ['bob', 150]]), rateFixture('allCaps', [['alice', 20]])]);
  assert.deepEqual(ids(board.rows), ['alice', 'bob']);
  assert.equal(board.rows[1].rate, 0);
  assert.equal(board.rows[1].numerator, 0);
});

test('RateBoard.imagesEmojiAndPingsCountMessagesWithAtLeastOneSoTheyStayUnderAHundredPercent', () => {
  const boards = [
    rateFixture('messages', [['alice', 100]]),
    rateFixture('images', [['alice', 300]]), rateFixture('imageMessages', [['alice', 40]]),
    rateFixture('emojis', [['alice', 900]]), rateFixture('emojiMessages', [['alice', 90]]),
    rateFixture('mentionsGiven', [['alice', 250]]), rateFixture('mentionMessages', [['alice', 25]]),
    rateFixture('gifs', [['alice', 7]]), rateFixture('links', [['alice', 3]]), rateFixture('pins', [['alice', 2]]),
  ];
  const numerator = (awardID: string) => rates(awardID, boards).rows[0]?.numerator;
  assert.equal(numerator('meme_lord'), 40);
  assert.equal(numerator('emojis'), 90);
  assert.equal(numerator('pinger'), 25);
  assert.equal(numerator('gif'), 7);
  assert.equal(numerator('links'), 3);
  assert.equal(numerator('pins'), 2);
});

test('RateBoard.mentionsAndRepliesReceivedArePerMessageAndCanPassOne', () => {
  const boards = [
    rateFixture('messages', [['alice', 777], ['bob', 100]]),
    rateFixture('repliesReceived', [['alice', 1088], ['bob', 20]]),
    rateFixture('mentionsReceived', [['alice', 7], ['bob', 300]]),
  ];
  const starter = rates('starter', boards);
  assert.equal(starter.display, 'perMessage');
  assert.equal(starter.rows[0]?.rate, 1088 / 777);
  const wanted = rates('most_wanted', boards);
  assert.equal(wanted.display, 'perMessage');
  assert.deepEqual(ids(wanted.rows), ['bob', 'alice']);
  assert.equal(wanted.rows[0]?.rate, 3);
});

test('RateBoard.equalRatesTieAndListAlphabeticallyLikeCountBoards', () => {
  const board = rates('questions', [
    rateFixture('messages', [['carl', 200], ['bob', 100], ['alice', 400]]),
    rateFixture('questions', [['carl', 100], ['bob', 50], ['alice', 100]]),
  ]);
  assert.deepEqual(ids(board.rows), ['bob', 'carl', 'alice']);
  assert.equal(board.rows[0].rate, board.rows[1].rate);
});

test('RateBoard.omittedPeopleAreLeftOutLikeOnCountBoards', () => {
  const boards = [rateFixture('messages', [['alice', 200], ['bob', 100]]), rateFixture('laughs', [['alice', 10], ['bob', 90]])]
    .map((b) => omitting(b, new Set(['bob'])));
  assert.deepEqual(ids(rates('laughs', boards).rows), ['alice']);
});

test('RateBoard.noBoardWithoutTheMessagesBoard', () => {
  assert.equal(rateBoardFor('laughs', [rateFixture('laughs', [['alice', 10]])], 1), undefined);
});

test('RateBoard.theRateBoardAlsoReadsAsALeaderboardForWinnersAndTheCap', () => {
  const board = rates('hard_at_work', [
    rateFixture('messages', [['alice', 777], ['bob', 100]]),
    rateFixture('workHours', [['alice', 412], ['bob', 90]]),
  ]);
  const leaderboard = rateLeaderboard(board);
  assert.equal(leaderboard.id, 'workHours.perMessage');
  assert.deepEqual(ids(leaderboard.entries), ['bob', 'alice']);
  assert.deepEqual(leaderboard.entries.map((e) => e.value), [0.9, 412 / 777]);
  assert.deepEqual(leaderboard.entries.map((e) => e.people), [['bob'], ['alice']]);
  assert.equal(leaderboard.entries.at(-1)?.detail, '412 of 777');
});

function row(numerator: number, denominator: number, awardID = 'night_owl') {
  const boardID = numeratorBoardID(awardID);
  assert.ok(boardID);
  const found = rateBoardFor(awardID, [rateFixture('messages', [['alice', denominator]]), rateFixture(boardID, [['alice', numerator]])], 1)?.rows[0];
  assert.ok(found);
  return found;
}

test('RateBoard.aPercentRateReadsAsAWholePercentOfTheirMessages', () => {
  const alice = row(412, 777);
  assert.equal(valueText(alice), '53%');
  assert.equal(captionText(alice), 'of their messages');
  assert.equal(detailText(alice), '412 of 777');
  assert.equal(valueText(row(1, 8)), '13%'); // 12.5% rounds up, like shares
  assert.equal(valueText(row(1, 1000)), '<1%');
  assert.equal(valueText(row(0, 1000)), '0%');
  assert.equal(detailText(row(1234, 1234)), '1,234 of 1,234');
});

test('RateBoard.aPerMessageRateReadsToOneDecimalWithItsUnit', () => {
  const replies = row(1088, 777, 'starter');
  assert.equal(valueText(replies), '1.4');
  assert.equal(captionText(replies), 'replies per message');
  assert.equal(detailText(replies), '1,088 replies on 777 messages');
  const mentions = row(3, 1, 'most_wanted');
  assert.equal(valueText(mentions), '3.0');
  assert.equal(captionText(mentions), '@mentions per message');
  assert.equal(detailText(mentions), '3 @mentions on 1 message');
  assert.equal(detailText(row(1, 2, 'starter')), '1 reply on 2 messages');
});

// MARK: ScoringModeTests

test('ScoringMode.theDefaultIsTotalsWithAHundredMessagesAndPerMessageWinsCountingTowardTheCap', () => {
  const settings = defaultScoringSettings();
  assert.equal(settings.mode, 'totals');
  assert.equal(settings.minMessages, 100);
  assert.ok(settings.perMessageWinsCountTowardCap);
});

test('ScoringMode.onlyPerMessageAndBothUseRates', () => {
  assert.ok(!usesRates('totals'));
  assert.ok(usesRates('perMessage'));
  assert.ok(usesRates('both'));
  assert.ok(usesTotals('both'));
  assert.ok(usesTotals('totals'));
  assert.ok(!usesTotals('perMessage'));
});

test('ScoringMode.theSettingsAreSavedPerServerAndTheDefaultDeletesTheFile', () => {
  const store = tempStore();
  assert.deepEqual(store.scoringSettings('g1'), scoring());
  const custom = scoring({ mode: 'both', minMessages: 250, perMessageWinsCountTowardCap: false });
  store.saveScoringSettings('g1', custom);
  assert.deepEqual(store.scoringSettings('g1'), custom);
  assert.deepEqual(store.scoringSettings('g2'), scoring());
  store.saveScoringSettings('g1', scoring({ mode: 'perMessage' }));
  assert.deepEqual(store.scoringSettings('g1'), scoring({ mode: 'perMessage' }));
  store.saveScoringSettings('g1', scoring());
  assert.deepEqual(store.scoringSettings('g1'), scoring());
  assert.ok(!fs.existsSync(path.join(store.directory, 'g1-scoring.txt')));
});

test('ScoringMode.aGarbledFileFallsBackToTheDefaults', () => {
  const store = tempStore();
  fs.mkdirSync(store.directory, { recursive: true });
  const file = path.join(store.directory, 'g1-scoring.txt');
  fs.writeFileSync(file, 'sideways nope', 'utf8');
  assert.deepEqual(store.scoringSettings('g1'), scoring());
  fs.writeFileSync(file, 'perMessage -5', 'utf8');
  assert.deepEqual(store.scoringSettings('g1'), scoring({ mode: 'perMessage' }));
});
