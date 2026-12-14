// What counts as a like, the most-liked messages, who pinged whom, and the messages behind the message awards.
// Ported from MostLiked.swift, Mentioners.swift, and AwardExamples.swift.
import type { ArchivedMessage, ArchivedReaction, Entry, Leaderboard, ServerArchive } from './types';
import { compareTuples, local, standardCompare, unknownName, words } from './text';
import { MOST_LIKED_BOARD_ID } from './awards';
import { haikuLines, isKeyboardSmash, isNice, isPalindrome, isPangram } from './wordplay';
import { jinxes } from './recapStats';

export type LikeMode = 'allReactions' | 'uniquePeople' | 'chosenEmoji';

export const LIKE_MODE_TITLES: Record<LikeMode, string> = {
  allReactions: 'All reactions',
  uniquePeople: 'People who reacted',
  chosenEmoji: 'Like emoji',
};

export const DEFAULT_LIKE_EMOJI = ['❤️', '👍', '🔥', '😂', '💯'];

export interface LikeRule {
  mode: LikeMode;
  emoji: string[];
}

export const defaultLikeRule = (): LikeRule => ({ mode: 'allReactions', emoji: [...DEFAULT_LIKE_EMOJI] });

const normalized = (emoji: string) => emoji.replace(/️/g, '');

export function canCountPeople(archive: ServerArchive): boolean {
  return archive.includesReactors && archive.messages.some((m) => m.reactions.some((r) => r.userIDs !== undefined));
}

export function effectiveRule(rule: LikeRule, archive: ServerArchive): LikeRule {
  if (rule.mode !== 'uniquePeople' || canCountPeople(archive)) return rule;
  return { ...rule, mode: 'allReactions' };
}

function countedReactions(rule: LikeRule, m: ArchivedMessage): ArchivedReaction[] {
  if (rule.mode !== 'chosenEmoji') return m.reactions;
  const chosen = new Set(rule.emoji.map(normalized));
  return m.reactions.filter((r) => chosen.has(normalized(r.emojiKey)) || chosen.has(normalized(r.emoji)));
}

function likes(rule: LikeRule, m: ArchivedMessage, isBot: (id: string) => boolean): number {
  if (rule.mode === 'uniquePeople') {
    const people = new Set(m.reactions.flatMap((r) => r.userIDs ?? []));
    let n = 0;
    for (const p of people) if (p !== m.authorID && !isBot(p)) n++;
    return n;
  }
  return countedReactions(rule, m).reduce((s, r) => s + r.count, 0);
}

export function countLabel(rule: LikeRule, count: number): string {
  const [one, many] = rule.mode === 'allReactions' ? ['reaction', 'reactions']
    : rule.mode === 'uniquePeople' ? ['person', 'people'] : ['like', 'likes'];
  return `${count.toLocaleString('en-US')} ${count === 1 ? one : many}`;
}

export interface ReactionOption {
  key: string;
  emoji: string;
  count: number;
}

export function reactionOptions(archive: ServerArchive): ReactionOption[] {
  const options = new Map<string, ReactionOption>();
  for (const m of archive.messages) {
    for (const r of m.reactions) {
      const o = options.get(r.emojiKey) ?? { key: r.emojiKey, emoji: r.emoji, count: 0 };
      o.count += r.count;
      options.set(r.emojiKey, o);
    }
  }
  return Array.from(options.values()).sort((x, y) => (x.count !== y.count ? y.count - x.count : x.key < y.key ? -1 : 1));
}

export interface LikedMessage {
  id: string;
  channelID: string;
  authorID: string;
  authorName: string;
  timestamp: number;
  quote: string;
  likes: number;
  topReaction?: string;
  /** The message has an image file or an image/GIF link preview (or a file an older archive didn't describe), so a
   *  fresh copy of it may have a picture to show. */
  mayHaveImage: boolean;
}

