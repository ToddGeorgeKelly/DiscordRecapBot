// Ported checks from the Mac app's test suite, plus end-to-end checks of the stats and archive format.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { haikuLines, isKeyboardSmash, isNice, isPalindrome, isPangram, jinxText } from '../src/core/wordplay';
import { snowflakeDate, snowflakeFor } from '../src/core/discord';
import { emojiCount, leaderboards } from '../src/core/recapStats';
import { ALL_AWARDS, csv, rateBoard, visibility, winner } from '../src/core/awards';
import { ArchiveStore } from '../src/core/store';
import { ServerResults } from '../src/core/results';
import type { ArchivedMessage, ServerArchive } from '../src/core/types';
import { phrases } from '../src/core/trendsetter';

test('haikus', () => {
  assert.deepEqual(haikuLines('An old silent pond, a frog jumps into the pond. Splash! Silence again'),
    ['An old silent pond,', 'a frog jumps into the pond.', 'Splash! Silence again']);
  assert.deepEqual(haikuLines('I am first with five then seven in the middle five again to end'),
    ['I am first with five', 'then seven in the middle', 'five again to end']);
  assert.deepEqual(haikuLines("Haikus are easy. But often they don't make sense. Refrigerator."),
    ['Haikus are easy.', "But often they don't make sense.", 'Refrigerator.']);
  assert.equal(haikuLines('hello there'), null);
  assert.equal(haikuLines(''), null);
  assert.equal(haikuLines('I am so beautiful today and I went to the store and ate food'), null);
  assert.equal(haikuLines('An old silent pond, a frog jumps into the pond. https://x.co again'), null);
  assert.equal(haikuLines('<@123> old silent pond, a frog jumps into the pond. Splash! Silence again'), null);
  assert.equal(haikuLines('An old silent pond, a frog jumps into the pond. Splash! 2 again'), null);
});

test('wordplay', () => {
  assert.ok(isPangram('The quick brown fox jumps over the lazy dog'));
  assert.ok(isPangram('SPHINX OF BLACK QUARTZ, JUDGE MY VOW!'));
  assert.ok(!isPangram('The quick brown fox jumps over the lazy cat'));
  assert.ok(!isPangram(''));
  assert.ok(isPalindrome('A man, a plan, a canal: Panama!'));
  assert.ok(isPalindrome('Was it a car or a cat I saw?'));
  assert.ok(isPalindrome('never odd or even'));
  for (const no of ['racecar', 'step on no', 'wow wow wow', '123 456 321']) assert.ok(!isPalindrome(no), no);
  for (const s of ['asdfjkl', 'jfkdlsjf', 'ajdhskfjg', 'ASDFGHJKL', '  sdkfjhsdkf  ', 'fjdks;']) assert.ok(isKeyboardSmash(s), s);
  for (const w of ['salad', 'flask', 'flasks', 'salads', 'alaska', 'dashboard', 'hahaha', 'lol', 'asdf', 'asdfjkl please', 'qwerty', 'haggadah', '']) {
    assert.ok(!isKeyboardSmash(w), w);
  }
  for (const y of ['69', 'it costs $420.', 'room 69, nice', '<@123> 420']) assert.ok(isNice(y), y);
  for (const n of ['6969', '1420', '4200 and 1690', '0.69 or 69.5', 'hello there', 'https://example.com/69/420', 'hey <@420> look', '<:pog:420> <a:dance:69>']) {
    assert.ok(!isNice(n), n);
  }
  assert.equal(jinxText('  Good   MORNING!!! '), 'good morning');
  assert.equal(jinxText('lol?'), 'lol');
  assert.equal(jinxText('wait... what'), 'wait... what');
  assert.equal(jinxText('   '), null);
  assert.equal(jinxText('?!'), null);
});

test('snowflakes', () => {
  assert.equal(snowflakeDate('175928847299117063'), 1_462_015_105_796);
  assert.ok(BigInt(snowflakeFor(1_462_015_105_796)) <= 175928847299117063n);
  assert.equal(snowflakeDate('not-a-number'), null);
});

test('emoji and phrases', () => {
  assert.equal(emojiCount('hi 😂😂 <:pog:123> 👍🏽 ❤️ 1 # 👨‍👩‍👧'), 6);
  assert.ok(phrases("Hard pass, chief! I don't think so").has('hard pass chief'));
  assert.ok(!phrases('i think so').has('i think so'));
});

// MARK: A small server

const base = Date.UTC(2026, 2, 2, 15, 0, 0); // a Monday afternoon
let nextID = 1n;
function message(author: string, content: string, minutes: number, extra: Partial<ArchivedMessage> = {}): ArchivedMessage {
  const ts = base + minutes * 60_000;
  const id = String(((BigInt(ts) - 1_420_070_400_000n) << 22n) + nextID++);
  return {
    id, channelID: 'c1', authorID: author, timestamp: ts, content, attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [],
    isEdited: false, isPinned: false, reactions: [], attachments: [], embeds: [], ...extra,
  };
}

