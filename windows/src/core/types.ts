// Archive and leaderboard types, matching the Mac app's JSON so archives can move between the two.

export type ChannelStatus = 'pending' | 'complete' | 'noAccess';

export interface ArchivedRole {
  id: string;
  name: string;
  color: number;
  position: number;
}

export interface ArchivedUser {
  id: string;
  /** The server nickname if any, else the Discord display name, else the username. */
  displayName: string;
  isBot: boolean;
  username?: string;
  globalName?: string;
  nickname?: string;
  avatarHash?: string;
  guildAvatarHash?: string;
  guildBannerHash?: string;
  decorationAsset?: string;
}

export interface ArchivedChannel {
  id: string;
  name: string;
  status: ChannelStatus;
  messageCount: number;
  isNSFW: boolean;
}

export interface ArchivedAttachment {
  filename: string;
  contentType?: string;
}

export interface ArchivedEmbed {
  type?: string;
  url?: string;
}

export interface ArchivedReaction {
  /** What to show people, e.g. "😂" or ":pog:". */
  emoji: string;
  /** What the API expects in URLs, e.g. "😂" or "pog:123". */
  emojiKey: string;
  count: number;
  /** Who reacted; undefined when reactors weren't fetched. */
  userIDs?: string[];
}

export interface ArchivedMessage {
  id: string;
  channelID: string;
  authorID: string;
  /** Milliseconds since 1970 (in memory); an ISO 8601 string on disk. */
  timestamp: number;
  content: string;
  attachmentCount: number;
  stickerCount: number;
  mentionedUserIDs: string[];
  replyToAuthorID?: string;
  isEdited: boolean;
  isPinned: boolean;
  reactions: ArchivedReaction[];
  attachments: ArchivedAttachment[];
  embeds: ArchivedEmbed[];
}

export interface ServerArchive {
  guildID: string;
  guildName: string;
  /** Milliseconds since 1970. */
  rangeStart: number;
  rangeEnd: number;
  users: Record<string, ArchivedUser>;
  channels: ArchivedChannel[];
  messages: ArchivedMessage[];
  includesReactors: boolean;
  lastUpdated: number;
  memberIDs?: string[];
  roles?: ArchivedRole[];
  memberRoleIDs?: Record<string, string[]>;
}

export function formerMemberIDs(archive: ServerArchive): Set<string> {
  if (!archive.memberIDs) return new Set();
  const members = new Set(archive.memberIDs);
  return new Set(Object.keys(archive.users).filter((id) => !members.has(id)));
}

export function nsfwChannelIDs(archive: ServerArchive, override: Set<string> | null): Set<string> {
  return override ?? new Set(archive.channels.filter((c) => c.isNSFW).map((c) => c.id));
}

export type Category =
  | 'Activity'
  | 'Reactions'
  | 'Style'
  | 'Timing'
  | 'Pairs'
  | 'Server-wide'
  | 'House Rules'
  | 'After Hours'
  | 'Server Mosts';

export const RAW_STAT_CATEGORIES: Category[] = ['Activity', 'Reactions', 'Style', 'Timing', 'Pairs', 'Server-wide', 'House Rules'];

export interface Entry {
  /** User ID, channel ID, emoji, etc. Unique within a leaderboard. */
  id: string;
  label: string;
  value: number;
  detail?: string;
  /** User IDs this row is about. Empty for server-wide rows. */
  people: string[];
}

export interface Leaderboard {
  id: string;
  title: string;
  blurb: string;
  category: Category;
  entries: Entry[];
}

/** The board without rows about any of these people. Everyone else keeps their value; ranks close up. */
export function omitting(board: Leaderboard, userIDs: Set<string>): Leaderboard {
  if (userIDs.size === 0) return board;
  return { ...board, entries: board.entries.filter((e) => !e.people.some((p) => userIDs.has(p))) };
}

export interface Haiku {
  messageID: string;
  lines: string[];
  author: string;
  authorID: string;
  channel: string;
  date: number;
}
