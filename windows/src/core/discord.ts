// A small Discord REST client that waits out rate limits instead of failing. Ported from DiscordClient.swift.
import type { ArchivedMessage, ArchivedUser } from './types';

export const DISCORD_EPOCH = 1_420_070_400_000n;

export function snowflakeDate(id: string): number | null {
  if (!/^\d+$/.test(id)) return null;
  return Number((BigInt(id) >> 22n) + DISCORD_EPOCH);
}

/** The smallest snowflake that could have been created at `ms`. */
export function snowflakeFor(ms: number): string {
  const since = BigInt(Math.max(0, Math.round(ms))) - DISCORD_EPOCH;
  return String((since > 0n ? since : 0n) << 22n);
}

export const compareIDs = (a: string, b: string) => {
  const x = BigInt(a), y = BigInt(b);
  return x < y ? -1 : x > y ? 1 : 0;
};

export interface DiscordUser {
  id: string;
  username: string;
  global_name?: string | null;
  avatar?: string | null;
  bot?: boolean;
  avatar_decoration_data?: { asset: string } | null;
}

export interface DiscordGuild { id: string; name: string }

export interface DiscordMember {
  user: DiscordUser;
  nick?: string | null;
  avatar?: string | null;
  roles?: string[];
  banner?: string | null;
  avatar_decoration_data?: { asset: string } | null;
}

export interface DiscordRole { id: string; name: string; color: number; position: number; managed: boolean }

export interface DiscordChannel {
  id: string;
  name?: string;
  type: number;
  parent_id?: string | null;
  thread_metadata?: { archive_timestamp: string };
  nsfw?: boolean;
}

export const hasMessages = (c: DiscordChannel) => [0, 2, 5, 10, 11, 12, 13].includes(c.type);
export const hasThreads = (c: DiscordChannel) => [0, 5, 15, 16].includes(c.type);

export interface DiscordMessage {
  id: string;
  channel_id: string;
  author: DiscordUser;
  content: string;
  edited_timestamp?: string | null;
  pinned?: boolean;
  mentions?: DiscordUser[];
  attachments?: { filename?: string; content_type?: string }[];
  embeds?: { type?: string; url?: string }[];
  sticker_items?: unknown[];
  reactions?: { count: number; emoji: { id?: string | null; name?: string | null } }[];
  referenced_message?: { author: DiscordUser } | null;
  /** 0 for a plain message, 19 for a reply; other types are system messages. */
  type?: number;
  /** The author's server membership, sent with messages read in a server. */
  member?: { nick?: string | null } | null;
}

export class DiscordError extends Error {
  constructor(public status: number, message: string) {
    super(status === 401 ? 'Discord rejected the bot token. Double-check it and try again.' : `Discord returned ${status}: ${message}`);
  }
}

export class NetworkError extends Error {
  constructor() { super("Couldn't reach Discord. Check your internet connection and try again."); }
}

const REQUEST_TIMEOUT_MS = 60_000;
/** Tests can point the app at a stand-in Discord. */
const API_BASE = (typeof process !== 'undefined' && process.env.RECAP_DISCORD_API) || 'https://discord.com/api/v10';

export class CancelledError extends Error {
  constructor() { super('Cancelled'); }
}

const displayName = (u: DiscordUser) => u.global_name ?? u.username;

export function archivedUser(u: DiscordUser): ArchivedUser {
  return clean({
    id: u.id, displayName: displayName(u), isBot: u.bot ?? false, username: u.username,
    globalName: u.global_name ?? undefined, avatarHash: u.avatar ?? undefined,
    decorationAsset: u.avatar_decoration_data?.asset,
  });
}

export function archivedMember(m: DiscordMember): ArchivedUser {
  return clean({
    ...archivedUser(m.user),
    displayName: m.nick ?? displayName(m.user),
    nickname: m.nick ?? undefined,
    guildAvatarHash: m.avatar ?? undefined,
    guildBannerHash: m.banner ?? undefined,
    decorationAsset: m.avatar_decoration_data?.asset ?? m.user.avatar_decoration_data?.asset,
  });
}

