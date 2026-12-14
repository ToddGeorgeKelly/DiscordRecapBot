// Ported from the Mac app's ShowSessionTests, ScoringShowTests, ShowBalanceTests, and ShowHostTests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { AwardShow, format, initials } from '../src/core/awardShow';
import { ShowSession } from '../src/core/showSession';
import {
  type Tile, callLabels, everyWinner, isSweep, revealLayout, stageGuessersLine,
} from '../src/core/showTile';
import { ShowBalance, suggestion, suggestionHeadline, suggestionSummary } from '../src/core/showBalance';
import { type ScoringMode, type ScoringSettings, activeSpotlight, defaultScoringSettings } from '../src/core/scoring';
import { type Slot, applyCap, contest as capContest, winnersOf } from '../src/core/awardCap';
import { ShareOfTotal, percentOnlyText, percentText } from '../src/core/shareOfTotal';
import { type RateRow, captionText, detailText, runnerUpText, valueText } from '../src/core/rateBoard';
import { AFTER_HOURS_AWARDS, ALL_AWARDS, csv } from '../src/core/awards';
import { ServerResults } from '../src/core/results';
import { ArchiveStore } from '../src/core/store';
import type { GIFRef } from '../src/core/showGIFs';
import type { ArchivedMessage, ArchivedUser, Haiku, Leaderboard, ServerArchive } from '../src/core/types';

// MARK: Fixtures (AwardShowTests, RecapStatsTests, SpotlightTests)

const capitalized = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

function board(id: string, values: [string, number][]): Leaderboard {
  return { id, title: id, blurb: '', category: 'Activity', entries: values.map(([p, v]) => ({ id: p, label: capitalized(p), value: v, people: [p] })) };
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

/** Yapper goes to Alice, Weekend is a tie between Bob and Carl, Duo goes to Alice & Bob. */
function gameShow({ hidden = [], afterHours = [], mosts = [] }: { hidden?: string[]; afterHours?: Leaderboard[]; mosts?: Leaderboard[] } = {}): AwardShow {
  return new AwardShow({
    boards: [
      board('messages', [['alice', 50], ['bob', 30], ['robo', 10]]),
      board('weekend', [['bob', 7], ['carl', 7], ['alice', 2]]),
      board('averageLength', [['alice', 40], ['bob', 3], ['carl', 3], ['dana', 0]]),
      pairBoard('duos', [[['alice', 'bob'], 12], [['carl', 'dana'], 4]]),
    ],
    afterHoursBoards: afterHours, users: gameUsers(), hidden: new Set(hidden), hostID: 'host', serverMosts: mosts,
  });
}

const MOSTS_STATS: Record<string, { title: string; blurb: string }> = {
  busiestDay: { title: 'Busiest day', blurb: 'The single day with the most messages.' },
  topWords: { title: 'Most-used word', blurb: 'Words typed the most, skipping filler like “the” and “lol”.' },
};

function mostsBoard(stat: string, values: [string, number][]): Leaderboard {
  return {
    id: stat, title: MOSTS_STATS[stat].title, blurb: MOSTS_STATS[stat].blurb, category: 'Server Mosts',
    entries: values.map(([id, v]) => ({ id, label: id, value: v, people: [] })),
  };
}

const twoMosts = () => [mostsBoard('busiestDay', [['2026-03-03', 900], ['2026-07-04', 800]]), mostsBoard('topWords', [['pizza', 50]])];

/** 2026-03-04 (a Wednesday) at the given UTC hour. */
const wednesday = (hour: number) => (1_772_582_400 + hour * 3600) * 1000;

function statsMessage(id: string, author: string, content = 'hello there', channel = 'general'): ArchivedMessage {
  return {
    id, channelID: channel, authorID: author, timestamp: wednesday(12), content, attachmentCount: 0, stickerCount: 0,
    mentionedUserIDs: [], isEdited: false, isPinned: false, reactions: [], attachments: [], embeds: [],
  };
}

function statsArchive(messages: ArchivedMessage[], users = ['alice', 'bob', 'carl']): ServerArchive {
  const archive: ServerArchive = {
    guildID: 'g', guildName: 'Test Server', rangeStart: wednesday(0), rangeEnd: wednesday(0) + 86400 * 365 * 1000,
    users: {}, channels: [{ id: 'general', name: 'general', status: 'complete', messageCount: 0, isNSFW: false }],
    messages, includesReactors: true, lastUpdated: wednesday(0),
  };
  for (const user of users) archive.users[user] = { id: user, displayName: capitalized(user), isBot: false };
  return archive;
}

/** The test-only helpers from VotingRoundTests.swift. */
function selectAndOpenVoting(session: ShowSession, awardID: string): boolean {
  if (!session.select(awardID)) return false;
  session.setGuessMode('winner');
  session.openVoting();
  return true;
}

function openWithVoting(show: AwardShow, awardID: string): boolean {
  if (!show.open(awardID)) return false;
  show.setGuessMode('winner');
  show.openVoting();
  return true;
}

const ids = (list: { id: string }[] | undefined) => list?.map((x) => x.id);
const tileOf = (show: AwardShow, id: string): Tile => {
  const tile = show.tile(id);
  assert.ok(tile, `no tile ${id}`);
  return tile;
};

// MARK: ShowSessionTests

function haiku(id: string): Haiku {
  return { messageID: id, lines: ['a', 'b', 'c'], author: 'Alice', authorID: 'alice', channel: '#general', date: Date.now() };
}

const newSession = (haikus: Haiku[] = []) => new ShowSession(gameShow(), haikus);

/** A show where Bob predicted the Yapper award and it was revealed, so the scoreboard has someone on it. */
function votedSession(haikus: Haiku[] = []): ShowSession {
  const session = newSession(haikus);
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.reveal();
  session.backToGrid();
  return session;
}

test('votersAreEveryoneButBotsHiddenPeopleAndTheHostSortedByName', () => {
  const show = gameShow({ hidden: ['dana'] });
  assert.deepEqual(ids(show.voters), ['alice', 'bob', 'carl', 'eve', 'fred', 'gina']);
  assert.deepEqual(show.voters[0]?.names, ['Alice']);
});

test('runnersUpAreTheNextFourAfterTheWinners', () => {
  const show = new AwardShow({
    boards: [
      board('messages', [['alice', 9], ['bob', 8], ['carl', 7], ['dana', 6], ['eve', 5], ['fred', 4], ['gina', 0]]),
      board('weekend', [['bob', 7], ['carl', 7], ['alice', 2], ['dana', 0]]),
      board('averageLength', [['alice', 40], ['bob', 9], ['carl', 3], ['dana', 3], ['eve', 0]]),
    ],
    afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host',
  });
  assert.deepEqual(ids(show.runnersUp('yapper')), ['bob', 'carl', 'dana', 'eve']);
  // Tied winners aren't runners-up, and nobody with zero is.
  assert.deepEqual(ids(show.runnersUp('weekend')), ['alice']);
  // "Least" awards count up from the bottom, skipping zeros.
  assert.deepEqual(ids(show.runnersUp('few_words')), ['bob', 'alice']);
  assert.equal(show.runnersUp('nope').length, 0);
});

test('progressCountsRevealedTilesOnTheGrid', () => {
  const session = newSession();
  const tileIDs = session.show.tiles.flatMap((c) => c.tiles).map((t) => t.award.id);
  assert.equal(tileIDs.length, 5);
  assert.equal(session.show.progress, '5 awards tonight');
  selectAndOpenVoting(session, 'yapper');
  assert.equal(session.show.progress, '5 awards tonight', "a predicting tile isn't revealed yet");
  session.reveal();
  assert.equal(session.show.progress, '1 of 5 awards revealed');
  for (const id of tileIDs) {
    selectAndOpenVoting(session, id);
    session.reveal();
    session.backToGrid();
  }
  assert.equal(session.show.progress, 'All 5 awards revealed');
});

test('progressWithOneAwardIsSingular', () => {
  const show = new AwardShow({
    boards: [board('weekend', [['bob', 7], ['alice', 2]])], afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host',
  });
  const session = new ShowSession(show, []);
  assert.equal(session.show.progress, '1 award tonight');
  selectAndOpenVoting(session, 'weekend');
  session.reveal();
  assert.equal(session.show.progress, 'The award is revealed');
});

test('aTileCanBeLookedUpAndNamesResolved', () => {
  const show = gameShow();
  assert.equal(show.tile('yapper')?.award.name, 'Certified Yapper');
  assert.equal(show.tile('nope'), undefined);
  assert.equal(show.name('bob'), 'Bob');
  assert.equal(show.name('stranger'), 'stranger');
});

test('pickingAnUnrunTileOpensVotesAndZoomsIn', () => {
  const session = newSession();
  assert.deepEqual(session.screen, { kind: 'grid' });
  assert.ok(selectAndOpenVoting(session, 'yapper'));
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
  assert.equal(session.show.predicting, 'yapper');
  assert.equal(session.currentTile?.state, 'predicting');
});

test('leavingAnUnrevealedAwardClosesItsVotesSoOtherTilesCanOpen', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.backToGrid();
  assert.deepEqual(session.screen, { kind: 'grid' });
  assert.equal(session.show.predicting, null, 'going back closes the votes');
  assert.equal(session.show.tile('yapper')?.state, 'notRun');
  assert.ok(selectAndOpenVoting(session, 'weekend'));
  assert.deepEqual(session.screen, { kind: 'award', id: 'weekend' });
  assert.equal(session.show.votes.size, 0, 'another award starts with no guesses');
});

