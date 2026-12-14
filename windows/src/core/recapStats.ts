// Turns a ServerArchive into leaderboards. Ported from RecapStats.swift.
import type { ArchivedMessage, Category, Entry, Haiku, Leaderboard, ServerArchive } from './types';
import {
  formatDay, graphemeCount, graphemes, isLetter, local, prefix, standardCompare, unknownName, words,
} from './text';
import { haikuLines, isKeyboardSmash, isNice, isPalindrome, isPangram, jinxText } from './wordplay';
import * as Trendsetter from './trendsetter';

export const DEAD_CHAT_GAP = 4 * 3600_000;
export const MONOLOGUE_LENGTH = 5;
export const MONOLOGUE_GAP = 10 * 60_000;
export const RATE_MINIMUM = 50;
export const JINX_WINDOW = 10_000;
export const NO_SHAME_MINIMUM = 20;
export const SILENT_WITNESS_MINIMUM = 10;

const CUSTOM_EMOJI = /<a?:\w+:\d+>/g;
const IMAGE_EXTENSIONS = new Set(['png', 'jpg', 'jpeg', 'webp', 'heic']);
const LAUGH = /\b(lol+|lmf?ao+|haha[ha]*|rofl|xd)\b|😂|🤣|💀/iu;
const EMOJI_PRESENTATION = /^\p{Emoji_Presentation}/u;
const EMOJI = /^\p{Emoji}/u;

class Tally {
  messages = 0; words = 0; longestMessage = 0; attachments = 0; links = 0;
  mentionsGiven = 0; mentionsReceived = 0; repliesSent = 0; repliesReceived = 0; edits = 0;
  nightOwl = 0; earlyBird = 0; weekend = 0;
  allCaps = 0; questions = 0; laughs = 0; oneWord = 0; exclamations = 0; stickers = 0; pins = 0;
  reactionsGiven = 0; reactionsReceived = 0; selfReacts = 0;
  characters = 0; workHours = 0; images = 0; gifs = 0; emojis = 0;
  monologues = 0; chatKills = 0; chatRevivals = 0; haikus = 0;
  pangrams = 0; palindromes = 0; keyboardSmashes = 0; nice = 0; wishes = 0; selfReplies = 0;
  imageMessages = 0; emojiMessages = 0; mentionMessages = 0;
  channels = new Set<string>();
  days = new Map<number, { count: number; date: number }>();
  get dayCount() { return this.days.size; }
  get channelCount() { return this.channels.size; }
  get longestStreak() {
    let longest = 0, current = 0;
    let previous: number | null = null;
    for (const day of Array.from(this.days.keys()).sort((a, b) => a - b)) {
      current = previous !== null && day === previous + 1 ? current + 1 : 1;
      longest = Math.max(longest, current);
      previous = day;
    }
    return longest;
  }
}

/** Highest value first; ties broken alphabetically so results are stable. */
export function sorted(entries: Entry[]): Entry[] {
  return entries.sort((a, b) => (a.value !== b.value ? b.value - a.value : standardCompare(a.label, b.label)));
}

function hourLabel(hour: number): string {
  const suffix = hour < 12 ? 'AM' : 'PM';
  const display = hour % 12 === 0 ? 12 : hour % 12;
  return `${display} ${suffix}`;
}

function extension(filename: string): string {
  const dot = filename.lastIndexOf('.');
  return dot > 0 ? filename.slice(dot + 1).toLowerCase() : '';
}

export function imageCount(m: ArchivedMessage): number {
  const uploads = m.attachments.filter((a) =>
    a.contentType ? a.contentType.startsWith('image/') && a.contentType !== 'image/gif' : IMAGE_EXTENSIONS.has(extension(a.filename)));
  return uploads.length + m.embeds.filter((e) => e.type === 'image').length;
}

