// Walks every readable channel and thread in a server and fills in a ServerArchive. Ported from ServerScanner.swift.
// Channels already complete are skipped, and a pending channel picks up after its newest saved message.
import type { ArchivedChannel, ArchivedMessage, ServerArchive } from './types';
import {
  CancelledError, DiscordClient, type DiscordChannel, type DiscordMember, type DiscordRole, type DiscordUser, DiscordError,
  archivedMember, archivedMessage, archivedUser, compareIDs, hasMessages, hasThreads, snowflakeDate,
} from './discord';

export interface ScanProgress {
  channelNames: string[];
  channelsDone: number;
  channelsTotal: number;
  messagesCollected: number;
}

export const MAX_CONCURRENT_CHANNELS = 4;

export function newArchive(guildID: string, guildName: string, rangeStart: number, rangeEnd: number): ServerArchive {
  return {
    guildID, guildName, rangeStart, rangeEnd, users: {}, channels: [], messages: [],
    includesReactors: true, lastUpdated: Date.now(),
  };
}

function recordMembers(members: DiscordMember[], archive: ServerArchive) {
  for (const m of members) archive.users[m.user.id] = archivedMember(m);
  archive.memberIDs = members.map((m) => m.user.id);
  archive.memberRoleIDs = {};
  for (const m of members) archive.memberRoleIDs[m.user.id] ??= m.roles ?? [];
}

function recordRoles(roles: DiscordRole[], archive: ServerArchive) {
  archive.roles = roles
    .filter((r) => r.id !== archive.guildID && !r.managed)
    .sort((x, y) => (x.position !== y.position ? y.position - x.position : compareIDs(x.id, y.id)))
    .map((r) => ({ id: r.id, name: r.name, color: r.color, position: r.position }));
}

function remember(user: DiscordUser, archive: ServerArchive) {
  if (archive.users[user.id]?.username == null) archive.users[user.id] = archivedUser(user);
}

async function allReadableChannels(client: DiscordClient, archive: ServerArchive): Promise<DiscordChannel[]> {
  const topLevel = await client.channels(archive.guildID);
  const result = topLevel.filter(hasMessages);
  try { result.push(...await client.activeThreads(archive.guildID)); } catch (e) { if (e instanceof CancelledError) throw e; }
  for (const parent of topLevel.filter(hasThreads)) {
    try {
      result.push(...await client.archivedPublicThreads(parent.id, archive.rangeStart));
    } catch (e) {
      if (e instanceof CancelledError) throw e;
    }
  }
  const nsfwParents = new Set(topLevel.filter((c) => c.nsfw === true).map((c) => c.id));
  for (const c of result) if (c.nsfw == null) c.nsfw = c.parent_id ? nsfwParents.has(c.parent_id) : false;
  const seen = new Set<string>();
  return result.filter((c) => {
    if (seen.has(c.id)) return false;
    seen.add(c.id);
    const created = snowflakeDate(c.id);
    return created === null || created < archive.rangeEnd;
  });
}

/** Fetches one channel's messages (and reactors) after `resumeID`, handing each page to `onPage`. */
async function scanChannel(client: DiscordClient, channelID: string, resumeID: string | undefined, archive: ServerArchive,
  includeReactors: boolean, onPage: (messages: ArchivedMessage[], users: DiscordUser[]) => void): Promise<ArchivedChannel['status']> {
  const seen = new Set<string>();
  try {
    await client.messages(channelID, resumeID, archive.rangeStart, archive.rangeEnd, async (page) => {
      const collected: ArchivedMessage[] = [];
      const users: DiscordUser[] = [];
      const see = (u: DiscordUser) => { if (!seen.has(u.id)) { seen.add(u.id); users.push(u); } };
      for (const message of page) {
        const archived = archivedMessage(message);
        see(message.author);
        if (includeReactors) {
          for (const reaction of archived.reactions) {
            const reactors = await client.reactors(archived.channelID, archived.id, reaction.emojiKey);
            reaction.userIDs = reactors.map((u) => u.id);
            reactors.forEach(see);
          }
        }
        collected.push(archived);
      }
      onPage(collected, users);
    });
    return 'complete';
  } catch (error) {
    if (error instanceof DiscordError && (error.status === 403 || error.status === 404)) return 'noAccess';
    throw error;
  }
}

/** Fills `archive` in place. `onCheckpoint` runs after every page and finished channel; any of them can be saved and resumed. */
export async function scan(client: DiscordClient, archive: ServerArchive, options: {
  includeReactors: boolean;
  signal?: AbortSignal;
  onProgress: (p: ScanProgress) => void;
  onCheckpoint: (archive: ServerArchive) => void;
}): Promise<void> {
  const { includeReactors, signal } = options;
  archive.includesReactors = includeReactors;

  // Members need the Server Members intent; without it we fall back to message authors.
  try { recordMembers(await client.members(archive.guildID), archive); } catch (e) { if (e instanceof CancelledError) throw e; }
  try { recordRoles(await client.roles(archive.guildID), archive); } catch (e) { if (e instanceof CancelledError) throw e; }

  for (const channel of await allReadableChannels(client, archive)) {
    const isNSFW = channel.nsfw ?? false;
    const existing = archive.channels.find((c) => c.id === channel.id);
    if (existing) {
      existing.isNSFW = isNSFW;
      if (existing.status === 'noAccess') existing.status = 'pending';
    } else {
      archive.channels.push({ id: channel.id, name: channel.name ?? channel.id, status: 'pending', messageCount: 0, isNSFW });
    }
  }

  const total = archive.channels.length;
  const queue = archive.channels.filter((c) => c.status === 'pending');
  const running = new Set<ArchivedChannel>();
  const report = () => options.onProgress({
    channelNames: Array.from(running, (c) => c.name),
    channelsDone: archive.channels.filter((c) => c.status !== 'pending').length,
    channelsTotal: total,
    messagesCollected: archive.messages.length,
  });

  // Newest saved message per channel, so an interrupted channel picks up where it stopped.
  const saved = new Map<string, { count: number; newest?: string }>();
  for (const m of archive.messages) {
    const s = saved.get(m.channelID) ?? { count: 0 };
    s.count++;
    if (!s.newest || compareIDs(m.id, s.newest) > 0) s.newest = m.id;
    saved.set(m.channelID, s);
  }

  let failure: unknown = null;
  const worker = async () => {
    while (queue.length && failure === null) {
      if (signal?.aborted) throw new CancelledError();
      const channel = queue.shift()!;
      const resume = saved.get(channel.id);
      channel.messageCount = resume?.count ?? 0;
      running.add(channel);
      report();
      const status = await scanChannel(client, channel.id, resume?.newest, archive, includeReactors, (messages, users) => {
        channel.messageCount += messages.length;
        archive.messages.push(...messages);
        users.forEach((u) => remember(u, archive));
        archive.lastUpdated = Date.now();
        options.onCheckpoint(archive);
        report();
      });
      channel.status = status;
      running.delete(channel);
      archive.lastUpdated = Date.now();
      options.onCheckpoint(archive);
      report();
    }
  };
  const workers = Array.from({ length: MAX_CONCURRENT_CHANNELS }, () => worker().catch((e) => { failure ??= e; }));
  await Promise.all(workers);
  if (failure !== null) throw failure;
  if (signal?.aborted) throw new CancelledError();
}