test('reopeningALeftAwardBringsBackItsGuesses', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.backToGrid();
  selectAndOpenVoting(session, 'weekend');
  session.backToGrid();
  selectAndOpenVoting(session, 'yapper');
  assert.equal(session.show.predicting, 'yapper');
  assert.deepEqual(session.show.votes, new Map([['bob', 'alice']]));
});

test('runAgainForgetsTheSavedGuessesOfALeftAward', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.backToGrid();
  session.runAgain('yapper');
  selectAndOpenVoting(session, 'yapper');
  assert.equal(session.show.votes.size, 0);
});

test('startingTheFinaleClosesOpenVotes', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.startFinale();
  assert.equal(session.show.predicting, null);
  assert.equal(session.show.tile('yapper')?.state, 'notRun');
});

test('aRevealedTileCanBeViewedAgainWithoutReopeningVotes', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.reveal();
  session.backToGrid();
  assert.ok(selectAndOpenVoting(session, 'yapper'));
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
  assert.equal(session.currentTile?.state, 'revealed');
  assert.equal(session.show.predicting, null);
});

test('revealOnlyWorksOnThePredictingAwardScreen', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.backToGrid();
  session.reveal();
  assert.equal(session.show.tile('yapper')?.state, 'notRun', 'no reveal from the grid');
  selectAndOpenVoting(session, 'yapper');
  session.reveal();
  assert.equal(session.currentTile?.state, 'revealed');
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
});

test('runAgainFromTheGridResetsTheTile', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.reveal();
  session.backToGrid();
  session.runAgain('yapper');
  assert.equal(session.show.tile('yapper')?.state, 'notRun');
  assert.deepEqual(session.screen, { kind: 'grid' });
});

test('runAgainOnTheAwardScreenPutsItBackInPlayWithVotesClosed', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.reveal();
  session.runAgain('yapper');
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
  assert.equal(session.currentTile?.state, 'predicting');
  assert.ok(!session.show.isVotingOpen);
  assert.equal(session.show.votes.size, 0);
});

test('spaceRevealsThenGoesBackToTheGrid', () => {
  const session = newSession();
  session.advance();
  assert.deepEqual(session.screen, { kind: 'grid' }, 'nothing to do on the grid');
  selectAndOpenVoting(session, 'yapper');
  session.advance();
  assert.equal(session.currentTile?.state, 'revealed');
  session.advance();
  assert.deepEqual(session.screen, { kind: 'grid' });
});

test('enteringAPredictionSaysWhoItMatched', () => {
  const session = newSession();
  assert.equal(session.enterPrediction('bob', 'alice'), undefined, "votes aren't open yet");
  selectAndOpenVoting(session, 'yapper');
  assert.equal(session.enterPrediction('bob', 'alice'), 'Alice');
  assert.equal(session.enterPrediction('carl', '<@dana>'), 'Dana');
  assert.equal(session.enterPrediction('dana', 'who knows'), undefined);
  assert.deepEqual(session.show.votes, new Map([['bob', 'alice'], ['carl', 'dana']]));
});

