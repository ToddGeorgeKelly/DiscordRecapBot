// Ported from the Mac app's AwardShowTests.swift, NumberRoundTests.swift, and FullChartTests.swift:
// the awards show prediction game (grid, votes, reveal, scoring), number rounds, and the full chart.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  type AwardColumn, type GridColumn, AwardShow, candidateMatches, chartMaxValue, columnOf, columnTitle, gridColumnTitle,
  newestVotesIn,
} from '../src/core/awardShow';
import { AFTER_HOURS_AWARDS, ALL_AWARDS, COLUMNS } from '../src/core/awards';
import { ShowSession } from '../src/core/showSession';
import { type GuessMode, type Tile, guessersLine, isMosts, isSplit, stageGuessersLine, tileGuessersLine } from '../src/core/showTile';
import { numberAnswer, numberGuess, numberPoints } from '../src/core/numberRound';
import { MOSTS_STAT_EMOJI, type MostsStat } from '../src/core/mostsCard';
import { type ScoringSettings, defaultScoringSettings } from '../src/core/scoring';
import type { ArchivedUser, Leaderboard } from '../src/core/types';

// MARK: Fixtures (AwardShowTests)

const start = 1_700_000_000_000;
const at = (seconds: number) => start + seconds * 1000;

const capitalized = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

function board(id: string, values: [string, number][]): Leaderboard {
  return {
    id, title: id, blurb: '', category: 'Activity',
    entries: values.map(([who, value]) => ({ id: who, label: capitalized(who), value, people: [who] })),
  };
}

function pairBoard(id: string, values: [string[], number][]): Leaderboard {
  return {
    id, title: id, blurb: '', category: 'Pairs',
    entries: values.map(([people, value]) => ({ id: people.join('+'), label: people.map(capitalized).join(' & '), value, people })),
  };
}

function makeUsers(): Record<string, ArchivedUser> {
  const users: Record<string, ArchivedUser> = {};
  for (const name of ['alice', 'bob', 'carl', 'dana', 'eve', 'fred', 'gina', 'host']) {
    users[name] = { id: name, displayName: capitalized(name), isBot: false };
  }
  users.robo = { id: 'robo', displayName: 'Robo', isBot: true };
  return users;
}

/** Yapper goes to Alice, Weekend is a tie between Bob and Carl, Duo goes to Alice & Bob.
 *  `mosts` are Server Mosts boards for the Server Mosts column. */
function show(o: { hidden?: string[]; afterHours?: Leaderboard[]; mosts?: Leaderboard[] } = {}): AwardShow {
  return new AwardShow({
    boards: [
      board('messages', [['alice', 50], ['bob', 30], ['robo', 10]]),
      board('weekend', [['bob', 7], ['carl', 7], ['alice', 2]]),
      board('averageLength', [['alice', 40], ['bob', 3], ['carl', 3], ['dana', 0]]),
      pairBoard('duos', [[['alice', 'bob'], 12], [['carl', 'dana'], 4]]),
    ],
    afterHoursBoards: o.afterHours ?? [], users: makeUsers(), hidden: new Set(o.hidden ?? []), hostID: 'host',
    serverMosts: o.mosts ?? [],
  });
}

/** ServerMosts.Stat's title and blurb, for the two stats these tests use. */
const STATS: Partial<Record<MostsStat, { title: string; blurb: string }>> = {
  busiestDay: { title: 'Busiest day', blurb: 'The single day with the most messages.' },
  topWords: { title: 'Most-used word', blurb: 'Words typed the most, skipping filler like “the” and “lol”.' },
};

/** A Server Mosts board, top pick first. */
function mostsBoard(stat: MostsStat, values: [string, number][]): Leaderboard {
  return {
    id: stat, title: STATS[stat]!.title, blurb: STATS[stat]!.blurb, category: 'Server Mosts',
    entries: values.map(([id, value]) => ({ id, label: id, value, people: [] })),
  };
}

const twoMosts = () => [mostsBoard('busiestDay', [['2026-03-03', 900], ['2026-07-04', 800]]), mostsBoard('topWords', [['pizza', 50]])];

function tile(id: string, game: AwardShow): Tile | undefined {
  return game.tiles.flatMap((c) => c.tiles).find((t) => t.award.id === id);
}

/** A grid column as a short name: the award column's ID, or "serverMosts" / "other". */
const columnName = (c: GridColumn) => (c.kind === 'award' ? c.column : c.kind);
const columnNames = (game: AwardShow) => game.tiles.map((c) => columnName(c.column));
const tileIDs = (game: AwardShow, column: number) => game.tiles[column].tiles.map((t) => t.award.id);

/** Opening a tile and its voting in one go (VotingRoundTests.swift's test extension). */
function openWithVoting(game: AwardShow, awardID: string, mode: GuessMode = 'winner'): boolean {
  if (!game.open(awardID)) return false;
  game.setGuessMode(mode);
  game.openVoting();
  return true;
}