export function archivedMessage(m: DiscordMessage): ArchivedMessage {
  const message: ArchivedMessage = {
    id: m.id,
    channelID: m.channel_id,
    authorID: m.author.id,
    timestamp: snowflakeDate(m.id) ?? 0,
    content: m.content ?? '',
    attachmentCount: m.attachments?.length ?? 0,
    stickerCount: m.sticker_items?.length ?? 0,
    mentionedUserIDs: (m.mentions ?? []).map((u) => u.id),
    replyToAuthorID: m.referenced_message?.author?.id,
    isEdited: m.edited_timestamp != null,
    isPinned: m.pinned ?? false,
    reactions: (m.reactions ?? []).map((r) => {
      const name = r.emoji.name ?? '?';
      return r.emoji.id
        ? { emoji: `:${name}:`, emojiKey: `${name}:${r.emoji.id}`, count: r.count }
        : { emoji: name, emojiKey: name, count: r.count };
    }),
    attachments: (m.attachments ?? []).map((a) => clean({ filename: a.filename ?? '', contentType: a.content_type })),
    embeds: (m.embeds ?? []).map((e) => clean({ type: e.type, url: e.url })),
  };
  return clean(message);
}

/** Drops undefined keys so JSON matches what the Mac app writes. */
function clean<T extends object>(value: T): T {
  for (const key of Object.keys(value) as (keyof T)[]) if (value[key] === undefined) delete value[key];
  return value;
}

type Sleep = (seconds: number, signal?: AbortSignal) => Promise<void>;

const defaultSleep: Sleep = (seconds, signal) => new Promise((resolve, reject) => {
  if (signal?.aborted) return reject(new CancelledError());
  const timer = setTimeout(() => { signal?.removeEventListener('abort', onAbort); resolve(); }, seconds * 1000);
  const onAbort = () => { clearTimeout(timer); reject(new CancelledError()); };
  signal?.addEventListener('abort', onAbort, { once: true });
});

export type Fetch = (url: string, init: RequestInit) => Promise<Response>;

export class DiscordClient {
  constructor(
    private token: string,
    private signal?: AbortSignal,
    private fetcher: Fetch = (url, init) => fetch(url, init),
    private sleep: Sleep = defaultSleep,
  ) {}

  guilds() { return this.get<DiscordGuild[]>('users/@me/guilds'); }
  channels(guildID: string) { return this.get<DiscordChannel[]>(`guilds/${guildID}/channels`); }
  roles(guildID: string) { return this.get<DiscordRole[]>(`guilds/${guildID}/roles`); }

  async activeThreads(guildID: string) {
    return (await this.get<{ threads: DiscordChannel[] }>(`guilds/${guildID}/threads/active`)).threads;
  }

  /** Public archived threads in a channel archived on or after `since`. */
  async archivedPublicThreads(channelID: string, since: number): Promise<DiscordChannel[]> {
    const threads: DiscordChannel[] = [];
    let before: string | undefined;
    for (;;) {
      const query: Record<string, string> = { limit: '100' };
      if (before) query.before = before;
      const list = await this.get<{ threads: DiscordChannel[]; has_more?: boolean }>(`channels/${channelID}/threads/archived/public`, query);
      for (const thread of list.threads) {
        const stamp = thread.thread_metadata?.archive_timestamp;
        const date = stamp ? Date.parse(stamp) : NaN;
        if (!Number.isNaN(date) && date < since) return threads;
        threads.push(thread);
      }
      const last = list.threads[list.threads.length - 1]?.thread_metadata?.archive_timestamp;
      if (!list.has_more || !last) return threads;
      before = last;
    }
  }