test('aLaterPredictionReplacesTheEarlierOne', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.enterPrediction('bob', 'carl');
  assert.deepEqual(session.show.votes, new Map([['bob', 'carl']]));
});

test('finaleHaikusPlayInTheOrderTheHostPickedThem', () => {
  const session = newSession([haiku('1'), haiku('2'), haiku('3')]);
  session.toggleHaiku('3');
  session.toggleHaiku('1');
  session.toggleHaiku('2');
  session.toggleHaiku('2'); // unpicked
  assert.deepEqual(session.finaleHaikus.map((h) => h.messageID), ['3', '1']);
  assert.ok(session.isPicked('1'));
  assert.ok(!session.isPicked('2'));
});

test('finaleShowsEachHaikuThenTheScoreboard', () => {
  const session = votedSession([haiku('1'), haiku('2')]);
  session.toggleHaiku('1');
  session.toggleHaiku('2');
  session.startFinale();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 0 });
  assert.equal(session.currentHaiku?.messageID, '1');
  session.advance();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 1 });
  session.previous();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 0 });
  session.previous();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 0 }, "can't go back past the first");
  session.advance();
  session.advance();
  assert.deepEqual(session.screen, { kind: 'scoreboard' });
  session.advance();
  assert.deepEqual(session.screen, { kind: 'scoreboard' });
  session.previous();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 1 });
});

test('finaleWithNoHaikusGoesStraightToTheScoreboard', () => {
  const session = votedSession();
  session.startFinale();
  assert.deepEqual(session.screen, { kind: 'scoreboard' });
  assert.ok(!session.isWrapScreen);
  session.previous();
  assert.deepEqual(session.screen, { kind: 'scoreboard' });
});

test('withNoVotesTheFinaleEndsOnTheLastHaiku', () => {
  const session = newSession([haiku('1'), haiku('2')]);
  session.toggleHaiku('1');
  session.toggleHaiku('2');
  assert.ok(!session.hasScoreboard);
  session.startFinale();
  session.advance();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 1 });
  assert.ok(session.isLastSlide);
  session.advance();
  assert.deepEqual(session.screen, { kind: 'haiku', index: 1 }, 'no empty scoreboard after the last haiku');
});

test('votesOnAnAwardThatWasNeverRevealedDontMakeAScoreboard', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.enterPrediction('bob', 'alice');
  session.backToGrid();
  assert.ok(!session.hasScoreboard);
});

test('withNoVotesAndNoHaikusTheFinaleEndsOnTheWrapScreen', () => {
  const session = newSession();
  selectAndOpenVoting(session, 'yapper');
  session.startFinale();
  assert.deepEqual(session.screen, { kind: 'scoreboard' }, 'nothing to score, so the stage says "That\'s a wrap!"');
  assert.ok(session.isWrapScreen);
  assert.ok(session.isLastSlide);
  assert.equal(session.show.predicting, null);
  session.previous();
  assert.deepEqual(session.screen, { kind: 'scoreboard' });
});

test('theFinaleButtonSaysWhatItWillPlay', () => {
  const session = newSession([haiku('1'), haiku('2')]);
  assert.equal(session.finalePlan, 'Ends the show on a “That\'s a wrap!” screen. Pick haikus below, or get votes on a revealed award, to show more.');
  session.toggleHaiku('1');
  assert.equal(session.finalePlan, 'Plays 1 haiku, then ends the show.');
  session.toggleHaiku('2');
  assert.equal(session.finalePlan, 'Plays 2 haikus, then ends the show.');

  const voted = votedSession([haiku('1')]);
  assert.equal(voted.finalePlan, 'Shows the prediction scoreboard.');
  voted.toggleHaiku('1');
  assert.equal(voted.finalePlan, 'Plays 1 haiku, then the prediction scoreboard.');
});

test('theScoreboardAndLastHaikuAreTheLastSlides', () => {
  const session = votedSession([haiku('1')]);
  session.toggleHaiku('1');
  session.startFinale();
  assert.ok(!session.isLastSlide);
  session.advance();
  assert.ok(session.isLastSlide);
});

test('statusDescribesWhatsOnStage', () => {
  const session = newSession([haiku('1')]);
  session.toggleHaiku('1');
  assert.equal(session.status, 'The grid');
  selectAndOpenVoting(session, 'yapper');
  assert.equal(session.status, '🗣️ Certified Yapper: taking predictions (0 votes)');
  session.enterPrediction('bob', 'alice');
  assert.equal(session.status, '🗣️ Certified Yapper: taking predictions (1 vote)');
  session.reveal();
  assert.equal(session.status, '🗣️ Certified Yapper: revealed');
  session.startFinale();
  assert.equal(session.status, 'Finale: haiku 1 of 1');
  session.advance();
  assert.equal(session.status, 'Finale: scoreboard');
});

test('initialsTakeTheFirstLetterOfUpToTwoWords', () => {
  assert.equal(initials('Alice Smith'), 'AS');
  assert.equal(initials('bob'), 'B');
  assert.equal(initials('ally_cat'), 'AC');
  assert.equal(initials('Mary Jane Watson'), 'MJ');
  assert.equal(initials('Alice & Bob'), 'AB');
  assert.equal(initials('  '), '?');
  assert.equal(initials('🦊 Fox'), 'F');
  assert.equal(initials('🦊'), '🦊');
});

test('valuesShowWholeNumbersPlainAndOthersToOnePlace', () => {
  // Swift's `1234.formatted()` and `42.6.formatted(.number.precision(.fractionLength(1)))` in an en-US locale.
  assert.equal(format(1234), '1,234');
  assert.equal(format(42.56), '42.6');
});

test('serverResultsHideOmittedAndFormerMembers', () => {
  const server = statsArchive([statsMessage('1', 'alice'), statsMessage('2', 'bob')]);
  server.memberIDs = ['alice', 'carl'];
  const results = new ServerResults(server, { omitted: new Set(['carl']), nsfwOverride: null });
  assert.deepEqual(results.hidden, new Set(['carl']));
  results.setOmitsFormerMembers(true);
  assert.deepEqual(results.hidden, new Set(['carl', 'bob']));
});