function selectAndOpenVoting(session: ShowSession, awardID: string, mode: GuessMode = 'winner'): boolean {
  if (!session.select(awardID)) return false;
  session.setGuessMode(mode);
  session.openVoting();
  return true;
}

const person = (id: string) => ({ id, name: capitalized(id) });

// MARK: Columns

test('everyAwardHasExactlyOneColumn', () => {
  for (const award of [...ALL_AWARDS, ...AFTER_HOURS_AWARDS]) {
    const columns = COLUMNS.filter((c) => c.awardIDs.includes(award.id));
    assert.equal(columns.length, 1, `${award.id} is in ${columns.length} columns`);
  }
  const known = new Set([...ALL_AWARDS, ...AFTER_HOURS_AWARDS].map((a) => a.id));
  for (const column of COLUMNS) {
    for (const id of column.awardIDs) assert.ok(known.has(id), `${column.id} lists unknown award ${id}`);
  }
});

test('columnsHaveTitlesInShowOrder', () => {
  const allColumns: AwardColumn[] = ['volumeAndTiming', 'crowdFavorites', 'style', 'accidental', 'pairs', 'leastOfUs', 'houseRules', 'afterHours'];
  assert.deepEqual(allColumns.map(columnTitle), [
    'Volume & Timing', 'Crowd Favorites', 'Style', 'Accidental', 'Pairs', 'The Least Of Us', 'House Rules', '🔞 After Hours',
  ]);
  assert.equal(columnOf(ALL_AWARDS.find((a) => a.id === 'jinx')!), 'pairs');
  assert.equal(columnOf(AFTER_HOURS_AWARDS[0]), 'afterHours');
});

// MARK: Grid

test('awardsWithNoWinnerAreLeftOffTheGrid', () => {
  const game = show();
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'other']);
  assert.deepEqual(tileIDs(game, 0), ['yapper', 'novelist', 'weekend']);
  assert.ok(game.tiles.flatMap((c) => c.tiles).every((t) => t.state === 'notRun'));
});

test('awardsTheHostHidesAreLeftOff', () => {
  const game = show();
  game.awardSettings = { ...game.awardSettings, overrides: { yapper: 'hide', duo: 'hide' } };
  // Two tiles left in Volume & Timing, so it folds into Other with Few Words Needed.
  assert.deepEqual(columnNames(game), ['other']);
  assert.deepEqual(tileIDs(game, 0), ['novelist', 'weekend', 'few_words']);
  assert.equal(openWithVoting(game, 'yapper'), false);
});

test('awardsWithTooFewPeopleAreLeftOffUnlessForcedOn', () => {
  const game = show();
  game.awardSettings = { ...game.awardSettings, minimumPeople: 3 };
  assert.equal(tile('duo', game), undefined); // only 2 pairs
  assert.notEqual(tile('yapper', game), undefined);

  game.awardSettings = { ...game.awardSettings, overrides: { duo: 'show' } };
  assert.notEqual(tile('duo', game), undefined);
});

test('afterHoursTilesShowOnlyWhenTurnedOn', () => {
  const game = show({ afterHours: [board('nsfwMessages', [['eve', 9]])] });
  assert.ok(!columnNames(game).includes('afterHours'));
  game.includesAfterHours = true;
  assert.equal(columnNames(game).at(-1), 'afterHours');
  assert.deepEqual(game.tiles.at(-1)?.tiles.map((t) => t.award.id), ['thirstiest']);
});

// MARK: Other column

test('columnsWithOneOrTwoTilesFoldIntoOtherInShowOrder', () => {
  // Pairs has only Duo and The Least Of Us only Few Words Needed tonight.
  const game = show();
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'other']);
  assert.deepEqual(tileIDs(game, 1), ['duo', 'few_words']);
  assert.equal(gridColumnTitle({ kind: 'other' }), 'Other');
});

test('aSingleSmallColumnStillFoldsIntoOther', () => {
  const game = show();
  game.awardSettings = { ...game.awardSettings, overrides: { duo: 'hide' } };
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'other']);
  assert.deepEqual(tileIDs(game, 1), ['few_words']);
});

