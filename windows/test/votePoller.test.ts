// Ported from VotePollerTests.swift (VotePollerTests and ShowChatTests).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { POLL_INTERVAL_MS, VotePoller, type PollerState, type VoteFetch, type VoteSleep } from '../src/core/votePoller';
import { type DiscordMessage, DiscordError, NetworkError, snowflakeDate, snowflakeFor } from '../src/core/discord';
import { AwardShow } from '../src/core/awardShow';
import { type ChatMessage, ShowSession } from '../src/core/showSession';
import type { ArchivedUser, Category, Leaderboard } from '../src/core/types';

type Reply = { ok: DiscordMessage[] } | { error: unknown };

/** Hands out scripted replies to the poller's channel reads and records where each read started. */
class FakeChannel {
  readonly afters: string[] = [];
  /** Runs before each reply, e.g. to stop the poller mid-read. */
  onFetch: () => void = () => {};
  /** Holds every read open this long (ms), to test the final read's time limit. */
  delay = 0;

  constructor(private readonly replies: Reply[]) {}

  get fetch(): VoteFetch {
    return async (_channelID, after) => {
      this.afters.push(after);
      const reply = this.replies.shift() ?? { ok: [] };
      // Swift's Task.sleep here is cancelled when finish gives up; an unref'd timer stands in so the run doesn't wait.
      if (this.delay > 0) await new Promise<void>((resolve) => setTimeout(resolve, this.delay).unref());
      this.onFetch();
      if ('error' in reply) throw reply.error;
      return reply.ok;
    };
  }
}

/** Records the poller's sleeps without waiting, and cancels the loop after a set number. */
class SleepLog {
  readonly durations: number[] = [];
  constructor(private readonly cancelAfter: number) {}
  get sleep(): VoteSleep {
    return async (ms) => {
      this.durations.push(ms);
      if (this.durations.length >= this.cancelAfter) throw new Error('Cancelled');
    };
  }
}

/** Swift's `Task.sleep(for: .seconds(60))`: waits a minute unless cancelled. */
const longSleep: VoteSleep = (_ms, signal) => new Promise((resolve, reject) => {
  if (signal?.aborted) { reject(new Error('Cancelled')); return; }
  const timer = setTimeout(resolve, 60_000);
  timer.unref();
  signal?.addEventListener('abort', () => { clearTimeout(timer); reject(new Error('Cancelled')); }, { once: true });
});

const noSleep: VoteSleep = async () => {};

const opened = 1_767_225_600_000;

const id = (seconds: number) => String(BigInt(snowflakeFor(opened)) + (BigInt(seconds) << 22n));

function message(id: string, o: { by?: string; content?: string; bot?: boolean; type?: number; extra?: Record<string, unknown> } = {}): DiscordMessage {
  const author = o.by ?? 'bob';
  const json: Record<string, unknown> = {
    id, channel_id: 'c1', content: o.content ?? 'alice', type: 0, pinned: false,
    timestamp: '2026-01-01T00:00:00+00:00', edited_timestamp: null,
    author: { id: author, username: author }, mentions: [], attachments: [], reactions: [],
    ...(o.extra ?? {}),
  };
  json.type = o.type ?? 0;
  if (o.bot) json.author = { id: author, username: author, bot: true };
  return JSON.parse(JSON.stringify(json)) as DiscordMessage;
}

/** A poller whose deliveries land in `delivered`. */
function poller(channel: FakeChannel, sleep: VoteSleep = noSleep, delivered: (m: ChatMessage[]) => void = () => {}) {
  return new VotePoller('c1', 'general', 'yapper', opened, channel.fetch, delivered, sleep);
}

test('readsFromWhenTheTileOpenedAndDeliversOldestFirst', async () => {
  const channel = new FakeChannel([{ ok: [message(id(3), { by: 'carl' }), message(id(1), { by: 'bob' })] }]);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, noSleep, (m) => delivered.push(...m));

  const wait = await p.poll();

  assert.deepEqual(channel.afters, [snowflakeFor(opened)]);
  assert.deepEqual(delivered.map((m) => m.authorID), ['bob', 'carl']);
  assert.equal(delivered[0]?.date, snowflakeDate(id(1)));
  assert.equal(wait, POLL_INTERVAL_MS);
  assert.equal(p.messagesRead, 2);
});

test('eachReadStartsAfterTheNewestMessageSeen', async () => {
  const channel = new FakeChannel([{ ok: [message(id(5)), message(id(2))] }, { ok: [] }]);
  const p = poller(channel);

  await p.poll();
  await p.poll();

  assert.deepEqual(channel.afters, [snowflakeFor(opened), id(5)]);
});