test('aShowFromServerResultsUsesItsRenamesSettingsAndHiddenPeople', () => {
  const server = statsArchive([statsMessage('1', 'alice'), statsMessage('2', 'bob'), statsMessage('3', 'bob')]);
  const results = new ServerResults(server, {
    omitted: new Set(['carl']), nsfwOverride: null, awardSettings: { minimumPeople: 1, overrides: { weekend: 'hide' } },
  });
  const show = results.makeShow('');
  // The Windows port has no award renames (CustomAwardSettings), so makeShow can't take one. Check instead that a
  // show built from the same results with a renamed catalog uses the new name.
  const renamed = new AwardShow({
    boards: results.boards, afterHoursBoards: results.afterHoursBoards, users: server.users, hidden: results.hidden, hostID: '',
    awardSettings: results.awardSettings,
    awards: [...ALL_AWARDS.map((a) => (a.id === 'yapper' ? { ...a, name: 'Chatterbox' } : a)), ...AFTER_HOURS_AWARDS],
  });
  assert.equal(renamed.tile('yapper')?.award.name, 'Chatterbox');
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['bob']);
  assert.equal(show.tile('weekend'), undefined);
  assert.ok(!ids(show.voters)!.includes('carl'));
  assert.equal(show.includesAfterHours, false, 'no NSFW channels');
});

test('aShowIncludesAfterHoursWhenTheServerHasNSFWChannels', () => {
  const server = statsArchive([statsMessage('1', 'alice', 'hello there', 'spicy')]);
  server.channels.push({ id: 'spicy', name: 'spicy', status: 'complete', messageCount: 0, isNSFW: true });
  const results = new ServerResults(server, { omitted: new Set(), nsfwOverride: null });
  const show = results.makeShow('');
  assert.ok(show.includesAfterHours);
  assert.deepEqual(show.tiles.at(-1)?.column, { kind: 'award', column: 'afterHours' });
});

// Server Mosts

const mostsSession = () => new ShowSession(gameShow({ mosts: twoMosts() }), []);

test('selectingAServerMostsTileGoesStraightToItsReveal', () => {
  const session = mostsSession();
  assert.ok(selectAndOpenVoting(session, 'mosts-busiestDay'));
  assert.deepEqual(session.screen, { kind: 'award', id: 'mosts-busiestDay' });
  assert.equal(session.currentTile?.state, 'revealed');
  assert.equal(session.show.predicting, null);
  assert.equal(session.status, '📅 Busiest day: revealed');
  session.advance();
  assert.deepEqual(session.screen, { kind: 'grid' });
  assert.equal(session.show.progress, '1 of 7 awards revealed');
});

test('serverMostsRevealsAloneDontMakeAScoreboard', () => {
  const session = mostsSession();
  selectAndOpenVoting(session, 'mosts-busiestDay');
  session.backToGrid();
  assert.ok(!session.hasScoreboard);
});

test('runningAServerMostsTileAgainOnItsScreenShowsItAgain', () => {
  const session = mostsSession();
  selectAndOpenVoting(session, 'mosts-topWords');
  session.runAgain('mosts-topWords');
  assert.equal(session.currentTile?.state, 'revealed');
  assert.equal(session.show.predicting, null);
});

test('leavingServerMostsOutTakesTheStageBackToTheGrid', () => {
  const session = mostsSession();
  selectAndOpenVoting(session, 'mosts-topWords');
  session.setIncludesServerMosts(false);
  assert.deepEqual(session.screen, { kind: 'grid' });
  assert.equal(session.show.tile('mosts-topWords'), undefined);
  session.setIncludesServerMosts(true);
  assert.equal(session.show.tile('mosts-topWords')?.state, 'revealed', 'turning it back on keeps what was shown');
  // An ordinary award on screen stays put.
  selectAndOpenVoting(session, 'yapper');
  session.setIncludesServerMosts(false);
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
  assert.equal(session.show.predicting, 'yapper');
});

test.skip('aShowGetsTheServersMostsColumn', () => {
  // Skipped: the Windows port doesn't compute Server Mosts from an archive (ServerResults.serverMosts / makeShow pass none).
});

// MARK: ScoringShowTests

function contest(awardID: string, slot: Slot, values: [string, number][], counts = true) {
  return capContest(awardID, 'most', board(awardID, values).entries, { slot, countsTowardCap: counts });
}

test('aSweepOfBothSlotsCountsAsOneAward', () => {
  const outcome = applyCap([
    contest('a', 'count', [['alice', 10], ['bob', 5]]),
    contest('a', 'perMessage', [['alice', 0.5], ['bob', 0.2]]),
    contest('b', 'count', [['alice', 10], ['bob', 5]]),
  ], 2);
  assert.equal(outcome.capped.length, 0);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'count')), ['alice']);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'perMessage')), ['alice']);
});

test('perMessageWinsCountTowardTheCap', () => {
  const outcome = applyCap([
    contest('a', 'perMessage', [['alice', 0.5], ['bob', 0.1]]), // 80% lead
    contest('b', 'count', [['alice', 10], ['bob', 9]]), // 10% lead
    contest('c', 'count', [['alice', 10], ['carl', 1]]), // 90% lead
  ], 2);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'perMessage')), ['alice']);
  assert.deepEqual(ids(winnersOf(outcome, 'b', 'count')), ['bob']);
  assert.deepEqual(outcome.capped, [{ id: 'alice', kept: 2, wouldWin: 3 }]);
});

test('perMessageWinsCanBeLeftOutOfTheCap', () => {
  const outcome = applyCap([
    contest('a', 'perMessage', [['alice', 0.5], ['bob', 0.1]], false),
    contest('b', 'count', [['alice', 10], ['bob', 9]]),
    contest('c', 'count', [['alice', 10], ['carl', 1]]),
  ], 2);
  assert.equal(outcome.capped.length, 0);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'perMessage')), ['alice']);
  assert.deepEqual(ids(winnersOf(outcome, 'b', 'count')), ['alice']);
});

