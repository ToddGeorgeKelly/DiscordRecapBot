// Reads the vote channel every couple of seconds while one award takes predictions, handing new messages to the show
// oldest first. Starts from the moment the tile opened, then from the newest message seen. Errors back off and retry.
// Ported from VotePoller.swift. Swift's task cancellation becomes an AbortSignal handed to `sleep`, and the
// generation counter throws away a read that was still in flight when the poller stopped, as there.
import { type DiscordMessage, DiscordError, NetworkError, compareIDs, snowflakeDate, snowflakeFor } from './discord';
import type { ChatMessage } from './showSession';

export type VoteFetch = (channelID: string, afterID: string) => Promise<DiscordMessage[]>;
/** Waits `ms`, rejecting if `signal` aborts first. */
export type VoteSleep = (ms: number, signal?: AbortSignal) => Promise<void>;

export type PollerState = 'listening' | 'finishing' | 'stopped';

/** The host page's line about the channel, plus a note when messages arrive without text. */
export interface PollerStatus {
  text: string;
  isProblem: boolean;
  note?: string;
}

/** The wait between reads when all is well. */
export const POLL_INTERVAL_MS = 2_000;
/** The longest wait after repeated errors. */
export const MAX_BACKOFF_MS = 30_000;

export const sleep: VoteSleep = (ms, signal) => new Promise((resolve, reject) => {
  if (signal?.aborted) { reject(new Error('Cancelled')); return; }
  const timer = setTimeout(resolve, ms);
  signal?.addEventListener('abort', () => { clearTimeout(timer); reject(new Error('Cancelled')); }, { once: true });
});

export class VotePoller {
  private _state: PollerState = 'listening';
  private _messagesRead = 0;
  private _emptyMessages = 0;
  private _error: Error | null = null;
  /** Reads after this message ID. */
  private cursor: string;
  private failures = 0;
  /** Bumped on stop and finish, so a read still in flight from before is thrown away. */
  private generation = 0;
  private abort: AbortController | null = null;

  constructor(readonly channelID: string, readonly channelName: string, readonly awardID: string, since: number,
    private readonly fetch: VoteFetch, private readonly deliver: (messages: ChatMessage[]) => void,
    private readonly sleepFor: VoteSleep = sleep) {
    this.cursor = snowflakeFor(since);
  }

  get state() { return this._state; }
  /** Messages from people (not bots) read so far. */
  get messagesRead() { return this._messagesRead; }
  /** Messages from people that came through with no text: the bot's Message Content intent is off. */
  get emptyMessages() { return this._emptyMessages; }
  /** Why the last read failed. Null once a read succeeds. */
  get error() { return this._error; }

  // MARK: Running

  /** Starts reading in the background until stopped or finished. */
  start() {
    void this.run();
  }

  /** Reads, waits, and reads again until stopped or cancelled. */
  async run() {
    const abort = new AbortController();
    this.abort = abort;
    while (this._state === 'listening' && !abort.signal.aborted) {
      const wait = await this.poll();
      if (this._state !== 'listening') return;
      try { await this.sleepFor(wait, abort.signal); } catch { return; }
    }
  }

  /** Stops reading. A read in flight is thrown away. */
  stop() {
    this._state = 'stopped';
    this.generation += 1;
    this.abort?.abort();
    this.abort = null;
  }

  /** Stops the loop and reads one last time so votes from the final seconds count. Gives up after `timeoutMs`
   *  so a slow Discord never holds up the reveal for long. */
  async finish(timeoutMs = 1_000) {
    if (this._state !== 'listening') return;
    this._state = 'finishing';
    this.generation += 1;
    this.abort?.abort();
    this.abort = null;
    const current = this.generation;
    const timeout = new AbortController();
    const messages = await Promise.race([
      this.fetch(this.channelID, this.cursor).catch(() => null),
      this.sleepFor(timeoutMs, timeout.signal).then(() => null, () => null),
    ]);
    timeout.abort();
    if (messages && current === this.generation) this.take(messages);
    if (current === this.generation) this._state = 'stopped';
  }

  /** One read. Returns how long to wait before the next: the usual interval, or longer after errors. */
  async poll(): Promise<number> {
    const current = this.generation;
    try {
      const messages = await this.fetch(this.channelID, this.cursor);
      if (current !== this.generation) return POLL_INTERVAL_MS;
      this._error = null;
      this.failures = 0;
      this.take(messages);
      return POLL_INTERVAL_MS;
    } catch (error) {
      if (current !== this.generation) return POLL_INTERVAL_MS;
      this._error = error instanceof Error ? error : new Error(String(error));
      this.failures += 1;
      return Math.min(POLL_INTERVAL_MS * (1 << Math.min(this.failures, 5)), MAX_BACKOFF_MS);
    }
  }

  /** Advances the cursor past `messages` and delivers the ones people wrote, oldest first. */
  private take(messages: DiscordMessage[]) {
    const ascending = [...messages].sort((a, b) => compareIDs(numericID(a.id), numericID(b.id)));
    const last = ascending[ascending.length - 1];
    if (last && compareIDs(numericID(last.id), numericID(this.cursor)) > 0) this.cursor = last.id;
    const chat = ascending.filter((m) => m.author.bot !== true && [0, 19].includes(m.type ?? 0));
    this._messagesRead += chat.length;
    this._emptyMessages += chat.filter((m) => m.content === '' && (m.sticker_items ?? []).length === 0).length;
    const votes: ChatMessage[] = chat.map((m) => ({
      id: m.id, authorID: m.author.id, authorName: m.member?.nick ?? m.author.global_name ?? m.author.username,
      content: m.content, date: snowflakeDate(m.id) ?? Date.now(),
    }));
    if (votes.length > 0) this.deliver(votes);
  }

  // MARK: Status

  get status(): PollerStatus {
    const channel = `#${this.channelName}`;
    const note = messageContentNote(this._emptyMessages);
    const error = this._error;
    if (!error) {
      return { text: `Listening in ${channel} · ${this._messagesRead} ${this._messagesRead === 1 ? 'message' : 'messages'} read`, isProblem: false, note };
    }
    let text: string;
    if (error instanceof DiscordError && error.status === 403) text = `Can't read ${channel} — the bot needs View Channel + Read Message History there`;
    else if (error instanceof DiscordError && error.status === 404) text = `Can't find ${channel} — pick the vote channel again`;
    else if (error instanceof DiscordError && error.status === 401) text = "Discord rejected the bot token — check it on the scan page";
    else if (error instanceof NetworkError) text = "Can't reach Discord — trying again";
    else text = `${error.message} — trying again`;
    return { text, isProblem: true, note };
  }
}

/** Swift's `UInt64(id) ?? 0`: an ID that isn't a number sorts first. */
const numericID = (id: string) => (/^\d+$/.test(id) ? id : '0');

/** What to do when messages arrive without text. Undefined when none have. */
export function messageContentNote(emptyMessages: number): string | undefined {
  return emptyMessages === 0 ? undefined
    : `${emptyMessages} ${emptyMessages === 1 ? 'message' : 'messages'} came through with no text. Turn on Message Content Intent for the bot in the Discord Developer Portal (Bot → Privileged Gateway Intents).`;
}