export function containsGIF(m: ArchivedMessage): boolean {
  if (m.attachments.some((a) => a.contentType === 'image/gif' || a.filename.toLowerCase().endsWith('.gif'))) return true;
  if (m.embeds.some((e) => e.type === 'gifv')) return true;
  const lower = m.content.toLowerCase();
  return Trendsetter.GIF_HOSTS.some((h) => lower.includes(h));
}

export function emojiCount(content: string): number {
  const custom = content.match(CUSTOM_EMOJI)?.length ?? 0;
  const rest = content.replace(CUSTOM_EMOJI, '');
  if (/^[\x00-\x7f]*$/.test(rest)) return custom;
  let unicode = 0;
  for (const g of graphemes(rest)) {
    if (EMOJI_PRESENTATION.test(g) || (EMOJI.test(g) && g.includes('️'))) unicode++;
  }
  return custom + unicode;
}

const reactionTotal = (m: ArchivedMessage) => m.reactions.reduce((s, r) => s + r.count, 0);
const byTime = (a: ArchivedMessage, b: ArchivedMessage) =>
  a.timestamp !== b.timestamp ? a.timestamp - b.timestamp : a.id < b.id ? -1 : a.id > b.id ? 1 : 0;

function namer(archive: ServerArchive) {
  return (id: string) => archive.users[id]?.displayName ?? unknownName(id);
}
function humanCheck(archive: ServerArchive) {
  return (id: string) => archive.users[id]?.isBot !== true;
}

function allCapsCheck(content: string): boolean {
  const letters = Array.from(content).filter(isLetter).join('');
  return Array.from(letters).length >= 5 && letters === letters.toUpperCase() && letters !== letters.toLowerCase();
}