function server(): ServerArchive {
  return {
    guildID: '42', guildName: 'Test Server', rangeStart: Date.UTC(2026, 0, 1), rangeEnd: Date.UTC(2027, 0, 1),
    users: {
      alice: { id: 'alice', displayName: 'Alice', isBot: false, username: 'alice' },
      bob: { id: 'bob', displayName: 'Bob', isBot: false, username: 'bob' },
      carl: { id: 'carl', displayName: 'Carl', isBot: false },
      bot: { id: 'bot', displayName: 'Robo', isBot: true },
    },
    channels: [{ id: 'c1', name: 'general', status: 'complete', messageCount: 0, isNSFW: false },
      { id: 'c2', name: 'spicy', status: 'complete', messageCount: 0, isNSFW: true }],
    messages: [
      message('alice', 'The quick brown fox jumps over the lazy dog', 0, { reactions: [{ emoji: '😂', emojiKey: '😂', count: 3, userIDs: ['bob', 'carl', 'alice'] }] }),
      message('bob', 'good morning!', 1),
      message('alice', 'Good morning', 1.1),
      message('bob', 'never odd or even', 2, { mentionedUserIDs: ['alice'] }),
      message('carl', 'asdfjkl', 3, { replyToAuthorID: 'carl' }),
      message('alice', 'LOOK AT THIS', 400),
      message('bot', 'beep', 401, { mentionedUserIDs: ['alice'] }),
      message('bob', '🍆🍆', 402, { channelID: 'c2' }),
    ],
    includesReactors: true, lastUpdated: base,
    memberIDs: ['alice', 'bob', 'bot'],
  };
}

test('leaderboards', () => {
  const boards = leaderboards(server());
  const values = (id: string) => Object.fromEntries(boards.find((b) => b.id === id)!.entries.map((e) => [e.label, e.value]));
  assert.deepEqual(values('messages'), { Alice: 3, Bob: 3, Carl: 1 });
  assert.equal(values('pangrams').Alice, 1);
  assert.equal(values('palindromes').Bob, 1);
  assert.equal(values('keyboardSmashes').Carl, 1);
  assert.equal(values('selfReplies').Carl, 1);
  assert.equal(values('allCaps').Alice, 1);
  assert.equal(values('mentionsReceived').Alice, 2, 'pings from bots count, as on the Mac');
  assert.equal(values('reactionsGiven').Bob, 1);
  assert.equal(values('selfReacts').Alice, 1);
  assert.equal(values('chatKills').Carl, 1);
  assert.equal(values('chatRevivals').Alice, 1);
  const jinx = boards.find((b) => b.id === 'jinxes')!;
  assert.deepEqual(jinx.entries.map((e) => [e.label, e.value]), [['Alice & Bob', 1]]);
  const yapper = ALL_AWARDS.find((a) => a.id === 'yapper')!;
  assert.equal(winner(yapper, boards)?.label, 'Alice', 'ties go alphabetically');
  assert.deepEqual(visibility(yapper, boards, { minimumPeople: 5, overrides: {} }), { kind: 'cutTooFewPeople', count: 3 });
  const rates = rateBoard('laughs', boards, 1)!;
  assert.equal(rates.entries[0].label, 'Alice');
  assert.ok(csv(boards, ALL_AWARDS, 1).startsWith('Leaderboard,Rank,Name,Value,Detail\n'));
});

test('results: omitting, former members, after hours, likes', () => {
  const results = new ServerResults(server());
  const snap = results.snapshot();
  assert.equal(snap.formerMemberCount, 1);
  const eggplant = snap.afterHoursBoards.find((b) => b.id === 'nsfwEggplant')!;
  assert.equal(eggplant.entries[0].label, 'Bob');
  assert.equal(eggplant.entries[0].value, 2);
  assert.equal(snap.boards.find((b) => b.id === 'mostLikedMessages')!.entries[0].label, 'Alice');
  results.setOmitted(new Set(['alice']));
  assert.ok(!results.boards.find((b) => b.id === 'messages')!.entries.some((e) => e.label === 'Alice'));
  results.setOmitsFormerMembers(true);
  assert.ok(!results.boards.find((b) => b.id === 'messages')!.entries.some((e) => e.label === 'Carl'));
  results.setLikeRule({ mode: 'uniquePeople', emoji: [] });
  results.setOmitted(new Set());
  results.setOmitsFormerMembers(false);
  assert.equal(results.boards.find((b) => b.id === 'mostLikedMessages')!.entries[0].value, 2, 'the author and bots do not count');
  const details = results.details('pangram');
  assert.equal(details.matches[0].matches.length, 1);
});

test('archive files round-trip in the Mac format', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'recap-'));
  const store = new ArchiveStore(dir);
  const archive = server();
  store.save(archive);
  const text = fs.readFileSync(store.archivePath('42'), 'utf8');
  assert.match(text, /"rangeStart":"2026-01-01T00:00:00Z"/);
  assert.doesNotMatch(text, /\.\d{3}Z/);
  const loaded = store.load('42')!;
  assert.equal(loaded.messages.length, archive.messages.length);
  assert.equal(loaded.messages[0].timestamp, Math.floor(archive.messages[0].timestamp / 1000) * 1000);
  assert.deepEqual(store.savedServers(), [{ guildID: '42', guildName: 'Test Server' }]);
  store.saveOmitted('42', ['b', 'a']);
  assert.deepEqual(Array.from(store.omitted('42')), ['a', 'b']);
  store.saveAwardSettings('42', { minimumPeople: 3, overrides: { night_owl: 'hide' } });
  assert.equal(fs.readFileSync(path.join(dir, '42-awards.json'), 'utf8'), '{"minimumPeople":3,"overrides":{"night_owl":"hide"}}');
});