test('botsAndSystemMessagesAreSkippedButStillMoveTheCursor', async () => {
  const channel = new FakeChannel([
    { ok: [message(id(1), { by: 'robo', bot: true }), message(id(2), { by: 'sys', type: 7 }), message(id(3), { type: 19 })] },
    { ok: [] },
  ]);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, noSleep, (m) => delivered.push(...m));

  await p.poll();
  await p.poll();

  assert.deepEqual(delivered.map((m) => m.id), [id(3)]);
  assert.equal(p.messagesRead, 1);
  assert.equal(channel.afters[channel.afters.length - 1], id(3));
});

test('voterNamesPreferServerNicknameThenDisplayName', async () => {
  const channel = new FakeChannel([{ ok: [
    message(id(1), { by: 'a', extra: { author: { id: 'a', username: 'a_1', global_name: 'Ann' }, member: { nick: 'Annie' } } }),
    message(id(2), { by: 'b', extra: { author: { id: 'b', username: 'b_1', global_name: 'Bea' } } }),
    message(id(3), { by: 'c', extra: { author: { id: 'c', username: 'c_1' } } }),
  ] }]);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, noSleep, (m) => delivered.push(...m));

  await p.poll();

  assert.deepEqual(delivered.map((m) => m.authorName), ['Annie', 'Bea', 'c_1']);
});

test('aFailedReadBacksOffAndKeepsTheCursor', async () => {
  const channel = new FakeChannel([
    { error: new DiscordError(429, 'slow down') },
    { error: new NetworkError() },
    { ok: [message(id(1))] },
  ]);
  const p = poller(channel);

  const first = await p.poll();
  const second = await p.poll();
  assert.notEqual(p.error, null);
  const third = await p.poll();

  assert.equal(first, 4_000);
  assert.equal(second, 8_000);
  assert.equal(third, POLL_INTERVAL_MS);
  assert.equal(p.error, null);
  assert.deepEqual(channel.afters, [snowflakeFor(opened), snowflakeFor(opened), snowflakeFor(opened)]);
});

test('backOffTopsOutAtThirtySeconds', async () => {
  const channel = new FakeChannel(Array.from({ length: 6 }, () => ({ error: new NetworkError() })));
  const p = poller(channel);
  const waits: number[] = [];
  for (let i = 0; i < 6; i++) waits.push(await p.poll());
  assert.equal(waits[waits.length - 1], 30_000);
});

test('theLoopSleepsBetweenReadsAndSurvivesErrors', async () => {
  const channel = new FakeChannel([{ error: new NetworkError() }, { ok: [message(id(1))] }, { ok: [] }]);
  const sleeps = new SleepLog(3);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, sleeps.sleep, (m) => delivered.push(...m));

  await p.run();

  assert.deepEqual(sleeps.durations, [4_000, POLL_INTERVAL_MS, POLL_INTERVAL_MS]);
  assert.equal(delivered.length, 1);
  assert.equal(channel.afters.length, 3);
});

test('stoppingDropsAReadThatWasInFlightAndEndsTheLoop', async () => {
  const channel = new FakeChannel([{ ok: [message(id(1))] }]);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, noSleep, (m) => delivered.push(...m));
  channel.onFetch = () => p.stop();

  await p.run();

  assert.equal(delivered.length, 0);
  assert.equal(p.state, 'stopped');
  assert.equal(channel.afters.length, 1);
});

test('finishingReadsOnceMoreSoLastSecondVotesCount', async () => {
  const channel = new FakeChannel([{ ok: [message(id(1))] }, { ok: [message(id(9), { by: 'carl' })] }]);
  const delivered: ChatMessage[] = [];
  const p = poller(channel, longSleep, (m) => delivered.push(...m));
  await p.poll();

  await p.finish();

  assert.deepEqual(delivered.map((m) => m.authorID), ['bob', 'carl']);
  assert.equal(channel.afters[channel.afters.length - 1], id(1));
  assert.equal(p.state, 'stopped');
});

test('finishingShowsWhileTheLastReadIsInFlightSoTheStageCanSayRevealing', async () => {
  const channel = new FakeChannel([{ ok: [] }]);
  const p = poller(channel, longSleep);
  let stateDuringRead: PollerState | undefined;
  channel.onFetch = () => { stateDuringRead = p.state; };

  await p.finish();

  assert.equal(stateDuringRead, 'finishing');
  assert.equal(p.state, 'stopped');
});

test('finishingGivesUpOnASlowReadSoTheRevealIsntHeldUp', async () => {
  const channel = new FakeChannel([{ ok: [message(id(1))] }]);
  channel.delay = 60_000;
  const delivered: ChatMessage[] = [];
  const p = poller(channel, noSleep, (m) => delivered.push(...m));

  await p.finish();

  assert.equal(delivered.length, 0);
  assert.equal(p.state, 'stopped');
});