test('aCappedPersonKeepsBothSlotsOfTheAwardTheyKeep', () => {
  const outcome = applyCap([
    contest('a', 'count', [['alice', 10], ['bob', 9]]), // 10% lead
    contest('a', 'perMessage', [['alice', 0.9], ['bob', 0.1]]), // 89% lead
    contest('b', 'count', [['alice', 10], ['bob', 5]]), // 50% lead
  ], 1);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'count')), ['alice']);
  assert.deepEqual(ids(winnersOf(outcome, 'a', 'perMessage')), ['alice']);
  assert.deepEqual(ids(winnersOf(outcome, 'b', 'count')), ['bob']);
  assert.deepEqual(outcome.capped, [{ id: 'alice', kept: 1, wouldWin: 2 }]);
});

/** Night owls at 100+ messages: Bob 40%, Alice 20%, Dana 0%; Carl (50 messages) doesn't qualify.
 *  Most overall: Alice 100, Bob 80, Carl 40. */
function scoringShow(mode: ScoringMode, { minMessages = 100, countsTowardCap = true, limit = null as number | null,
  nightOwl = [['alice', 100], ['bob', 80], ['carl', 40]] as [string, number][] } = {}): AwardShow {
  const boards = [
    board('messages', [['alice', 500], ['bob', 200], ['dana', 100], ['carl', 50]]),
    board('nightOwl', nightOwl),
  ];
  return new AwardShow({
    boards, afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host', maxAwardsPerPerson: limit,
    shares: new ShareOfTotal(boards),
    scoring: { ...defaultScoringSettings(), mode, minMessages, perMessageWinsCountTowardCap: countsTowardCap },
  });
}

const sweepOwls: [string, number][] = [['alice', 300], ['bob', 80]];

test('totalsLeavesEveryAwardAsACount', () => {
  const tile = tileOf(scoringShow('totals'), 'night_owl');
  assert.equal(tile.scoring, 'totals');
  assert.deepEqual(ids(tile.winners), ['alice']);
  assert.equal(tile.rateWinners.length, 0);
  assert.equal(scoringShow('totals').rateRunnersUp('night_owl').length, 0);
});

test('perMessageGivesRateableAwardsToTheBestRate', () => {
  const show = scoringShow('perMessage');
  const tile = tileOf(show, 'night_owl');
  assert.equal(tile.scoring, 'perMessage');
  assert.equal(tile.winners.length, 0);
  assert.deepEqual(ids(tile.rateWinners), ['bob']);
  assert.equal(valueText(tile.rateWinners[0]), '40%');
  assert.equal(captionText(tile.rateWinners[0]), 'of their messages');
  assert.equal(detailText(tile.rateWinners[0]), '80 of 200');
  assert.deepEqual(ids(everyWinner(tile)), ['bob']);
  assert.deepEqual(ids(show.rateRunnersUp('night_owl')), ['alice'], 'nobody at 0%, nobody under the minimum');
  assert.equal(show.runnersUp('night_owl').length, 0);
  // Yapper isn't rate-able, so it stays a count.
  assert.equal(show.tile('yapper')?.scoring, 'totals');
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['alice']);
});

test('bothGivesRateableAwardsTwoWinnersWithTheirOwnRunnersUp', () => {
  const show = scoringShow('both');
  const tile = tileOf(show, 'night_owl');
  assert.equal(tile.scoring, 'both');
  assert.deepEqual(ids(tile.winners), ['alice']);
  assert.deepEqual(ids(tile.rateWinners), ['bob']);
  assert.ok(!isSweep(tile));
  assert.deepEqual(ids(everyWinner(tile)), ['alice', 'bob']);
  assert.deepEqual(ids(show.runnersUp('night_owl')), ['bob', 'carl']);
  assert.deepEqual(ids(show.rateRunnersUp('night_owl')), ['alice']);
});

test('theSamePersonCanSweepBoth', () => {
  const tile = tileOf(scoringShow('both', { nightOwl: sweepOwls }), 'night_owl');
  assert.deepEqual(ids(tile.winners), ['alice']);
  assert.deepEqual(ids(tile.rateWinners), ['alice']);
  assert.ok(isSweep(tile));
  assert.deepEqual(ids(everyWinner(tile)), ['alice']);
});

test('aTieOnEitherSideSharesThatSide', () => {
  // Bob and Dana both at 50%.
  const tile = tileOf(scoringShow('both', { nightOwl: [['alice', 100], ['bob', 100], ['dana', 50]] }), 'night_owl');
  assert.deepEqual(ids(tile.winners), ['alice', 'bob']);
  assert.deepEqual(ids(tile.rateWinners), ['bob', 'dana']);
  assert.ok(!isSweep(tile));
});

test('inBothASideWithNobodyQualifyingLeavesTheOtherSide', () => {
  const tile = tileOf(scoringShow('both', { minMessages: 1000 }), 'night_owl');
  assert.deepEqual(ids(tile.winners), ['alice']);
  assert.equal(tile.rateWinners.length, 0);
});

test('inPerMessageAnAwardNobodyQualifiesForIsCut', () => {
  assert.equal(scoringShow('perMessage', { minMessages: 1000 }).tile('night_owl'), undefined);
  assert.notEqual(scoringShow('perMessage', { minMessages: 1000 }).tile('yapper'), undefined);
});

test('onlyCountWinnersHaveAShareOfTheTotal', () => {
  const both = scoringShow('both');
  const tile = tileOf(both, 'night_owl');
  const share = both.share(tile.winners[0], tile);
  assert.equal(share && percentText(share), '45% of all late-night messages');
  const perMessage = scoringShow('perMessage');
  const rateTile = tileOf(perMessage, 'night_owl');
  const rateRow = rateTile.rateWinners[0];
  assert.equal(perMessage.share({ id: rateRow.id, label: rateRow.label, value: rateRow.rate, people: rateRow.people }, rateTile), undefined);
});

test('eachTileKnowsHowItsRevealIsLaidOut', () => {
  assert.equal(revealLayout(tileOf(scoringShow('totals'), 'night_owl')), 'counts');
  assert.equal(revealLayout(tileOf(scoringShow('perMessage'), 'night_owl')), 'rates');
  assert.equal(revealLayout(tileOf(scoringShow('both'), 'night_owl')), 'split');
  assert.equal(revealLayout(tileOf(scoringShow('both', { nightOwl: sweepOwls }), 'night_owl')), 'sweep');
  assert.equal(revealLayout(tileOf(scoringShow('both', { minMessages: 1000 }), 'night_owl')), 'counts');
  assert.equal(revealLayout(tileOf(scoringShow('both'), 'yapper')), 'counts');
});