export function leaderboards(archive: ServerArchive): Leaderboard[] {
  const isHuman = humanCheck(archive);
  const name = namer(archive);
  const tallies = new Map<string, Tally>();
  for (const [id, user] of Object.entries(archive.users)) if (!user.isBot) tallies.set(id, new Tally());
  const tally = (id: string) => {
    let t = tallies.get(id);
    if (!t) { t = new Tally(); tallies.set(id, t); }
    return t;
  };

  const channelCounts = new Map<string, number>();
  const hourCounts = new Map<number, number>();
  const emojiCounts = new Map<string, number>();
  let hasReactors = false;

  for (const message of archive.messages) {
    const time = local(message.timestamp);
    channelCounts.set(message.channelID, (channelCounts.get(message.channelID) ?? 0) + 1);
    hourCounts.set(time.hour, (hourCounts.get(time.hour) ?? 0) + 1);

    for (const reaction of message.reactions) {
      emojiCounts.set(reaction.emoji, (emojiCounts.get(reaction.emoji) ?? 0) + reaction.count);
      if (!reaction.userIDs) continue;
      hasReactors = true;
      for (const reactor of reaction.userIDs) {
        if (!isHuman(reactor)) continue;
        tally(reactor).reactionsGiven++;
        if (reactor === message.authorID) tally(reactor).selfReacts++;
      }
    }

    const mentioned = new Set(message.mentionedUserIDs);
    let mentions = 0;
    for (const id of mentioned) {
      if (isHuman(id) && id !== message.authorID) { tally(id).mentionsReceived++; mentions++; }
    }
    const replyTo = message.replyToAuthorID;
    if (replyTo && isHuman(replyTo) && replyTo !== message.authorID) tally(replyTo).repliesReceived++;

    if (!isHuman(message.authorID)) continue;
    const t = tally(message.authorID);
    const content = message.content;
    const wordCount = words(content).length;
    const isWeekend = time.weekday === 0 || time.weekday === 6;
    const length = graphemeCount(content);

    t.messages++;
    t.words += wordCount;
    t.characters += length;
    t.longestMessage = Math.max(t.longestMessage, length);
    const images = imageCount(message), emojis = emojiCount(content);
    t.images += images;
    if (images > 0) t.imageMessages++;
    if (containsGIF(message)) t.gifs++;
    t.emojis += emojis;
    if (emojis > 0) t.emojiMessages++;
    t.channels.add(message.channelID);
    if (!isWeekend && time.hour >= 9 && time.hour < 17) t.workHours++;
    t.attachments += message.attachmentCount;
    t.stickers += message.stickerCount;
    t.mentionsGiven += mentions;
    if (mentions > 0) t.mentionMessages++;
    t.reactionsReceived += reactionTotal(message);
    if (replyTo != null) t.repliesSent++;
    if (replyTo === message.authorID) t.selfReplies++;
    if (message.isEdited) t.edits++;
    if (message.isPinned) t.pins++;
    if (content.includes('http://') || content.includes('https://')) t.links++;
    if (time.hour < 5) t.nightOwl++;
    if (time.hour >= 5 && time.hour < 8) t.earlyBird++;
    if (isWeekend) t.weekend++;
    if (content.includes('?')) t.questions++;
    if (content.includes('!')) t.exclamations++;
    if (wordCount === 1) t.oneWord++;
    if (haikuLines(content)) t.haikus++;
    if (isPangram(content)) t.pangrams++;
    if (isPalindrome(content)) t.palindromes++;
    if (isKeyboardSmash(content)) t.keyboardSmashes++;
    if (isNice(content)) t.nice++;
    if (time.hour % 12 === 11 && time.minute === 11) t.wishes++;
    if (LAUGH.test(content)) t.laughs++;
    if (allCapsCheck(content)) t.allCaps++;
    const previous = t.days.get(time.dayNumber);
    t.days.set(time.dayNumber, {
      count: (previous?.count ?? 0) + 1,
      date: Math.min(previous?.date ?? message.timestamp, message.timestamp),
    });
  }

  // Monologues and dead chats depend on message order within each channel.
  for (const channelMessages of groupBy(archive.messages, (m) => m.channelID).values()) {
    const ordered = channelMessages.sort(byTime);
    let runLength = 1;
    const endRun = (author: string) => {
      if (runLength >= MONOLOGUE_LENGTH && isHuman(author)) tally(author).monologues++;
    };
    for (let i = 1; i < ordered.length; i++) {
      const previous = ordered[i - 1], message = ordered[i];
      const gap = message.timestamp - previous.timestamp;
      if (gap >= DEAD_CHAT_GAP) {
        if (isHuman(previous.authorID)) tally(previous.authorID).chatKills++;
        if (isHuman(message.authorID)) tally(message.authorID).chatRevivals++;
      }
      if (message.authorID === previous.authorID && gap <= MONOLOGUE_GAP) {
        runLength++;
      } else {
        endRun(previous.authorID);
        runLength = 1;
      }
    }
    if (ordered.length) endRun(ordered[ordered.length - 1].authorID);
  }

  const userBoard = (
    id: string, title: string, blurb: string, category: Category,
    value: (t: Tally) => number,
    options: { minMessages?: number; detail?: (t: Tally) => string | undefined } = {},
  ): Leaderboard => {
    const min = options.minMessages ?? 0;
    const entries: Entry[] = [];
    for (const [userID, t] of tallies) {
      if (t.messages < min) continue;
      entries.push({ id: userID, label: name(userID), value: value(t), detail: options.detail?.(t), people: [userID] });
    }
    return { id, title, blurb: min > 0 ? `${blurb} (min. ${min} messages)` : blurb, category, entries: sorted(entries) };
  };

  type Spec = [string, string, string, Category, (t: Tally) => number];
  const specs: Spec[] = [
    ['messages', 'Messages sent', 'Who talked the most (and the least).', 'Activity', (t) => t.messages],
    ['words', 'Words typed', 'Total words across all messages.', 'Activity', (t) => t.words],
    ['activeDays', 'Days active', 'Distinct days they posted at least once.', 'Activity', (t) => t.dayCount],
    ['attachments', 'Files & images posted', 'Attachments uploaded.', 'Activity', (t) => t.attachments],
    ['links', 'Links shared', 'Messages containing a link.', 'Activity', (t) => t.links],
    ['mentionsGiven', '@ mentions made', 'Who pings people the most.', 'Activity', (t) => t.mentionsGiven],
    ['mentionsReceived', "Got @'d", 'Who gets pinged the most.', 'Activity', (t) => t.mentionsReceived],
    ['repliesSent', 'Replies sent', 'Messages sent as a reply.', 'Activity', (t) => t.repliesSent],
    ['repliesReceived', 'Replies received', 'Whose messages get replied to most.', 'Activity', (t) => t.repliesReceived],
    ['reactionsReceived', 'Reactions received', 'Reactions on their messages.', 'Reactions', (t) => t.reactionsReceived],
    ['longestMessage', 'Longest single message', 'Characters in their biggest wall of text.', 'Style', (t) => t.longestMessage],
    ['stickers', 'Stickers sent', 'Sticker enthusiasts.', 'Style', (t) => t.stickers],
    ['edits', 'Messages edited', 'Typo fixers and history rewriters.', 'Style', (t) => t.edits],
    ['pins', 'Messages pinned', 'Messages of theirs that got pinned.', 'Style', (t) => t.pins],
    ['allCaps', 'ALL CAPS', 'Messages typed entirely in capitals.', 'Style', (t) => t.allCaps],
    ['questions', 'Question asker', 'Messages containing a question mark.', 'Style', (t) => t.questions],
    ['exclamations', 'Exclaimer!', 'Messages containing an exclamation mark.', 'Style', (t) => t.exclamations],
    ['laughs', 'Laugh track', 'Messages with lol, lmao, haha, 😂, 💀…', 'Style', (t) => t.laughs],
    ['oneWord', 'One-word wonder', 'Messages that are exactly one word.', 'Style', (t) => t.oneWord],
    ['nightOwl', 'Night owl', 'Messages sent between midnight and 5 AM.', 'Timing', (t) => t.nightOwl],
    ['earlyBird', 'Early bird', 'Messages sent between 5 and 8 AM.', 'Timing', (t) => t.earlyBird],
    ['weekend', 'Weekend warrior', 'Messages sent on Saturday or Sunday.', 'Timing', (t) => t.weekend],
    ['workHours', 'Work-hours messages', 'Messages sent Monday to Friday, 9 AM to 5 PM.', 'Timing', (t) => t.workHours],
    ['images', 'Images posted', 'Pictures uploaded or linked (GIFs not included).', 'Style', (t) => t.images],
    ['gifs', 'GIFs posted', 'Messages with a GIF: uploads, Tenor, or Giphy.', 'Style', (t) => t.gifs],
    ['emojis', 'Emoji typed', 'Emoji in message text, including custom server emoji.', 'Style', (t) => t.emojis],
    ['monologues', 'Monologues', 'Runs of 5+ messages in a row in one channel, each within 10 minutes.', 'Activity', (t) => t.monologues],
    ['chatKills', 'Chat killer', 'Times a channel went quiet for 4+ hours right after their message.', 'Activity', (t) => t.chatKills],
    ['chatRevivals', 'Chat reviver', 'Times they posted first after a channel was quiet for 4+ hours.', 'Activity', (t) => t.chatRevivals],
    ['streak', 'Longest daily streak', 'Most days in a row with at least one message.', 'Activity', (t) => t.longestStreak],
    ['channelsPosted', 'Channels posted in', 'Different channels and threads they posted in.', 'Activity', (t) => t.channelCount],
    ['haikus', 'Accidental haikus', 'Messages that happen to be 5-7-5 haikus.', 'Style', (t) => t.haikus],
    ['pangrams', 'Accidental pangrams', 'Messages that use every letter from A to Z.', 'Style', (t) => t.pangrams],
    ['palindromes', 'Accidental palindromes', 'Messages of 3+ words whose letters read the same backward.', 'Style', (t) => t.palindromes],
    ['keyboardSmashes', 'Keyboard smashes', 'Messages that are pure home-row gibberish, like asdfjkl.', 'Style', (t) => t.keyboardSmashes],
    ['nice', 'Nice.', 'Messages with a 69 or 420 in them.', 'Style', (t) => t.nice],
    ['wishes', '11:11 wishes', 'Messages sent at exactly 11:11, AM or PM.', 'Timing', (t) => t.wishes],
    ['selfReplies', 'Self-replies', 'Replies to their own messages.', 'Activity', (t) => t.selfReplies],
    ['imageMessages', 'Messages with images', 'Messages with at least one image (GIFs not included).', 'Style', (t) => t.imageMessages],
    ['emojiMessages', 'Messages with emoji', 'Messages with at least one emoji typed in the text.', 'Style', (t) => t.emojiMessages],
    ['mentionMessages', 'Messages with @mentions', 'Messages that @ at least one other person.', 'Activity', (t) => t.mentionMessages],
  ];
  const boards = specs.map(([id, title, blurb, category, value]) => userBoard(id, title, blurb, category, value));

  boards.push(userBoard('averageWords', 'Average words per message', 'Essay writers vs. one-word repliers (min. 10 messages).', 'Style',
    (t) => (t.messages >= 10 ? t.words / t.messages : 0)));
  boards.push(userBoard('averageLength', 'Average message length', 'Characters per message.', 'Style',
    (t) => t.characters / t.messages, { minMessages: RATE_MINIMUM }));
  boards.push(userBoard('reactionsPerMessage', 'Reactions per message', 'Average reactions on each message.', 'Reactions',
    (t) => t.reactionsReceived / t.messages, { minMessages: RATE_MINIMUM }));
  boards.push(userBoard('editRate', '% of messages edited', 'Share of their messages they went back and edited.', 'Style',
    (t) => (t.edits * 100) / t.messages, { minMessages: RATE_MINIMUM }));
  boards.push(userBoard('messagesTenPlus', 'Messages sent (10+ club)', 'Message counts, leaving out people who barely posted.', 'Activity',
    (t) => t.messages, { minMessages: 10 }));
  boards.push(userBoard('bestDay', 'Biggest single day', 'Most messages they sent in one day.', 'Activity',
    (t) => bestDay(t)?.count ?? 0, { detail: (t) => { const b = bestDay(t); return b ? formatDay(b.date) : undefined; } }));

  if (hasReactors) {
    boards.push(userBoard('reactionsGiven', 'Reactions given', 'Who reacts the most.', 'Reactions', (t) => t.reactionsGiven));
    boards.push(userBoard('selfReacts', 'Self-reactor', 'Reacted to their own message.', 'Reactions', (t) => t.selfReacts));
  }

  boards.push({ id: 'duos', title: 'Duos', blurb: 'Pairs who reply to and @ each other the most.', category: 'Pairs',
    entries: sorted(duoEntries(archive, name)) });
  boards.push({ id: 'jinxes', title: 'Jinxes', blurb: 'Pairs who sent the same message within 10 seconds of each other.',
    category: 'Pairs', entries: sorted(jinxEntries(archive, name)) });

  const channelNames = new Map<string, string>();
  for (const c of archive.channels) if (!channelNames.has(c.id)) channelNames.set(c.id, c.name);
  const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
  boards.push({ id: 'topChannels', title: 'Busiest channels', blurb: 'Messages per channel.', category: 'Server-wide',
    entries: sorted(Array.from(channelCounts, ([id, v]) => ({ id, label: '#' + (channelNames.get(id) ?? id), value: v, people: [] }))) });
  boards.push({ id: 'busiestHours', title: 'Busiest hours', blurb: `Messages by hour of day (${tz}).`, category: 'Server-wide',
    entries: sorted(Array.from(hourCounts, ([h, v]) => ({ id: String(h), label: hourLabel(h), value: v, people: [] }))) });
  boards.push({ id: 'topReactionEmojis', title: 'Top reaction emoji', blurb: 'Most-used reactions.', category: 'Server-wide',
    entries: sorted(Array.from(emojiCounts, ([e, v]) => ({ id: e, label: e, value: v, people: [] }))) });

  const mostReacted: Entry[] = archive.messages
    .map((m) => ({ m, count: reactionTotal(m) }))
    .filter((x) => x.count > 0)
    .sort((a, b) => b.count - a.count)
    .slice(0, 25)
    .map(({ m, count }) => ({ id: m.id, label: name(m.authorID), value: count, detail: prefix(m.content, 120), people: [m.authorID] }));

  // Only the top 25 are kept, so rank by length first and build entries for the winners alone.
  const lengths = archive.messages.filter((m) => isHuman(m.authorID)).map((m) => ({ m, length: graphemeCount(m.content) }));
  lengths.sort((a, b) => b.length - a.length);
  const cutoff = lengths.length > 25 ? lengths[24].length : -1;
  const longest = sorted(lengths.filter((x) => x.length >= cutoff).map(({ m, length }) => ({
    id: m.id, label: name(m.authorID), value: length, detail: prefix(m.content, 120), people: [m.authorID],
  }))).slice(0, 25);
  boards.push({ id: 'longestMessages', title: 'Longest messages', blurb: 'The single longest messages, in characters.',
    category: 'Style', entries: longest });
  boards.push({ id: 'mostReactedMessages', title: 'Most-reacted messages', blurb: 'The messages that got the biggest response.',
    category: 'Server-wide', entries: mostReacted });
  return [...boards, ...trendBoards(archive)];
}

