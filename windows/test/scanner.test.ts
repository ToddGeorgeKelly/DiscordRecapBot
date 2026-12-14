// Scans a fake Discord: paging, rate limits, unreadable channels, reactors, threads, and resuming.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DiscordClient, snowflakeFor } from '../src/core/discord';
import { newArchive, scan } from '../src/core/scanner';

const start = Date.UTC(2026, 0, 1), end = Date.UTC(2027, 0, 1);
const idAt = (ms: number, n: number) => String(BigInt(snowflakeFor(ms)) + BigInt(n));
const user = (id: string, name: string, bot = false) => ({ id, username: name, global_name: name.toUpperCase(), avatar: null, bot });

function fakeDiscord() {
  const general = Array.from({ length: 250 }, (_, i) => ({
    id: idAt(start + i * 60_000, i + 1), channel_id: 'c1', author: user(i % 2 ? 'u1' : 'u2', i % 2 ? 'ann' : 'ben'),
    content: `message ${i}`, edited_timestamp: null, pinned: false, mentions: [], attachments: [], embeds: [],
    reactions: i === 3 ? [{ count: 2, emoji: { id: null, name: '😂' } }, { count: 1, emoji: { id: '77', name: 'pog' } }] : [],
  }));
  const old = { ...general[0], id: idAt(start - 86_400_000, 1), content: 'last year' };
  const late = { ...general[0], id: idAt(end + 1000, 1), content: 'next year' };
  const thread = [{ ...general[1], id: idAt(start + 5_000_000, 9), channel_id: 't1', content: 'in a thread' }];
  let rateLimited = false;
  const calls: string[] = [];
  const reply = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
    new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
  const fetcher = async (url: string) => {
    const u = new URL(url);
    const path = u.pathname.replace('/api/v10/', '');
    calls.push(path + u.search);
    if (path === 'guilds/g/members') return reply([{ user: user('u1', 'ann'), nick: 'Annie', roles: ['r1'] }, { user: user('u2', 'ben') }]);
    if (path === 'guilds/g/roles') return reply([{ id: 'g', name: '@everyone', color: 0, position: 0, managed: false },
      { id: 'r1', name: 'Gamers', color: 5, position: 2, managed: false }, { id: 'r2', name: 'Bot', color: 0, position: 3, managed: true }]);
    if (path === 'guilds/g/channels') return reply([{ id: 'c1', name: 'general', type: 0, nsfw: false },
      { id: 'c2', name: 'secret', type: 0, nsfw: true }, { id: 'v1', name: 'Voice', type: 2 }, { id: 'cat', name: 'Category', type: 4 }]);
    if (path === 'guilds/g/threads/active') return reply({ threads: [{ id: 't1', name: 'thread', type: 11, parent_id: 'c2' }] });
    if (path.endsWith('/threads/archived/public')) return reply({ threads: [], has_more: false });
    if (path === 'channels/c2/messages') return reply({ message: 'Missing Access' }, 403);
    if (path === 'channels/v1/messages') return reply([]);
    if (path === 'channels/t1/messages') return reply(thread);
    if (path === 'channels/c1/messages') {
      if (!rateLimited) { rateLimited = true; return reply({ message: 'slow down', retry_after: 0.01 }, 429); }
      const after = BigInt(u.searchParams.get('after')!);
      const page = [old, ...general, late].filter((m) => BigInt(m.id) > after).sort((a, b) => (BigInt(a.id) < BigInt(b.id) ? -1 : 1)).slice(0, 100);
      return reply(page.reverse(), 200, { 'X-RateLimit-Remaining': '0', 'X-RateLimit-Reset-After': '0.001' });
    }
    if (path.includes('/reactions/')) {
      if (path.endsWith('pog:77')) return reply([user('u2', 'ben')]);
      return reply([user('u1', 'ann'), user('b1', 'botty', true)]);
    }
    return reply({ message: `unexpected ${path}` }, 500);
  };
  return { fetcher, calls };
}

test('a scan collects the year, skips unreadable channels, and records reactors', async () => {
  const { fetcher, calls } = fakeDiscord();
  const sleeps: number[] = [];
  const client = new DiscordClient('token', undefined, fetcher, async (s) => { sleeps.push(s); });
  const archive = newArchive('g', 'Guild', start, end);
  const progress: number[] = [];
  await scan(client, archive, { includeReactors: true, onProgress: (p) => progress.push(p.channelsDone), onCheckpoint: () => {} });
  assert.equal(archive.messages.filter((m) => m.channelID === 'c1').length, 250);
  assert.ok(!archive.messages.some((m) => m.content === 'last year' || m.content === 'next year'));
  assert.equal(archive.messages.filter((m) => m.channelID === 't1').length, 1);
  const status = Object.fromEntries(archive.channels.map((c) => [c.id, c.status]));
  assert.deepEqual(status, { c1: 'complete', c2: 'noAccess', v1: 'complete', t1: 'complete' });
  assert.equal(archive.channels.find((c) => c.id === 't1')!.isNSFW, true, 'threads take their parent’s age restriction');
  assert.equal(archive.users.u1.displayName, 'Annie');
  assert.deepEqual(archive.memberRoleIDs?.u1, ['r1']);
  assert.deepEqual(archive.roles?.map((r) => r.name), ['Gamers']);
  const reacted = archive.messages.find((m) => m.content === 'message 3')!;
  assert.deepEqual(reacted.reactions, [
    { emoji: '😂', emojiKey: '😂', count: 2, userIDs: ['u1', 'b1'] },
    { emoji: ':pog:', emojiKey: 'pog:77', count: 1, userIDs: ['u2'] },
  ]);
  assert.equal(archive.users.b1.isBot, true, 'people who only react still get a name');
  assert.ok(sleeps.includes(0.01), 'waits out a 429');
  assert.ok(calls.some((c) => c.includes('reactions/%F0%9F%98%82')));
  assert.equal(progress[progress.length - 1], 4);

  // Resuming picks up after the newest saved message and skips finished channels.
  archive.channels.find((c) => c.id === 'c1')!.status = 'pending';
  archive.messages = archive.messages.filter((m) => !(m.channelID === 'c1' && Number(m.content.split(' ')[1]) >= 200));
  calls.length = 0;
  await scan(client, archive, { includeReactors: false, onProgress: () => {}, onCheckpoint: () => {} });
  assert.equal(archive.messages.filter((m) => m.channelID === 'c1').length, 250);
  assert.ok(!calls.some((c) => c.startsWith('channels/t1/messages')), 'finished channels are skipped');
  assert.equal(archive.channels.find((c) => c.id === 'c1')!.messageCount, 250);
});