test('columnsWithThreeTilesStayPut', () => {
  const boards = [
    board('messages', [['alice', 50]]),
    board('averageLength', [['alice', 40], ['bob', 3]]),
    board('reactionsPerMessage', [['alice', 4], ['bob', 1]]),
    board('messagesTenPlus', [['alice', 40], ['carl', 12]]),
  ];
  let game = new AwardShow({ boards, afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host' });
  assert.deepEqual(columnNames(game), ['leastOfUs', 'other']);
  assert.deepEqual(tileIDs(game, 0), ['few_words', 'tough_crowd', 'ghost']);
  // Other keeps the source columns' order: Volume & Timing, then Crowd Favorites' Hit Rate.
  assert.deepEqual(tileIDs(game, 1), ['yapper', 'novelist', 'hit_rate']);
  boards.pop();
  game = new AwardShow({ boards, afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host' });
  assert.deepEqual(columnNames(game), ['other']);
  assert.deepEqual(tileIDs(game, 0), ['yapper', 'novelist', 'hit_rate', 'few_words', 'tough_crowd']);
});

test('afterHoursNeverFoldsAndComesAfterOther', () => {
  const game = show({ afterHours: [board('nsfwMessages', [['eve', 9]])] });
  game.includesAfterHours = true;
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'other', 'afterHours']);
  assert.deepEqual(tileIDs(game, 2), ['thirstiest']);
});

test('foldedTilesStillPlay', () => {
  const game = show();
  assert.deepEqual(game.tile('duo')?.winners.map((e) => e.label), ['Alice & Bob']);
  assert.ok(openWithVoting(game, 'duo'));
  game.reveal();
  assert.equal(game.tile('duo')?.state, 'revealed');
  assert.equal(game.progress, '1 of 5 awards revealed');
});

// MARK: Server Mosts column

test('serverMostsColumnSitsBeforeOtherAndNeverFolds', () => {
  const game = show({ mosts: twoMosts() });
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'serverMosts', 'other']);
  assert.deepEqual(tileIDs(game, 1), ['mosts-busiestDay', 'mosts-topWords']);
  assert.equal(gridColumnTitle({ kind: 'serverMosts' }), 'Server Mosts');
  const day = game.tile('mosts-busiestDay');
  assert.equal(day?.award.name, 'Busiest day');
  assert.equal(day?.award.goesTo, STATS.busiestDay!.blurb);
  assert.equal(day?.award.emoji, '📅');
  assert.equal(day?.mosts?.top.id, '2026-03-03');
  assert.deepEqual(day?.mosts?.runnersUp.map((e) => e.id), ['2026-07-04']);
  assert.equal(day && isMosts(day), true);
  assert.equal(isMosts(game.tile('yapper')!), false);
  assert.equal(day?.winners.length, 0);
});

test('everyStatHasAnEmoji', () => {
  const stats: MostsStat[] = ['mostUsedEmoji', 'popularGames', 'pingedGames', 'busiestChats', 'busiestDay', 'busiestMonth', 'topSites', 'topGIFs', 'topWords'];
  for (const stat of stats) assert.ok((MOSTS_STAT_EMOJI[stat] ?? '') !== '', stat);
});

test('openingAServerMostsTileRevealsItWithNoVotes', () => {
  const game = show({ mosts: twoMosts() });
  assert.ok(openWithVoting(game, 'mosts-busiestDay'));
  assert.equal(game.predicting, null);
  assert.equal(game.tile('mosts-busiestDay')?.state, 'revealed');
  assert.equal(game.receive('bob', 'alice', at(1)), false);
  assert.equal(game.tally, undefined);
  assert.deepEqual(game.votesIn, []);
  assert.equal(game.progress, '1 of 7 awards revealed');
  // Another tile can open right after.
  assert.ok(openWithVoting(game, 'yapper'));
});

test('aServerMostsTileWaitsWhileAnotherTakesPredictions', () => {
  const game = show({ mosts: twoMosts() });
  openWithVoting(game, 'yapper');
  assert.equal(openWithVoting(game, 'mosts-busiestDay'), false);
  assert.equal(game.tile('mosts-busiestDay')?.state, 'notRun');
  assert.equal(game.predicting, 'yapper');
});

test('serverMostsTilesCanRunAgain', () => {
  const game = show({ mosts: twoMosts() });
  openWithVoting(game, 'mosts-topWords');
  game.runAgain('mosts-topWords');
  assert.equal(game.tile('mosts-topWords')?.state, 'notRun');
  assert.ok(openWithVoting(game, 'mosts-topWords'));
  assert.equal(game.tile('mosts-topWords')?.state, 'revealed');
});

test('theScoreboardIgnoresServerMostsTiles', () => {
  const game = show({ mosts: twoMosts() });
  openWithVoting(game, 'mosts-busiestDay');
  assert.equal(game.scoreboard.length, 0);
  openWithVoting(game, 'yapper');
  game.receive('bob', 'alice', at(1));
  game.reveal();
  assert.deepEqual(game.scoreboard.map((s) => s.id), ['bob']);
  assert.equal(game.scoreboard[0]?.points, 1);
});

test('theHostCanLeaveTheServerMostsColumnOut', () => {
  const game = show({ mosts: twoMosts() });
  assert.ok(game.includesServerMosts);
  game.includesServerMosts = false;
  assert.deepEqual(columnNames(game), ['volumeAndTiming', 'other']);
  assert.equal(openWithVoting(game, 'mosts-busiestDay'), false);
  assert.equal(game.progress, '5 awards tonight');
});

test('theAwardLimitDoesntTouchServerMosts', () => {
  const game = show({ mosts: twoMosts() });
  game.maxAwardsPerPerson = 1;
  assert.equal(game.tiles.find((c) => c.column.kind === 'serverMosts')?.tiles.length, 2);
  assert.deepEqual(game.runnersUp('mosts-busiestDay'), [], "a Mosts tile's runners-up live on its card");
});