  async members(guildID: string): Promise<DiscordMember[]> {
    const members: DiscordMember[] = [];
    let after = '0';
    for (;;) {
      const page = await this.get<DiscordMember[]>(`guilds/${guildID}/members`, { limit: '1000', after });
      members.push(...page);
      if (page.length !== 1000) return members;
      after = page[page.length - 1].user.id;
    }
  }

  /** Messages from `start` up to (not including) `end`, oldest first, one page at a time. */
  async messages(channelID: string, resumeID: string | undefined, start: number, end: number,
    onPage: (page: DiscordMessage[]) => Promise<void>): Promise<void> {
    let after = resumeID ?? snowflakeFor(start);
    const endID = BigInt(snowflakeFor(end));
    for (;;) {
      const page = await this.get<DiscordMessage[]>(`channels/${channelID}/messages`, { after, limit: '100' });
      const ascending = [...page].sort((x, y) => compareIDs(x.id, y.id));
      const inRange = ascending.filter((m) => BigInt(m.id) < endID);
      if (inRange.length) await onPage(inRange);
      if (page.length !== 100 || inRange.length !== ascending.length) return;
      after = ascending[ascending.length - 1].id;
    }
  }

  /** Up to 100 messages newer than `afterID`, for reading votes from chat. Discord returns them newest first. */
  messagesAfter(channelID: string, afterID: string): Promise<DiscordMessage[]> {
    return this.get<DiscordMessage[]>(`channels/${channelID}/messages`, { after: afterID, limit: '100' });
  }

  async reactors(channelID: string, messageID: string, emojiKey: string): Promise<DiscordUser[]> {
    const encoded = encodeURIComponent(emojiKey).replace(/%3A/gi, ':');
    const users: DiscordUser[] = [];
    let after: string | undefined;
    for (;;) {
      const query: Record<string, string> = { limit: '100' };
      if (after) query.after = after;
      const page = await this.get<DiscordUser[]>(`channels/${channelID}/messages/${messageID}/reactions/${encoded}`, query);
      users.push(...page);
      if (page.length !== 100) return users;
      after = page[page.length - 1].id;
    }
  }

  private async get<T>(path: string, query: Record<string, string> = {}): Promise<T> {
    const qs = new URLSearchParams(query).toString();
    const url = `${API_BASE}/${path}${qs ? '?' + qs : ''}`;
    let failures = 0;
    for (;;) {
      if (this.signal?.aborted) throw new CancelledError();
      let response: Response;
      let text: string;
      try {
        // A request that hangs for a minute counts as a dropped connection and is retried.
        const timeout = AbortSignal.timeout(REQUEST_TIMEOUT_MS);
        response = await this.fetcher(url, {
          headers: { Authorization: `Bot ${this.token}`, 'User-Agent': 'DiscordBot (https://github.com, 1.0) DiscordRecapBot' },
          signal: this.signal ? AbortSignal.any([this.signal, timeout]) : timeout,
        });
        text = await response.text();
      } catch (error) {
        if (this.signal?.aborted) throw new CancelledError();
        if (failures < 3) { failures++; await this.sleep(2, this.signal); continue; }
        throw new NetworkError();
      }
      let body: any = undefined;
      try { body = text ? JSON.parse(text) : undefined; } catch { /* not JSON */ }
      const status = response.status;
      if (status >= 200 && status < 300) {
        const remaining = response.headers.get('X-RateLimit-Remaining');
        const resetAfter = Number(response.headers.get('X-RateLimit-Reset-After'));
        if (remaining === '0' && Number.isFinite(resetAfter)) await this.sleep(resetAfter, this.signal);
        return body as T;
      }
      if (status === 429) {
        const wait = Number(body?.retry_after ?? response.headers.get('Retry-After') ?? 1);
        await this.sleep(Number.isFinite(wait) ? wait : 1, this.signal);
        continue;
      }
      if (status >= 500 && failures < 3) { failures++; await this.sleep(2, this.signal); continue; }
      throw new DiscordError(status, body?.message ?? response.statusText);
    }
  }
}