function bestDay(t: Tally): { count: number; date: number } | undefined {
  let best: { count: number; date: number } | undefined;
  for (const d of t.days.values()) {
    if (!best || d.count > best.count || (d.count === best.count && d.date < best.date)) best = d;
  }
  return best;
}

export function trendBoards(archive: ServerArchive): Leaderboard[] {
  const isHuman = humanCheck(archive);
  const name = namer(archive);
  const ordered = archive.messages.filter((m) => isHuman(m.authorID)).sort(byTime);

  function* phraseUses(): Generator<Trendsetter.Use> {
    for (const m of ordered) yield { person: m.authorID, time: m.timestamp, items: Trendsetter.phrases(m.content) };
  }
  function* emojiUses(): Generator<Trendsetter.Use> {
    for (const m of ordered) {
      yield { person: m.authorID, time: m.timestamp, items: Trendsetter.emojiAndGIFs(m) };
      for (const r of m.reactions) {
        if (!r.emojiKey.includes(':')) continue;
        for (const id of r.userIDs ?? []) if (isHuman(id)) yield { person: id, time: m.timestamp, items: [r.emojiKey] };
      }
    }
  }
  const board = (id: string, title: string, blurb: string, list: Trendsetter.Trend[]): Leaderboard => ({
    id, title, blurb, category: 'Style',
    entries: sorted(Trendsetter.bestPerPerson(list).map((t) => ({
      id: t.originator, label: name(t.originator), value: t.adopters,
      detail: `started ${Trendsetter.display(t.item)} — picked up by ${t.adopters} people`, people: [t.originator],
    }))),
  });
  return [
    board('trendsetters', 'Trendsetters', 'Started a 2–4-word phrase that 3+ other people said later. Ranked by their best one.',
      Trendsetter.trends(phraseUses(), archive.rangeStart)),
    board('emojiTrendsetters', 'Emoji & GIF trendsetters',
      'First to use a custom emoji or GIF that 3+ other people used later. Ranked by their best one.',
      Trendsetter.trends(emojiUses(), archive.rangeStart)),
  ];
}