test('tiedWinnersShareTheTile', () => {
  const game = show();
  assert.deepEqual(tile('weekend', game)?.winners.map((e) => e.label), ['Bob', 'Carl']);
  // "Least" ties: the lowest value above zero.
  assert.deepEqual(tile('few_words', game)?.winners.map((e) => e.label), ['Bob', 'Carl']);
  assert.deepEqual(tile('yapper', game)?.winners.map((e) => e.label), ['Alice']);
});

// MARK: Running a tile

test('onlyOneTileCanBePredictingAtATime', () => {
  const game = show();
  assert.ok(openWithVoting(game, 'yapper'));
  assert.equal(game.predicting, 'yapper');
  assert.equal(tile('yapper', game)?.state, 'predicting');
  assert.equal(openWithVoting(game, 'weekend'), false);
  assert.equal(openWithVoting(game, 'nope'), false);
  game.reveal();
  assert.equal(game.predicting, null);
  assert.equal(tile('yapper', game)?.state, 'revealed');
  assert.equal(openWithVoting(game, 'yapper'), false, 'a revealed tile has to be run again first');
  assert.ok(openWithVoting(game, 'weekend'));
});

test('votesOnlyCountWhileATileIsPredicting', () => {
  const game = show();
  assert.equal(game.receive('bob', 'alice', at(0)), false);
  openWithVoting(game, 'yapper');
  assert.ok(game.receive('bob', 'alice', at(1)));
  game.reveal();
  assert.equal(game.receive('carl', 'alice', at(2)), false);
  assert.deepEqual(tile('yapper', game)?.correctGuessers, [person('bob')]);
});

// MARK: Votes

test('mentionsAreVotes', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  assert.ok(game.receive('bob', 'def <@alice> lol', at(0)));
  assert.ok(game.receive('carl', '<@!alice>', at(1)));
  assert.deepEqual(game.votes, new Map([['bob', 'alice'], ['carl', 'alice']]));
});

test('typedNamesMatchLoosely', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  assert.ok(game.receive('bob', '  ALICE ', at(0)));
  assert.ok(game.receive('carl', '@alice', at(1)));
  assert.ok(game.receive('dana', '@ Alice!', at(2)));
  assert.equal(game.receive('eve', "I think it's alice", at(3)), false);
  assert.equal(game.receive('fred', 'zzz', at(4)), false);
  assert.deepEqual(game.votes, new Map([['bob', 'alice'], ['carl', 'alice'], ['dana', 'alice']]));
});

test('candidatesCanBeMatchedByAnyOfTheirNames', () => {
  const candidate = { id: 'alice', names: ['Alice', 'ally_cat', 'Queen A'] };
  assert.ok(candidateMatches(candidate, 'ALLY_CAT'));
  assert.ok(candidateMatches(candidate, '@queen a'));
  assert.ok(!candidateMatches(candidate, 'ally'));
});

test('theLastVoteCounts', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('bob', 'carl', at(5));
  game.receive('bob', 'alice', at(9));
  // Arrives late but was sent earlier: doesn't replace the newer vote.
  game.receive('bob', 'dana', at(7));
  assert.deepEqual(game.votes, new Map([['bob', 'alice']]));
});

test('botsAndTheHostCannotVote', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  assert.equal(game.receive('robo', 'alice', at(0)), false);
  assert.equal(game.receive('host', 'alice', at(1)), false);
  assert.equal(game.votes.size, 0);
});

test('votesForBotsAndHiddenPeopleAreIgnored', () => {
  const game = show({ hidden: ['dana'] });
  openWithVoting(game, 'yapper');
  assert.equal(game.receive('bob', 'robo', at(0)), false);
  assert.equal(game.receive('bob', '<@dana>', at(1)), false);
  assert.equal(game.receive('bob', 'dana', at(2)), false);
  assert.equal(game.votes.size, 0);
});

test('hiddenPeopleCannotVote', () => {
  const game = show({ hidden: ['dana'] });
  openWithVoting(game, 'yapper');
  const counted = game.receive('dana', 'alice', at(0));
  assert.equal(counted, false);
  assert.equal(game.votes.size, 0);
});

test('votersNotInTheArchiveUseTheNameTheyCameWith', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('newbie', 'alice', at(0), 'Newbie');
  game.reveal();
  assert.deepEqual(game.scoreboard.map((s) => s.name), ['Newbie']);
});

test('votesInListsEveryoneWhoseVoteLandedNewestLast', () => {
  const game = show();
  assert.deepEqual(game.votesIn, []);
  openWithVoting(game, 'yapper');
  game.receive('bob', 'alice', at(3));
  game.receive('dana', 'bob', at(2));
  game.receive('carl', 'alice', at(1));
  game.receive('eve', 'nobody we know', at(5));
  game.receive('bob', 'carl', at(4)); // a changed vote moves to the end

  assert.deepEqual(game.votesIn, [person('carl'), person('dana'), person('bob')]);

  game.reveal();
  assert.deepEqual(game.votesIn, []);
});