test('theStageLabelsHowARateableAwardIsScored', () => {
  const label = (show: AwardShow, awardID = 'night_owl') => show.scoringLabel(tileOf(show, awardID));
  assert.equal(label(scoringShow('totals')), undefined);
  assert.equal(label(scoringShow('perMessage')), 'Per message · 100+ messages');
  assert.equal(label(scoringShow('perMessage', { minMessages: 50 })), 'Per message · 50+ messages');
  assert.equal(label(scoringShow('both')), 'Two ways to win');
  assert.equal(label(scoringShow('both', { nightOwl: sweepOwls })), 'Two ways to win');
  assert.equal(label(scoringShow('both', { minMessages: 1000 })), undefined, 'only the count side is left');
  assert.equal(label(scoringShow('both'), 'yapper'), undefined);
});

test('theStageCalledItLineSaysWhoEachCallerPickedOnlyWithTwoWinners', () => {
  const line = (show: AwardShow, votes: [string, string][]) => {
    openWithVoting(show, 'night_owl');
    for (const [voter, pick] of votes) show.receive(voter, pick, Date.now());
    show.reveal();
    return stageGuessersLine(tileOf(show, 'night_owl'));
  };
  assert.equal(line(scoringShow('both'), [['eve', 'bob'], ['dana', 'alice']]), '✅ Dana (Alice), Eve (Bob)');
  assert.equal(line(scoringShow('both', { nightOwl: sweepOwls }), [['eve', 'alice']]), '✅ Eve');
  assert.equal(line(scoringShow('perMessage'), [['eve', 'bob']]), '✅ Eve');
  assert.equal(line(scoringShow('both'), []), 'Nobody saw it coming');
});

test('runnersUpReadTheirRateShort', () => {
  const percent = scoringShow('perMessage').rateRunnersUp('night_owl')[0];
  assert.ok(percent);
  assert.equal(runnerUpText(percent), '20% · 100 of 500');
  const replies: RateRow = {
    id: 'a', label: 'A', people: ['a'], rate: 1.24, numerator: 124, denominator: 100, display: 'perMessage', unit: { one: 'reply', many: 'replies' },
  };
  assert.equal(runnerUpText(replies), '1.2 per message');
});

test('aCountRunnerUpsShareReadsAsJustThePercent', () => {
  assert.equal(percentOnlyText({ value: 412, total: 3870, phrase: 'of all messages' }), '11%');
  assert.equal(percentOnlyText({ value: 1, total: 3870, phrase: 'of all messages' }), '<1%');
});

test('aSweepIsOneAwardTowardTheShowsCap', () => {
  // Alice sweeps Night Owl (73% lead overall) and wins Yapper (60% lead): two awards, so she keeps Night Owl.
  const show = scoringShow('both', { limit: 1, nightOwl: sweepOwls });
  assert.deepEqual(show.cappedPeople, ['Alice: kept 1 of 2']);
  assert.deepEqual(ids(show.tile('night_owl')?.winners), ['alice']);
  assert.deepEqual(ids(show.tile('night_owl')?.rateWinners), ['alice']);
  assert.deepEqual(ids(show.tile('yapper')?.winners), ['bob']);
});

test('perMessageWinsCountTowardTheShowsCapUnlessTheHostSaysNot', () => {
  // Alice wins Yapper (60% lead) and Night Owl per message (60% vs 40%: 33% lead).
  const counted = scoringShow('perMessage', { limit: 1, nightOwl: sweepOwls });
  assert.deepEqual(counted.cappedPeople, ['Alice: kept 1 of 2']);
  assert.deepEqual(ids(counted.tile('night_owl')?.rateWinners), ['bob']);
  const uncounted = scoringShow('perMessage', { countsTowardCap: false, limit: 1, nightOwl: sweepOwls });
  assert.equal(uncounted.cappedPeople.length, 0, 'Yapper is her only counted win');
  assert.deepEqual(ids(uncounted.tile('night_owl')?.rateWinners), ['alice']);
});

test('inBothAGuessForEitherWinnerScores', () => {
  const show = scoringShow('both');
  openWithVoting(show, 'night_owl');
  show.receive('dana', 'alice', Date.now());
  show.receive('eve', 'bob', Date.now());
  show.receive('fred', 'carl', Date.now());
  show.reveal();
  const tile = tileOf(show, 'night_owl');
  assert.deepEqual(ids(tile.correctGuessers), ['dana', 'eve']);
  assert.deepEqual(tile.correctCalls.map((c) => c.guesser.id), ['dana', 'eve']);
  assert.deepEqual(tile.correctCalls.map((c) => c.pick.id), ['alice', 'bob']);
  assert.deepEqual(callLabels(tile), ['Dana (Alice)', 'Eve (Bob)']);
  assert.equal(show.scoreboard.find((s) => s.id === 'eve')?.points, 1);
  assert.equal(show.scoreboard.find((s) => s.id === 'fred')?.points, 0);
});

test('inPerMessageOnlyTheRateWinnerScores', () => {
  const show = scoringShow('perMessage');
  openWithVoting(show, 'night_owl');
  show.receive('dana', 'alice', Date.now());
  show.receive('eve', 'bob', Date.now());
  show.reveal();
  assert.deepEqual(ids(show.tile('night_owl')?.correctGuessers), ['eve']);
});

test('bothWinnersGetTheRole', () => {
  const both = scoringShow('both');
  assert.deepEqual(both.roleWinners(tileOf(both, 'night_owl')), new Set(['alice', 'bob']));
  const perMessage = scoringShow('perMessage');
  assert.deepEqual(perMessage.roleWinners(tileOf(perMessage, 'night_owl')), new Set(['bob']));
});

test('aShowFromServerResultsUsesTheScoringMode', () => {
  const server = statsArchive([statsMessage('1', 'alice'), statsMessage('2', 'alice'), statsMessage('3', 'bob')]);
  const results = new ServerResults(server, { omitted: new Set(), nsfwOverride: null });
  assert.deepEqual(results.makeShow('').scoring, defaultScoringSettings());
  const both: ScoringSettings = { ...defaultScoringSettings(), mode: 'both', minMessages: 1 };
  assert.deepEqual(results.makeShow('', null, undefined, both).scoring, both);
});