export function haikus(archive: ServerArchive): Haiku[] {
  const channelNames = new Map(archive.channels.map((c) => [c.id, c.name]));
  const found: Haiku[] = [];
  for (const m of archive.messages.filter((m) => archive.users[m.authorID]?.isBot !== true).sort(byTime)) {
    const lines = haikuLines(m.content);
    if (!lines) continue;
    found.push({
      messageID: m.id, lines, author: archive.users[m.authorID]?.displayName ?? unknownName(m.authorID), authorID: m.authorID,
      channel: '#' + (channelNames.get(m.channelID) ?? m.channelID), date: m.timestamp,
    });
  }
  return found;
}

// MARK: After Hours

const SPICY: [string, string][] = [['nsfwEggplant', '🍆'], ['nsfwPeach', '🍑'], ['nsfwSplash', '💦']];

interface AfterHoursTally {
  messages: number; allMessages: number; images: number; reactionsReceived: number; afterDark: number; reactionsGiven: number;
  emoji: Map<string, number>;
}

export function afterHoursBoards(archive: ServerArchive, nsfwChannels: Set<string>): Leaderboard[] {
  const isHuman = humanCheck(archive);
  const name = namer(archive);
  const tallies = new Map<string, AfterHoursTally>();
  const fresh = (): AfterHoursTally => ({
    messages: 0, allMessages: 0, images: 0, reactionsReceived: 0, afterDark: 0, reactionsGiven: 0, emoji: new Map(),
  });
  for (const [id, user] of Object.entries(archive.users)) if (!user.isBot) tallies.set(id, fresh());
  const tally = (id: string) => { let t = tallies.get(id); if (!t) { t = fresh(); tallies.set(id, t); } return t; };
  const bump = (t: AfterHoursTally, e: string) => t.emoji.set(e, (t.emoji.get(e) ?? 0) + 1);
  let hasReactors = false;

  for (const m of archive.messages) {
    const human = isHuman(m.authorID);
    if (human) tally(m.authorID).allMessages++;
    if (!nsfwChannels.has(m.channelID)) continue;
    for (const r of m.reactions) {
      if (!r.userIDs) continue;
      hasReactors = true;
      const spicy = graphemeCount(r.emoji) === 1 ? r.emoji : null;
      for (const reactor of r.userIDs) {
        if (!isHuman(reactor)) continue;
        const t = tally(reactor);
        t.reactionsGiven++;
        if (spicy) bump(t, spicy);
      }
    }
    if (!human) continue;
    const t = tally(m.authorID);
    t.messages++;
    t.images += imageCount(m) + (containsGIF(m) ? 1 : 0);
    t.reactionsReceived += reactionTotal(m);
    if (local(m.timestamp).hour < 4) t.afterDark++;
    for (const g of graphemes(m.content)) if (SPICY.some(([, e]) => e === g)) bump(t, g);
  }

  const board = (id: string, title: string, blurb: string, value: (t: AfterHoursTally) => number,
    including: (t: AfterHoursTally) => boolean = () => true): Leaderboard => ({
    id, title, blurb, category: 'After Hours',
    entries: sorted(Array.from(tallies).filter(([, t]) => including(t))
      .map(([userID, t]) => ({ id: userID, label: name(userID), value: value(t), people: [userID] }))),
  });
  const boards = [
    board('nsfwMessages', 'NSFW messages', 'Messages posted in NSFW channels.', (t) => t.messages),
    board('nsfwImages', 'NSFW images & GIFs', 'Images and GIFs posted in NSFW channels.', (t) => t.images),
    board('nsfwReactionsReceived', 'NSFW reactions received', 'Reactions on their messages in NSFW channels.', (t) => t.reactionsReceived),
    board('nsfwAfterDark', 'NSFW after dark', 'NSFW-channel messages sent between midnight and 4 AM.', (t) => t.afterDark),
    board('nsfwShare', '% of messages in NSFW', `Share of all their messages that went to NSFW channels (min. ${NO_SHAME_MINIMUM} messages)`,
      (t) => (t.messages * 100) / t.allMessages, (t) => t.allMessages >= NO_SHAME_MINIMUM),
    board('nsfwLurker', 'NSFW lurker', `Reactions given in NSFW channels per message posted there, plus one (min. ${SILENT_WITNESS_MINIMUM} reactions given)`,
      (t) => t.reactionsGiven / (t.messages + 1), (t) => hasReactors && t.reactionsGiven >= SILENT_WITNESS_MINIMUM),
    board('nsfwReactionsGiven', 'NSFW reactions given', 'Reactions they gave in NSFW channels.', (t) => t.reactionsGiven, () => hasReactors),
  ];
  for (const [id, emoji] of SPICY) {
    boards.push(board(id, `${emoji} used`, `${emoji} typed or reacted with in NSFW channels.`, (t) => t.emoji.get(emoji) ?? 0));
  }
  return boards;
}