test('votesInKeepsTheNewestNamesWhenThereAreTooMany', () => {
  const names = Array.from({ length: 12 }, (_, i) => `P${i + 1}`);

  const capped = newestVotesIn(names, 5);
  assert.deepEqual(capped.shown, ['P8', 'P9', 'P10', 'P11', 'P12']);
  assert.equal(capped.earlier, 7);

  const all = newestVotesIn(names.slice(0, 3), 5);
  assert.deepEqual(all.shown, ['P1', 'P2', 'P3']);
  assert.equal(all.earlier, 0);
});

// MARK: Tally and reveal

test('tallyShowsTheMostPredictedPicksWithTiesShared', () => {
  const game = show();
  assert.equal(game.tally, undefined);
  openWithVoting(game, 'yapper');
  assert.equal(game.tally, undefined);
  game.receive('bob', 'alice', at(0));
  game.receive('carl', 'dana', at(1));
  game.receive('dana', 'alice', at(2));
  game.receive('eve', 'dana', at(3));
  game.receive('fred', 'bob', at(4));
  assert.deepEqual(game.tally, { leaders: [person('alice'), person('dana')], votes: 2, total: 5 });
});

test('aVoteForAnyTiedWinnerIsCorrect', () => {
  const game = show();
  openWithVoting(game, 'weekend');
  game.receive('alice', 'bob', at(0));
  game.receive('dana', 'carl', at(1));
  game.receive('eve', 'alice', at(2));
  game.reveal();
  assert.deepEqual(tile('weekend', game)?.correctGuessers, [person('alice'), person('dana')]);
});

test('aVoteForEitherHalfOfTheWinningPairIsCorrect', () => {
  const game = show();
  openWithVoting(game, 'duo');
  game.receive('carl', 'alice', at(0));
  game.receive('dana', '<@bob>', at(1));
  game.receive('eve', 'carl', at(2));
  game.reveal();
  assert.deepEqual(tile('duo', game)?.correctGuessers, [person('carl'), person('dana')]);
});

// MARK: Guessers line

test('guessersLineShowsUpToThreeNames', () => {
  assert.equal(guessersLine([]), 'Nobody saw it coming');
  assert.equal(guessersLine(['Sam']), '✅ Sam');
  assert.equal(guessersLine(['Sam', 'Jo', 'Al']), '✅ Sam, Jo, Al');
  assert.equal(guessersLine(['Sam', 'Jo', 'Al', 'Bo']), '✅ Sam, Jo, +2 more');
  assert.equal(guessersLine(['A', 'B', 'C', 'D', 'E', 'F']), '✅ A, B, +4 more');
});

test('revealedTileHasItsGuessersLine', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('bob', 'carl', at(0));
  game.reveal();
  assert.equal(tileGuessersLine(tile('yapper', game)!), 'Nobody saw it coming');
});

// MARK: Run again

test('runAgainResetsTheTileAndTakesBackItsPoints', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('bob', 'alice', at(0));
  game.reveal();
  assert.deepEqual(game.scoreboard.map((s) => s.points), [1]);
  game.runAgain('yapper');
  assert.equal(tile('yapper', game)?.state, 'notRun');
  assert.equal(tile('yapper', game)?.correctGuessers.length, 0);
  assert.deepEqual(game.scoreboard, []);
  assert.ok(openWithVoting(game, 'yapper'));
  assert.equal(game.votes.size, 0, "old votes don't carry over");
});

test('runAgainOnAPredictingTileCancelsIt', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('bob', 'alice', at(0));
  game.runAgain('yapper');
  assert.equal(game.predicting, null);
  assert.equal(tile('yapper', game)?.state, 'notRun');
  assert.equal(game.votes.size, 0);
});

// MARK: Scoreboard

test('scoreboardRanksPredictorsWithTiesSharingARank', () => {
  const game = show();
  openWithVoting(game, 'yapper');
  game.receive('bob', 'alice', at(0));
  game.receive('carl', 'alice', at(1));
  game.receive('dana', 'alice', at(2));
  game.receive('eve', 'bob', at(3));
  game.reveal();
  openWithVoting(game, 'weekend');
  game.receive('carl', 'bob', at(4));
  game.receive('bob', 'carl', at(5));
  game.receive('dana', 'alice', at(6));
  game.reveal();

  const scores = game.scoreboard;
  assert.deepEqual(scores.map((s) => s.name), ['Bob', 'Carl', 'Dana', 'Eve']);
  assert.deepEqual(scores.map((s) => s.points), [2, 2, 1, 0]);
  assert.deepEqual(scores.map((s) => s.rank), [1, 1, 3, 4]);
  assert.equal(scores[0]?.id, 'bob');
});

// MARK: - NumberRoundTests

// MARK: Reading a guess