// !recap ranks: PersonalRecap isn't ported to Windows.
for (const name of ['totalsRanksAreCounts', 'perMessageRanksAreRatesWithTheirText', 'someoneBelowTheMinimumKeepsTheirCountRank',
  'bothKeepsWhicheverRankIsBetter', 'recapAwardsFollowTheScoringMode']) {
  test.skip(name, () => { /* Skipped: PersonalRecap.bestRanks / awardsWon have no Windows port. */ });
}

const recapBoards = () => [
  board('messages', [['alice', 500], ['bob', 200], ['dana', 100], ['carl', 50]]),
  board('nightOwl', [['alice', 100], ['bob', 80], ['carl', 40]]),
];

test('theCSVAddsAPerMessageBoardAfterEachRateableAwardsCountBoard', () => {
  const boards = [...recapBoards(), board('repliesReceived', [['bob', 280], ['alice', 50]])];
  assert.equal(csv(boards, ALL_AWARDS, 100), `Leaderboard,Rank,Name,Value,Detail
messages,1,Alice,500,
messages,2,Bob,200,
messages,3,Dana,100,
messages,4,Carl,50,
nightOwl,1,Alice,100,
nightOwl,2,Bob,80,
nightOwl,3,Carl,40,
Night Owl per message,1,Bob,0.4,80 of 200
Night Owl per message,2,Alice,0.2,100 of 500
Night Owl per message,3,Dana,0,0 of 100
repliesReceived,1,Bob,280,
repliesReceived,2,Alice,50,
Conversation Starter per message,1,Bob,1.4,280 replies on 200 messages
Conversation Starter per message,2,Alice,0.1,50 replies on 500 messages
Conversation Starter per message,3,Dana,0,0 replies on 100 messages
`);
});

test('theCSVWithoutAwardsHasNoPerMessageBoards', () => {
  assert.ok(!csv(recapBoards()).includes('per message'));
});

// Posted slide text: SlidePost isn't ported to Windows (no slide posting).
for (const name of ['aPerMessagePostSaysTheRate', 'aBothPostNamesBothWinnersAndWhoEachCallerPicked', 'aSweepPostNamesTheWinnerOnce',
  'aBothPostWithOneSideReadsLikeThatSide']) {
  test.skip(name, () => { /* Skipped: SlidePost (posting slide text to Discord) has no Windows port. */ });
}

test('thePerMessageGIFAwardLinksAndPrefetchesTheRateWinnersGIFs', () => {
  const alice: GIFRef = { key: 'tenor:1', label: 'a', link: 'https://tenor.com/view/a-gif-1', sources: [] };
  const bob: GIFRef = { key: 'tenor:2', label: 'b', link: 'https://tenor.com/view/b-gif-2', sources: [] };
  const show = new AwardShow({
    boards: [board('messages', [['alice', 500], ['bob', 200]]), board('gifs', [['alice', 100], ['bob', 80]])],
    afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host',
    gifs: { byKey: new Map(), byPerson: new Map([['alice', alice], ['bob', bob]]) },
    scoring: { ...defaultScoringSettings(), mode: 'perMessage' },
  });
  assert.deepEqual(show.gifsToPrefetch.map((g) => g.key), ['tenor:2', 'tenor:1']);
  // The Swift test also checks the posted slide's text (SlidePost), which has no Windows port.
});

// MARK: ShowBalanceTests

/** A dry run's people as (name, big wins, roles). */
function balance(people: [string, number, number][], awards = 42): ShowBalance {
  return new ShowBalance(awards, people.map(([name, bigWins, roles]) => ({ id: name.toLowerCase(), name, bigWins, roles })));
}

/** SpotlightTests.show: Alice wins Yapper, Night Owl, Early Bird, and Weekend Warrior most overall. Per message (100+
 *  messages): Bob takes Night Owl (40%), Alice sweeps Early Bird, Dana takes Weekend (90%). */
function spotlightShow(spotlight: number | null, mode: ScoringMode = 'both', limit: number | null = null): AwardShow {
  const boards = [
    board('messages', [['alice', 500], ['bob', 200], ['dana', 100]]),
    board('nightOwl', [['alice', 100], ['bob', 80]]),
    board('earlyBird', [['alice', 100], ['bob', 10]]),
    board('weekend', [['alice', 300], ['dana', 90]]),
  ];
  return new AwardShow({
    boards, afterHoursBoards: [], users: gameUsers(), hidden: new Set(), hostID: 'host', maxAwardsPerPerson: limit,
    shares: new ShareOfTotal(boards), scoring: { ...defaultScoringSettings(), mode, spotlight },
  });
}

test('aDryRunCountsBigSpotsAndRoles', () => {
  // Spotlight 3: Alice keeps Yapper, Early Bird (a sweep), and Weekend; Bob has the big spot on Night Owl;
  // Dana wins Weekend per message, a role but not a big spot.
  const b = ShowBalance.of(spotlightShow(3));
  assert.equal(b.awards, 4);
  assert.deepEqual(b.people, [
    { id: 'alice', name: 'Alice', bigWins: 3, roles: 4 },
    { id: 'bob', name: 'Bob', bigWins: 1, roles: 1 },
    { id: 'dana', name: 'Dana', bigWins: 0, roles: 1 },
  ]);
  assert.equal(b.bigSpotPeople, 2);
});

test('theThresholdIsATenthOfTheAwardsButAtLeastThree', () => {
  assert.equal(ShowBalance.threshold(42), 4);
  assert.equal(ShowBalance.threshold(10), 3);
  assert.equal(ShowBalance.threshold(65), 7);
});

test('itFiresWhenOnePersonHasMoreThanTheThreshold', () => {
  assert.ok(balance([['Mochi', 5, 5], ['Bean', 1, 1]]).isLopsided);
  assert.ok(!balance([['Mochi', 4, 9], ['Bean', 4, 4]]).isLopsided, "roles alone don't fire it");
});

test('itFiresWhenTheTopTwoHaveMoreThanAThird', () => {
  assert.ok(balance([['Mochi', 3, 3], ['Bean', 3, 3]], 12).isLopsided);
  assert.ok(!balance([['Mochi', 3, 3], ['Bean', 1, 1]], 12).isLopsided);
});