/** File extensions drawn as pictures. */
const IMAGE_EXTENSIONS = new Set(['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'avif']);
/** Embed types that carry a picture: an image link, or a GIF (Tenor, Giphy) whose preview is a still. */
const IMAGE_EMBED_TYPES = new Set(['image', 'gifv']);
/** Link preview types (a YouTube video, a website's card) whose thumbnail shows for a message that's only a link. */
const LINK_EMBED_TYPES = new Set(['link', 'video', 'rich', 'article']);

/** Whether a file is a picture, by its type or else its extension. */
export function isImage(filename: string | undefined, contentType: string | undefined): boolean {
  if (contentType !== undefined) return contentType.toLowerCase().startsWith('image/');
  const dot = filename?.lastIndexOf('.') ?? -1;
  return dot >= 0 && IMAGE_EXTENSIONS.has(filename!.slice(dot + 1).toLowerCase());
}

/** Whether the text is only links (with a scheme, as Discord previews them; `<…>` too) and space. Anything else
 *  someone wrote is the joke, so their words show alone. */
export function isLinkOnly(content: string): boolean {
  const parts = content.split(/\s+/).filter(Boolean);
  return parts.length > 0 && parts.every((w) => /^<?https?:\/\/[^\s<>]+>?$/.test(w));
}

/** Whether a fresh copy of the message may have a picture to show: an image file, an image or GIF preview, or the
 *  thumbnail of a link preview when the message is only a link. */
export function mayHaveImage(m: ArchivedMessage): boolean {
  return m.attachmentCount > m.attachments.length
    || m.attachments.some((a) => isImage(a.filename, a.contentType))
    || m.embeds.some((e) => IMAGE_EMBED_TYPES.has(e.type ?? ''))
    || (isLinkOnly(m.content) && m.embeds.some((e) => LINK_EMBED_TYPES.has(e.type ?? '')));
}

/** Discord's markup made readable: `<@id>` → "@Name", `<#id>` → "#channel", `<@&id>` → "@Role", `<:pog:123>` → ":pog:". */
export function readable(content: string, archive: ServerArchive): string {
  return content
    .replace(/<@&(\w+)>/g, (_, id) => { const r = archive.roles?.find((x) => x.id === id); return r ? '@' + r.name : '@role'; })
    .replace(/<@!?(\d+|[a-z]+)>/g, (_, id) => { const u = archive.users[id]; return u ? '@' + u.displayName : '@someone'; })
    .replace(/<#(\w+)>/g, (_, id) => { const c = archive.channels.find((x) => x.id === id); return c ? '#' + c.name : '#channel'; })
    .replace(/<a?:(\w+):\d+>/g, (_, n) => `:${n}:`);
}

export function quote(m: ArchivedMessage, archive: ServerArchive): string {
  const text = readable(m.content, archive).trim();
  if (text) return text;
  if (m.attachmentCount > 0 || m.attachments.length > 0 || m.embeds.length > 0) return '🖼️ An image';
  if (m.stickerCount > 0) return '🏷️ A sticker';
  return '';
}

export const MOST_LIKED_BOARD_LENGTH = 50;

export class MostLiked {
  readonly rule: LikeRule;
  private ranked: LikedMessage[];
  private byID: Map<string, LikedMessage>;

  constructor(archive: ServerArchive, rule: LikeRule, excludedChannels: Set<string>) {
    this.rule = effectiveRule(rule, archive);
    const isBot = (id: string) => archive.users[id]?.isBot === true;
    const ranked: LikedMessage[] = [];
    for (const m of archive.messages) {
      if (isBot(m.authorID) || excludedChannels.has(m.channelID)) continue;
      const n = likes(this.rule, m, isBot);
      if (n <= 0) continue;
      let top: ArchivedReaction | undefined;
      for (const r of countedReactions(this.rule, m)) if (r.count > (top?.count ?? 0)) top = r;
      ranked.push({
        id: m.id, channelID: m.channelID, authorID: m.authorID,
        authorName: archive.users[m.authorID]?.displayName ?? unknownName(m.authorID),
        timestamp: m.timestamp, quote: quote(m, archive), likes: n, topReaction: top?.emoji, mayHaveImage: mayHaveImage(m),
      });
    }
    ranked.sort((x, y) => y.likes - x.likes || x.timestamp - y.timestamp || (x.id < y.id ? -1 : x.id > y.id ? 1 : 0));
    this.ranked = ranked;
    this.byID = new Map(ranked.map((x) => [x.id, x]));
  }

  top(limit = 3, hidden: Set<string> = new Set()): LikedMessage[] {
    const out: LikedMessage[] = [];
    for (const m of this.ranked) {
      if (hidden.has(m.authorID)) continue;
      out.push(m);
      if (out.length >= limit) break;
    }
    return out;
  }

  message(id: string): LikedMessage | undefined {
    return this.byID.get(id);
  }

  /** Certified Banger's board: one row per message. When one person's messages tie for the top, only their earliest stays. */
  board(): Leaderboard {
    const best = this.ranked[0]?.likes;
    const topAuthors = new Set<string>();
    const entries: Entry[] = [];
    for (const m of this.ranked) {
      if (m.likes === best) {
        if (topAuthors.has(m.authorID)) continue;
        topAuthors.add(m.authorID);
      }
      entries.push({ id: m.id, label: m.authorName, value: m.likes, detail: m.quote, people: [m.authorID] });
      if (entries.length >= MOST_LIKED_BOARD_LENGTH) break;
    }
    return {
      id: MOST_LIKED_BOARD_ID, title: 'Most-liked messages',
      blurb: 'Single messages with the most likes, counted the way you picked on the Likes page.', category: 'Reactions', entries,
    };
  }
}

// MARK: Mentioners

export class Mentioners {
  private counts = new Map<string, Map<string, number>>();
  private names = new Map<string, string>();

  constructor(archive: ServerArchive) {
    const isHuman = (id: string) => archive.users[id]?.isBot !== true;
    for (const m of archive.messages) {
      if (!isHuman(m.authorID)) continue;
      for (const mentioned of new Set(m.mentionedUserIDs)) {
        if (!isHuman(mentioned) || mentioned === m.authorID) continue;
        let inner = this.counts.get(mentioned);
        if (!inner) { inner = new Map(); this.counts.set(mentioned, inner); }
        inner.set(m.authorID, (inner.get(m.authorID) ?? 0) + 1);
      }
    }
    for (const [id, u] of Object.entries(archive.users)) this.names.set(id, u.displayName);
  }

  top(userID: string, hidden: Set<string>, limit = 3): Entry[] {
    const entries: Entry[] = Array.from(this.counts.get(userID) ?? [])
      .filter(([id]) => !hidden.has(id))
      .map(([id, count]) => ({ id, label: this.names.get(id) ?? unknownName(id), value: count, people: [id] }));
    entries.sort((x, y) => y.value - x.value || standardCompare(x.label, y.label) || (x.id < y.id ? -1 : 1));
    return entries.slice(0, limit);
  }
}

// MARK: Award examples

export interface Example {
  messageID: string;
  people: string[];
  text: string;
  channelID: string;
  channel: string;
  date: number;
  reactions: number;
}

export const EXAMPLE_BOARD_IDS = ['haikus', 'pangrams', 'palindromes', 'keyboardSmashes', 'nice', 'wishes', 'selfReplies', 'jinxes'];

const peopleKey = (people: string[]) => [...people].sort().join('|');

export class AwardExamples {
  private byBoard = new Map<string, Map<string, Example[]>>();

  constructor(archive: ServerArchive) {
    const channelNames = new Map(archive.channels.map((c) => [c.id, c.name]));
    const total = (m: ArchivedMessage) => m.reactions.reduce((s, r) => s + r.count, 0);
    const example = (m: ArchivedMessage, people: string[], text?: string, reactions?: number): Example => ({
      messageID: m.id, people: [...people].sort(), text: text ?? words(readable(m.content, archive)).join(' '),
      channelID: m.channelID, channel: '#' + (channelNames.get(m.channelID) ?? m.channelID), date: m.timestamp,
      reactions: reactions ?? total(m),
    });
    const add = (boardID: string, e: Example) => {
      let board = this.byBoard.get(boardID);
      if (!board) { board = new Map(); this.byBoard.set(boardID, board); }
      const key = peopleKey(e.people);
      const list = board.get(key);
      if (list) list.push(e); else board.set(key, [e]);
    };
    const ordered = archive.messages.filter((m) => archive.users[m.authorID]?.isBot !== true)
      .sort((x, y) => x.timestamp - y.timestamp || (x.id < y.id ? -1 : 1));
    for (const m of ordered) {
      const c = m.content;
      const author = [m.authorID];
      const lines = haikuLines(c);
      if (lines) add('haikus', example(m, author, lines.join(' / ')));
      if (isPangram(c)) add('pangrams', example(m, author));
      if (isPalindrome(c)) add('palindromes', example(m, author));
      if (isKeyboardSmash(c)) add('keyboardSmashes', example(m, author));
      if (isNice(c)) add('nice', example(m, author));
      const t = local(m.timestamp);
      if (t.hour % 12 === 11 && t.minute === 11) add('wishes', example(m, author));
      if (m.replyToAuthorID === m.authorID) add('selfReplies', example(m, author));
    }
    const found = jinxes(archive).sort((x, y) => x.later.timestamp - y.later.timestamp || (x.later.id < y.later.id ? -1 : 1));
    for (const j of found) {
      add('jinxes', example(j.later, [j.earlier.authorID, j.later.authorID], undefined, total(j.earlier) + total(j.later)));
    }
  }

  /** Channels whose examples are never quoted on stage. Kept in step with the server's NSFW channels. */
  nsfwChannels = new Set<string>();

  matches(boardID: string, entry: Entry): Example[] {
    return this.byBoard.get(boardID)?.get(peopleKey(entry.people)) ?? [];
  }

  /** The match to quote on stage: the most-reacted one with text, outside NSFW channels; ties go to the most recent. */
  quote(boardID: string, entry: Entry): Example | undefined {
    let best: Example | undefined;
    for (const e of this.matches(boardID, entry)) {
      if (e.text === '' || this.isNSFW(e)) continue;
      if (!best || compareTuples([e.reactions, e.date, e.messageID], [best.reactions, best.date, best.messageID]) > 0) best = e;
    }
    return best;
  }

  isNSFW(example: Example): boolean {
    return this.nsfwChannels.has(example.channelID);
  }
}