test('readsTheFirstNumber', () => {
  const cases: [string, number][] = [
    ['1500', 1500], ['1,500', 1500], ['1.5k', 1500], ['~2k msgs', 2000], ['42%', 42], ['i think 300 or 400', 300],
    ['12.5', 12.5], ['1,234,567', 1_234_567], ['2K', 2000], ['1.2m', 1_200_000], ['-40', 40], ['.5', 0.5],
    ['<@123456> 77', 77], ['<:pog:998877> 5', 5], ['5 messages', 5], ['1,5', 1], ["it's 2kids", 2],
  ];
  for (const [text, expected] of cases) assert.equal(numberGuess(text), expected, text);
});

test('ignoresMessagesWithoutANumber', () => {
  for (const text of ['alice', '', 'no idea!', '<@123456>', 'k', '%']) assert.equal(numberGuess(text), null, text);
});

// MARK: Scoring

const guesses = (o: Record<string, number>) => new Map(Object.entries(o));

test('closestThreeGet321', () => {
  const points = numberPoints(guesses({ a: 48, b: 60, c: 30, d: 50, e: 100 }), 50);
  assert.deepEqual(points, guesses({ d: 3, a: 2, b: 1 }));
});

test('tiesShareAPlaceAndTheNextDistanceTakesTheNextPlace', () => {
  // 45 and 55 are both 5 away: 3 each. 40 is next (2), 70 after (1), 0 gets nothing.
  const points = numberPoints(guesses({ a: 45, b: 55, c: 40, d: 70, e: 0 }), 50);
  assert.deepEqual(points, guesses({ a: 3, b: 3, c: 2, d: 1 }));
});

test('sameGuessesShareToo', () => {
  const points = numberPoints(guesses({ a: 10, b: 10, c: 10, d: 30 }), 12);
  assert.deepEqual(points, guesses({ a: 3, b: 3, c: 3, d: 2 }));
});

test('noGuessesNoPoints', () => {
  assert.equal(numberPoints(new Map(), 5).size, 0);
});

// MARK: A number round

function numberSession(): ShowSession {
  const session = new ShowSession(show(), []);
  selectAndOpenVoting(session, 'yapper', 'number');
  return session;
}

// Swift's enterPrediction stamps each guess with Date(), which is always later than the one before. Date.now() can
// repeat within a millisecond, so these tests pass strictly increasing times instead.
let clock = start;
const enter = (session: ShowSession, voterID: string, text: string) => session.enterPrediction(voterID, text, ++clock);

test('guessesCountOnlyWithANumberAndTheLastOneWins', () => {
  const session = numberSession();
  assert.equal(enter(session, 'bob', 'maybe 40?'), '40');
  assert.equal(enter(session, 'bob', 'alice'), undefined, 'no number');
  assert.equal(enter(session, 'carl', '1.5k'), '1,500');
  assert.equal(enter(session, 'bob', '52'), '52');
  assert.deepEqual(session.show.numberGuesses, guesses({ bob: 52, carl: 1500 }));
  assert.equal(session.show.votes.size, 0, 'no winner picks in a number round');
  assert.deepEqual(session.show.votesIn.map((p) => p.id), ['carl', 'bob']);
  assert.equal(session.show.tally, undefined);
});

test('theSameVotersAreLeftOut', () => {
  const game = show({ hidden: ['eve'] });
  openWithVoting(game, 'yapper', 'number');
  assert.equal(game.receive('host', '50', at(1)), false);
  assert.equal(game.receive('robo', '50', at(1)), false);
  assert.equal(game.receive('eve', '50', at(1)), false);
  assert.equal(game.receive('dana', '50', at(1)), true);
  // An older message read late doesn't replace a newer guess.
  assert.equal(game.receive('dana', '10', at(0)), false);
  assert.deepEqual(game.numberGuesses, guesses({ dana: 50 }));
});

test('revealScoresTheGuessesAndTheTileShowsThem', () => {
  const session = numberSession();
  // Alice sent 50.
  enter(session, 'bob', '45');
  enter(session, 'carl', '55');
  enter(session, 'dana', '40');
  enter(session, 'eve', '70');
  enter(session, 'fred', '1000');
  session.reveal();
  const current = session.currentTile!;
  assert.equal(current.guessMode, 'number');
  assert.equal(numberAnswer(current)?.value, 50);
  assert.equal(numberAnswer(current)?.text, '50');
  assert.deepEqual(current.numberScores.map((s) => s.guesser.name), ['Bob', 'Carl', 'Dana', 'Eve']);
  assert.deepEqual(current.numberScores.map((s) => s.points), [3, 3, 2, 1]);
  assert.equal(current.numberScores[0]?.guess, 45);
  assert.deepEqual(current.correctGuessers.map((p) => p.name), ['Bob', 'Carl', 'Dana', 'Eve']);
  assert.equal(tileGuessersLine(current), '🎯 Bob 3 · Carl 3 · +2 more');
  assert.equal(stageGuessersLine(current), '🎯 Bob 3 · Carl 3 · +2 more');
  assert.deepEqual(session.show.scoreboard.map((s) => s.name), ['Bob', 'Carl', 'Dana', 'Eve', 'Fred']);
  assert.deepEqual(session.show.scoreboard.map((s) => s.points), [3, 3, 2, 1, 0]);
  assert.deepEqual(session.show.scoreboard.map((s) => s.rank), [1, 1, 3, 4, 5]);
});