/** Mochi would win 14 of 42 in Totals. In Both, spotlight N leaves Mochi N + 1 big spots (one can't swap) and
 *  the rest spread out; Mochi keeps all 14 roles unless there's a max. */
function dryRun(scoring: ScoringSettings, max: number | null): ShowBalance {
  const spot = activeSpotlight(scoring);
  const big = spot !== null ? spot + 1 : 14;
  const roles = Math.min(14, max ?? 14);
  const spread = 14 - big;
  return balance([['Mochi', Math.min(big, roles), roles], ['Bean', 2, 2],
    ...Array.from({ length: spread }, (_, i): [string, number, number] => [`P${i}`, 1, 1])]);
}

test('noSuggestionWhenTheShowIsAlreadyBalanced', () => {
  const fair = () => balance([['Mochi', 3, 3], ['Bean', 2, 2]]);
  assert.equal(suggestion(defaultScoringSettings(), null, fair), undefined);
});

test('itSuggestsBothWithTheLargestSpotlightThatClearsItAndAMaxForRoles', () => {
  const s = suggestion({ ...defaultScoringSettings(), minMessages: 250 }, null, dryRun);
  assert.ok(s);
  // Spotlight 3 leaves Mochi 4 big spots (≤ 4), and Max 4 brings Mochi's 14 roles to 4.
  assert.deepEqual(s.scoring, { ...defaultScoringSettings(), mode: 'both', minMessages: 250, spotlight: 3 });
  assert.equal(s.maxAwards, 4);
  assert.ok(s.clears);
  assert.equal(suggestionHeadline(s), 'Mochi would win 14 of 42 awards.');
  assert.equal(suggestionSummary(s), 'Suggested: Both · Spotlight 3 · Max 4 → 12 people get a big spot (was 2)');
});

test('itLeavesMaxAloneWhenRolesAreAlreadyFine', () => {
  const s = suggestion(defaultScoringSettings(), 4, (scoring) => {
    // With a max of 4, Mochi's roles are fine, but big spots need the spotlight.
    const spot = activeSpotlight(scoring);
    const big = spot !== null ? spot + 1 : 6;
    return balance([['Mochi', big, 4], ['Bean', 1, 1]]);
  });
  assert.ok(s);
  assert.equal(s.scoring.spotlight, 3);
  assert.equal(s.maxAwards, 4);
  assert.equal(suggestionSummary(s), 'Suggested: Both · Spotlight 3 → 2 people get a big spot (was 2)');
});

test('whenNothingClearsItSuggestsTheBestFoundAndSaysSo', () => {
  const stuck = (scoring: ScoringSettings) => balance([['Mochi', 10 + (activeSpotlight(scoring) ?? 5), 3], ['Bean', 0, 1]]);
  const s = suggestion(defaultScoringSettings(), null, stuck);
  assert.ok(s);
  assert.equal(s.scoring.spotlight, 1);
  assert.ok(!s.clears);
  assert.ok(suggestionSummary(s).endsWith('(still lopsided: Mochi would win 11)'), suggestionSummary(s));
});

test('whenTheTopTwoTripItTheLineNamesBoth', () => {
  const b = balance([['Mochi', 3, 3], ['Bean', 2, 2]], 12);
  assert.equal(b.lopsidedLine, 'Mochi and Bean would win 5 of 12 awards.');
});

// MARK: ShowHostTests

const newStore = () => new ArchiveStore(fs.mkdtempSync(path.join(os.tmpdir(), 'recap-host-')));

function emptyArchive(guildID: string, guildName: string): ServerArchive {
  const now = Date.now();
  return { guildID, guildName, rangeStart: now, rangeEnd: now, users: {}, channels: [], messages: [], includesReactors: true, lastUpdated: now };
}

test('savesEachServersHostWithoutListingItAsAServer', () => {
  // A numeric ID, as Discord's are: the Windows store lists only archives named like one (the Mac test uses "g1").
  const store = newStore();
  store.save(emptyArchive('111', 'Friends'));
  assert.equal(store.showHostID('111'), null);

  store.saveShowHostID('111', 'alice');

  assert.equal(store.showHostID('111'), 'alice');
  assert.equal(store.showHostID('222'), null);
  assert.deepEqual(store.savedServers().map((s) => s.guildID), ['111']);
});

test('clearingTheHostSkipsNobody', () => {
  const store = newStore();
  store.saveShowHostID('g1', 'alice');

  store.saveShowHostID('g1', null);
  assert.equal(store.showHostID('g1'), null);

  store.saveShowHostID('g1', 'bob');
  store.saveShowHostID('g1', '');
  assert.equal(store.showHostID('g1'), null);
});

test('theHostsOwnVotesDontCountButEveryoneElsesDo', () => {
  const server = statsArchive([statsMessage('1', 'alice', 'hi'), statsMessage('2', 'alice', 'hi again'), statsMessage('3', 'bob', 'hey')]);
  const show = new ServerResults(server, { omitted: new Set(), nsfwOverride: null }).makeShow('carl');
  openWithVoting(show, 'yapper');

  const hostCounted = show.receive('carl', 'alice', Date.now());
  const guestCounted = show.receive('bob', 'alice', Date.now());

  assert.equal(hostCounted, false);
  assert.ok(guestCounted);
  assert.equal(ids(show.voters)!.includes('carl'), false);
});

test('savesEachServersVoteChannel', () => {
  const store = newStore();
  assert.equal(store.voteChannelID('g1'), null);

  store.saveVoteChannelID('g1', 'c9');

  assert.equal(store.voteChannelID('g1'), 'c9');
  assert.equal(store.voteChannelID('g2'), null);
  store.saveVoteChannelID('g1', null);
  assert.equal(store.voteChannelID('g1'), null);
});

test('theOldShowChannelFileIsTheVoteChannel', () => {
  const store = newStore();
  fs.mkdirSync(store.directory, { recursive: true });
  fs.writeFileSync(path.join(store.directory, 'g1-show-channel.txt'), 'c9', 'utf8');

  assert.equal(store.voteChannelID('g1'), 'c9');
});

test.skip('slidesGoToTheVoteChannelUntilAPostChannelIsPicked', () => {
  // Skipped: ArchiveStore has no post channel (postChannelID / savedPostChannelID / savePostChannelID) on Windows; no slide posting.
});