// MARK: Pairs

function pairKey(a: string, b: string) {
  return [a, b].sort().join('|');
}

function pairEntries(counts: Map<string, number>, name: (id: string) => string): Entry[] {
  return Array.from(counts, ([key, count]) => {
    const ids = key.split('|');
    const names = ids.map(name).sort(standardCompare);
    return { id: key, label: names.join(' & '), value: count, people: ids };
  });
}

function duoEntries(archive: ServerArchive, name: (id: string) => string): Entry[] {
  const isHuman = humanCheck(archive);
  const pairs = new Map<string, number>();
  for (const m of archive.messages) {
    if (!isHuman(m.authorID)) continue;
    const partners = new Set([...m.mentionedUserIDs, ...(m.replyToAuthorID ? [m.replyToAuthorID] : [])]);
    for (const p of partners) {
      if (p === m.authorID || !isHuman(p)) continue;
      const key = pairKey(m.authorID, p);
      pairs.set(key, (pairs.get(key) ?? 0) + 1);
    }
  }
  return pairEntries(pairs, name);
}

function jinxEntries(archive: ServerArchive, name: (id: string) => string): Entry[] {
  const pairs = new Map<string, number>();
  for (const j of jinxes(archive)) {
    const key = pairKey(j.earlier.authorID, j.later.authorID);
    pairs.set(key, (pairs.get(key) ?? 0) + 1);
  }
  return pairEntries(pairs, name);
}