test('tileLineWithThreeOrFewerScorers', () => {
  const session = numberSession();
  enter(session, 'bob', '50');
  enter(session, 'carl', '40');
  enter(session, 'dana', '10');
  session.reveal();
  assert.equal(tileGuessersLine(session.currentTile!), '🎯 Bob 3 · Carl 2 · Dana 1');
});

test('nobodyGuessingSaysSo', () => {
  const session = numberSession();
  session.reveal();
  assert.equal(tileGuessersLine(session.currentTile!), 'Nobody guessed');
  assert.ok(!session.hasScoreboard);
});

test('theScoreboardSumsWinnerAndNumberRounds', () => {
  const session = new ShowSession(show(), []);
  selectAndOpenVoting(session, 'yapper', 'number');
  enter(session, 'bob', '50'); // 3
  enter(session, 'carl', '20'); // 2
  session.reveal();
  session.backToGrid();
  selectAndOpenVoting(session, 'weekend');
  enter(session, 'carl', 'carl'); // +1
  enter(session, 'bob', 'alice'); // 0
  session.reveal();
  assert.deepEqual(session.show.scoreboard.map((s) => s.name), ['Bob', 'Carl']);
  assert.deepEqual(session.show.scoreboard.map((s) => s.points), [3, 3]);
});

// MARK: The number to guess

test('theNumberIsTheMainWinnersCount', () => {
  const game = show();
  const weekend = numberAnswer(game.tile('weekend')!);
  assert.equal(weekend?.value, 7);
  assert.equal(weekend?.question, 'How many messages did the winner send on Saturdays and Sundays?');
  assert.equal(numberAnswer(game.tile('yapper')!)?.question, 'How many messages did the winner send?');
});

test('otherAwardsGetAGenericQuestion', () => {
  const answer = numberAnswer(show().tile('duo')!);
  assert.equal(answer?.value, 12);
  assert.equal(answer?.question, "What's the winner's number? The pair who reply to and ping each other most");
});

const scoringWith = (o: Partial<ScoringSettings>): ScoringSettings => ({ ...defaultScoringSettings(), ...o });

/** Night Owl in Both mode: Alice has the most late messages (80 of 400), Bob the best rate (60 of 100). */
function bothShow(spotlight: boolean): AwardShow {
  return new AwardShow({
    boards: [
      board('messages', [['alice', 400], ['bob', 100]]),
      board('nightOwl', [['alice', 80], ['bob', 60]]),
    ],
    afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host',
    scoring: scoringWith({ mode: 'both', minMessages: 100, spotlight: spotlight ? 1 : null }),
  });
}

test('inBothModeTheBigSpotsNumberIsGuessed', () => {
  const counted = bothShow(false).tile('night_owl')!;
  assert.equal(isSplit(counted), true);
  assert.equal(numberAnswer(counted)?.value, 80);
  assert.equal(numberAnswer(counted)?.text, '80');
});

test('aPercentIsGuessedAsAPercent', () => {
  const rated = bothShow(true).tile('night_owl')!;
  assert.equal(rated.perMessageLeads, true);
  assert.equal(numberAnswer(rated)?.value, 60);
  assert.equal(numberAnswer(rated)?.text, '60%');
  assert.equal(numberAnswer(rated)?.question, "What percent of the winner's messages? Most messages between midnight and 5 AM");
});

test('aPerMessageRateIsGuessedAsIs', () => {
  const game = new AwardShow({
    boards: [
      board('messages', [['alice', 20], ['bob', 10]]),
      board('repliesReceived', [['alice', 30], ['bob', 5]]),
    ],
    afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host',
    scoring: scoringWith({ mode: 'perMessage', minMessages: 10 }),
  });
  const answer = numberAnswer(game.tile('starter')!);
  assert.equal(answer?.value, 1.5);
  assert.equal(answer?.text, '1.5');
  assert.equal(answer?.question, 'How many replies per message did the winner get?');
});

// MARK: - FullChartTests

test('barsAreTheWinnersThenEveryoneElseBestFirst', () => {
  const game = new AwardShow({
    boards: [board('messages', [['alice', 50], ['bob', 30], ['carl', 30], ['dana', 4], ['eve', 0]])],
    afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host',
  });
  const chart = game.chart('yapper');
  assert.deepEqual(chart?.bars.map((b) => b.id), ['alice', 'bob', 'carl', 'dana'], 'nobody at zero');
  assert.deepEqual(chart?.bars.map((b) => b.isWinner), [true, false, false, false]);
  assert.deepEqual(chart?.bars.map((b) => b.valueText), ['50', '30', '30', '4']);
  assert.equal(chart?.bars[0]?.label, 'Alice');
  assert.equal(chart?.more, 0);
  assert.equal(chart?.caption, 'Most messages sent');
});