// MARK: Status line

test('statusCountsMessagesRead', async () => {
  const channel = new FakeChannel([{ ok: [message(id(1))] }]);
  const p = poller(channel);
  assert.equal(p.status.text, 'Listening in #general · 0 messages read');
  await p.poll();
  assert.equal(p.status.text, 'Listening in #general · 1 message read');
  assert.equal(p.status.isProblem, false);
  assert.equal(p.status.note, undefined);
});

test('statusExplainsMissingPermissions', async () => {
  const channel = new FakeChannel([{ error: new DiscordError(403, 'Missing Access') }]);
  const p = poller(channel);
  await p.poll();
  assert.equal(p.status.text, "Can't read #general — the bot needs View Channel + Read Message History there");
  assert.ok(p.status.isProblem);
});

test('statusSaysWhenDiscordCantBeReached', async () => {
  const channel = new FakeChannel([{ error: new NetworkError() }]);
  const p = poller(channel);
  await p.poll();
  assert.equal(p.status.text, "Can't reach Discord — trying again");
  assert.ok(p.status.isProblem);
});

test('emptyMessagesMeanTheMessageContentIntentIsOff', async () => {
  const channel = new FakeChannel([{ ok: [message(id(1), { content: '' }), message(id(2), { content: 'alice' })] }]);
  const p = poller(channel);
  await p.poll();
  assert.equal(p.status.note?.includes('Message Content Intent'), true);
});

// MARK: ShowChatTests — chat votes reaching the show

const start = 1_700_000_000_000;
const at = (seconds: number) => start + seconds * 1000;
const capitalized = (s: string) => s[0].toUpperCase() + s.slice(1);

function board(id: string, values: [string, number][]): Leaderboard {
  return { id, title: id, blurb: '', category: 'Activity' as Category, entries: values.map(([w, v]) => ({ id: w, label: capitalized(w), value: v, people: [w] })) };
}

function gameShow(): AwardShow {
  const users: Record<string, ArchivedUser> = {};
  for (const name of ['alice', 'bob', 'carl', 'dana', 'eve', 'fred', 'gina', 'host']) users[name] = { id: name, displayName: capitalized(name), isBot: false };
  users.robo = { id: 'robo', displayName: 'Robo', isBot: true };
  return new AwardShow({
    boards: [
      board('messages', [['alice', 50], ['bob', 30], ['robo', 10]]),
      board('weekend', [['bob', 7], ['carl', 7], ['alice', 2]]),
      board('averageLength', [['alice', 40], ['bob', 3], ['carl', 3], ['dana', 0]]),
      {
        id: 'duos', title: 'duos', blurb: '', category: 'Pairs', entries: [
          { id: 'alice+bob', label: 'Alice & Bob', value: 12, people: ['alice', 'bob'] },
          { id: 'carl+dana', label: 'Carl & Dana', value: 4, people: ['carl', 'dana'] },
        ],
      },
    ],
    afterHoursBoards: [], users, hidden: new Set(), hostID: 'host',
  });
}

function selectAndOpenVoting(s: ShowSession, awardID: string): boolean {
  if (!s.select(awardID)) return false;
  s.setGuessMode('winner');
  s.openVoting();
  return true;
}

const chat = (author: string, content: string, seconds: number): ChatMessage =>
  ({ id: String(Math.trunc(seconds)), authorID: author, authorName: capitalized(author), content, date: at(seconds) });

test('chatVotesCountOnlyForTheAwardTheyWereReadFor', () => {
  const session = new ShowSession(gameShow(), []);
  selectAndOpenVoting(session, 'yapper');

  const counted = session.receive([chat('bob', 'alice', 0), chat('carl', '<@!bob>', 1), chat('eve', 'lol', 2)], 'yapper');
  const stale = session.receive([chat('dana', 'alice', 3)], 'weekend');

  assert.equal(counted, 2);
  assert.equal(stale, 0);
  assert.deepEqual(Object.fromEntries(session.show.votes), { bob: 'alice', carl: 'bob' });
});

test('knowsWhichChangesRevealTheAwardTakingPredictions', () => {
  const session = new ShowSession(gameShow(), []);
  assert.equal(session.reveals((s) => s.advance()), false);
  selectAndOpenVoting(session, 'yapper');
  assert.ok(session.reveals((s) => s.advance()));
  assert.ok(session.reveals((s) => s.reveal()));
  assert.equal(session.reveals((s) => s.backToGrid()), false);
  assert.equal(session.reveals((s) => s.startFinale()), false);
  session.reveal();
  assert.equal(session.reveals((s) => s.advance()), false);
});