export function jinxes(archive: ServerArchive): { earlier: ArchivedMessage; later: ArchivedMessage }[] {
  const said: { message: ArchivedMessage; text: string }[] = [];
  for (const m of archive.messages) {
    if (archive.users[m.authorID]?.isBot === true) continue;
    const text = jinxText(m.content);
    if (text) said.push({ message: m, text });
  }
  const found: { earlier: ArchivedMessage; later: ArchivedMessage }[] = [];
  for (const channelSaid of groupBy(said, (s) => s.message.channelID).values()) {
    const ordered = channelSaid.sort((a, b) => byTime(a.message, b.message));
    for (let i = 0; i < ordered.length; i++) {
      const current = ordered[i];
      for (let j = i - 1; j >= 0; j--) {
        const earlier = ordered[j];
        if (current.message.timestamp - earlier.message.timestamp > JINX_WINDOW) break;
        if (earlier.text === current.text && earlier.message.authorID !== current.message.authorID) {
          found.push({ earlier: earlier.message, later: current.message });
          break;
        }
      }
    }
  }
  return found;
}

export function groupBy<T>(items: T[], key: (item: T) => string): Map<string, T[]> {
  const map = new Map<string, T[]>();
  for (const item of items) {
    const k = key(item);
    const list = map.get(k);
    if (list) list.push(item); else map.set(k, [item]);
  }
  return map;
}