test('tiedWinnersAreAllHighlighted', () => {
  const chart = show().chart('weekend');
  assert.deepEqual(chart?.bars.map((b) => b.id), ['bob', 'carl', 'alice']);
  assert.deepEqual(chart?.bars.map((b) => b.isWinner), [true, true, false]);
});

test('leastAwardsGoFromTheBottomUp', () => {
  const chart = show().chart('few_words');
  // Bob and Carl tie at 3 for shortest; Dana's 0 doesn't count on a "least" board.
  assert.deepEqual(chart?.bars.map((b) => b.id), ['bob', 'carl', 'alice']);
  assert.deepEqual(chart?.bars.map((b) => b.isWinner), [true, true, false]);
});

test('hiddenAndCappedPeopleAreLeftOut', () => {
  const boards = [
    board('messages', [['alice', 50], ['bob', 30], ['carl', 20]]),
    board('weekend', [['alice', 9], ['bob', 5], ['carl', 1]]),
  ];
  // Alice can win only one award; she keeps Weekend (the bigger lead), so Yapper passes to Bob without her.
  const capped = new AwardShow({
    boards, afterHoursBoards: [], users: makeUsers(), hidden: new Set(['dana']), hostID: 'host', maxAwardsPerPerson: 1,
  });
  assert.deepEqual(capped.chart('yapper')?.bars.map((b) => b.id), ['bob', 'carl']);
  assert.deepEqual(capped.chart('weekend')?.bars.map((b) => b.id), ['alice', 'bob', 'carl']);
});

test('longBoardsShowTheTop25AndHowManyMore', () => {
  const users = makeUsers();
  const entries: [string, number][] = [];
  for (let index = 0; index < 30; index++) {
    users[`p${index}`] = { id: `p${index}`, displayName: `P${index}`, isBot: false };
    entries.push([`p${index}`, 100 - index]);
  }
  const game = new AwardShow({ boards: [board('messages', entries)], afterHoursBoards: [], users, hidden: new Set(), hostID: 'host' });
  const chart = game.chart('yapper')!;
  assert.equal(chart.bars.length, 25);
  assert.equal(chart.bars.at(-1)?.id, 'p24');
  assert.equal(chart.more, 5);
  assert.equal(chartMaxValue(chart), 100);
});

test('aRateAwardChartsTheRates', () => {
  const game = new AwardShow({
    boards: [
      board('messages', [['alice', 100], ['bob', 10], ['carl', 20], ['dana', 50]]),
      board('nightOwl', [['alice', 10], ['bob', 5], ['carl', 0], ['dana', 25]]),
    ],
    afterHoursBoards: [], users: makeUsers(), hidden: new Set(), hostID: 'host',
    scoring: scoringWith({ mode: 'perMessage', minMessages: 10 }),
  });
  const chart = game.chart('night_owl');
  assert.deepEqual(chart?.bars.map((b) => b.id), ['bob', 'dana', 'alice'], 'nobody at 0%');
  assert.deepEqual(chart?.bars.map((b) => b.valueText), ['50%', '50%', '10%']);
  assert.deepEqual(chart?.bars.map((b) => b.isWinner), [true, true, false]);
  assert.equal(chart?.caption, 'Per message · 10+ messages');
});

test('noChartForServerMostsOrUnknownAwards', () => {
  const game = show({ mosts: twoMosts() });
  assert.equal(game.chart('mosts-busiestDay'), undefined);
  assert.equal(game.chart('nope'), undefined);
});

// MARK: On stage

function revealedSession(): ShowSession {
  const session = new ShowSession(show(), []);
  session.select('yapper');
  session.reveal();
  return session;
}

test('showFullChartOnlyAfterTheReveal', () => {
  const session = new ShowSession(show(), []);
  assert.ok(!session.canShowChart);
  session.select('yapper');
  assert.ok(!session.canShowChart);
  session.showChart();
  assert.ok(!session.isShowingChart);
  session.reveal();
  assert.ok(session.canShowChart);
  session.showChart();
  assert.ok(session.isShowingChart);
  assert.equal(session.currentChart?.bars[0]?.id, 'alice');
  session.hideChart();
  assert.ok(!session.isShowingChart);
  assert.deepEqual(session.screen, { kind: 'award', id: 'yapper' });
});

test('leavingTheAwardPutsTheChartAway', () => {
  const session = revealedSession();
  session.showChart();
  session.backToGrid();
  assert.ok(!session.isShowingChart);
  session.select('yapper');
  assert.ok(!session.isShowingChart, 'the winner view comes back first');

  session.showChart();
  session.runAgain('yapper');
  assert.ok(!session.isShowingChart);
});

test('spaceOnTheChartGoesBackToTheGrid', () => {
  const session = revealedSession();
  session.showChart();
  session.advance();
  assert.deepEqual(session.screen, { kind: 'grid' });
  assert.ok(!session.isShowingChart);
});

// Posting slides to Discord (Slide, SlidePost, SlideQueue in SlidePosting.swift) isn't in the Windows port.
test.skip('showingTheChartPostsItAsItsOwnSlide', () => {});
test.skip('theChartSlideIsOfferedOnceARound', () => {});
