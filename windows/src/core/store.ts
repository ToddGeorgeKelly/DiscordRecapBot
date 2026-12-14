// Saves one JSON archive per server, plus small settings files, in the same layout and format as the Mac app.
import * as fs from 'node:fs';
import * as path from 'node:path';
import type { ServerArchive } from './types';
import { type AwardSettings, DEFAULT_MIN_MESSAGES, defaultAwardSettings } from './awards';
import { type LikeRule, DEFAULT_LIKE_EMOJI, defaultLikeRule } from './likes';
import { DEFAULT_RARE_MINIMUM, RARE_MODE_TITLES, type RareMode, type RareRule, defaultRareRule } from './shareOfTotal';
import { type ScoringSettings, parseScoring, serializeScoring, wholeNumber } from './scoring';

/** ISO 8601 without fractional seconds, which the Mac app's decoder can't read. */
export const isoDate = (ms: number) => new Date(ms).toISOString().replace(/\.\d{3}Z$/, 'Z');

export interface SavedServer {
  guildID: string;
  guildName: string;
}

export class ArchiveStore {
  constructor(readonly directory: string) {}

  private file(name: string) { return path.join(this.directory, name); }
  archivePath(guildID: string) { return this.file(`${guildID}.json`); }

  private ensureDir() { fs.mkdirSync(this.directory, { recursive: true }); }

  private writeAtomic(file: string, data: string) {
    this.ensureDir();
    const temp = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temp, data, 'utf8');
    fs.renameSync(temp, file);
  }

  // MARK: Archives

  serialize(archive: ServerArchive): string {
    // Written by hand in the Mac app's key order, streaming messages so huge archives don't build one giant object.
    const parts: string[] = [];
    parts.push(`{"guildID":${JSON.stringify(archive.guildID)},"guildName":${JSON.stringify(archive.guildName)}`);
    parts.push(`,"rangeStart":"${isoDate(archive.rangeStart)}","rangeEnd":"${isoDate(archive.rangeEnd)}"`);
    parts.push(`,"users":${JSON.stringify(archive.users)},"channels":${JSON.stringify(archive.channels)},"messages":[`);
    archive.messages.forEach((m, i) => {
      parts.push((i ? ',' : '') + JSON.stringify({ ...m, timestamp: isoDate(m.timestamp) }));
    });
    parts.push(`],"includesReactors":${archive.includesReactors},"lastUpdated":"${isoDate(archive.lastUpdated)}"`);
    if (archive.memberIDs) parts.push(`,"memberIDs":${JSON.stringify(archive.memberIDs)}`);
    if (archive.roles) parts.push(`,"roles":${JSON.stringify(archive.roles)}`);
    if (archive.memberRoleIDs) parts.push(`,"memberRoleIDs":${JSON.stringify(archive.memberRoleIDs)}`);
    parts.push('}');
    return parts.join('');
  }

  save(archive: ServerArchive) {
    this.writeAtomic(this.archivePath(archive.guildID), this.serialize(archive));
  }

  load(guildID: string): ServerArchive | null {
    const file = this.archivePath(guildID);
    if (!fs.existsSync(file)) return null;
    return ArchiveStore.parse(fs.readFileSync(file, 'utf8'));
  }

  static parse(text: string): ServerArchive {
    const raw = JSON.parse(text);
    const date = (v: unknown) => (typeof v === 'number' ? (v + 978_307_200) * 1000 : Date.parse(String(v)));
    for (const m of raw.messages ?? []) {
      m.timestamp = date(m.timestamp);
      m.attachments ??= [];
      m.embeds ??= [];
      m.reactions ??= [];
      m.mentionedUserIDs ??= [];
    }
    for (const c of raw.channels ?? []) c.isNSFW ??= false;
    return {
      ...raw,
      rangeStart: date(raw.rangeStart),
      rangeEnd: date(raw.rangeEnd),
      lastUpdated: raw.lastUpdated ? date(raw.lastUpdated) : Date.now(),
      users: raw.users ?? {},
      channels: raw.channels ?? [],
      messages: raw.messages ?? [],
      includesReactors: raw.includesReactors ?? true,
    };
  }

  /** Every server archive in the folder, sorted by name. Settings files and unreadable archives are skipped. */
  savedServers(): SavedServer[] {
    let files: string[] = [];
    try { files = fs.readdirSync(this.directory); } catch { return []; }
    const servers: SavedServer[] = [];
    for (const name of files) {
      const match = /^(\d+)\.json$/.exec(name);
      if (!match) continue;
      const guildName = this.peekName(this.file(name));
      if (guildName !== null) servers.push({ guildID: match[1], guildName });
    }
    return servers.sort((a, b) => a.guildName.localeCompare(b.guildName, undefined, { numeric: true }));
  }

  /** The server name, read from the start of the file so big archives don't have to be parsed. */
  private peekName(file: string): string | null {
    try {
      const fd = fs.openSync(file, 'r');
      const buffer = Buffer.alloc(65536);
      const read = fs.readSync(fd, buffer, 0, buffer.length, 0);
      fs.closeSync(fd);
      const head = buffer.subarray(0, read).toString('utf8');
      const m = /"guildName"\s*:\s*("(?:[^"\\]|\\.)*")/.exec(head);
      if (m) return JSON.parse(m[1]);
      const full = JSON.parse(fs.readFileSync(file, 'utf8'));
      return typeof full.guildName === 'string' ? full.guildName : null;
    } catch {
      return null;
    }
  }

  deleteArchive(guildID: string) {
    try { fs.unlinkSync(this.archivePath(guildID)); } catch { /* already gone */ }
  }

  // MARK: Settings

  private readIDs(name: string): Set<string> | null {
    try {
      return new Set(fs.readFileSync(this.file(name), 'utf8').split('\n').filter(Boolean));
    } catch {
      return null;
    }
  }

  private saveIDs(name: string, ids: Iterable<string>) {
    this.writeAtomic(this.file(name), Array.from(ids).sort().join('\n'));
  }

  private remove(name: string) {
    try { fs.unlinkSync(this.file(name)); } catch { /* not there */ }
  }

  omitted(guildID: string) { return this.readIDs(`${guildID}-omitted.txt`) ?? new Set<string>(); }
  saveOmitted(guildID: string, ids: Iterable<string>) { this.saveIDs(`${guildID}-omitted.txt`, ids); }

  omitsFormerMembers(guildID: string) { return fs.existsSync(this.file(`${guildID}-omit-former-members.txt`)); }
  saveOmitsFormerMembers(guildID: string, omits: boolean) {
    if (omits) this.writeAtomic(this.file(`${guildID}-omit-former-members.txt`), 'on');
    else this.remove(`${guildID}-omit-former-members.txt`);
  }

  nsfwOverride(guildID: string) { return this.readIDs(`${guildID}-nsfw.txt`); }
  saveNSFWOverride(guildID: string, ids: Set<string> | null) {
    if (ids) this.saveIDs(`${guildID}-nsfw.txt`, ids);
    else this.remove(`${guildID}-nsfw.txt`);
  }

  awardSettings(guildID: string): AwardSettings {
    try {
      const raw = JSON.parse(fs.readFileSync(this.file(`${guildID}-awards.json`), 'utf8'));
      return { minimumPeople: raw.minimumPeople ?? 1, overrides: raw.overrides ?? {} };
    } catch {
      return defaultAwardSettings();
    }
  }
  saveAwardSettings(guildID: string, settings: AwardSettings) {
    const overrides = Object.fromEntries(Object.entries(settings.overrides).sort(([x], [y]) => (x < y ? -1 : 1)));
    this.writeAtomic(this.file(`${guildID}-awards.json`), JSON.stringify({ minimumPeople: settings.minimumPeople, overrides }));
  }

  likeRule(guildID: string): LikeRule {
    try {
      const raw = JSON.parse(fs.readFileSync(this.file(`${guildID}-like-rule.json`), 'utf8'));
      return { mode: raw.mode ?? 'allReactions', emoji: raw.emoji ?? [...DEFAULT_LIKE_EMOJI] };
    } catch {
      return defaultLikeRule();
    }
  }
  saveLikeRule(guildID: string, rule: LikeRule) {
    this.writeAtomic(this.file(`${guildID}-like-rule.json`), JSON.stringify({ emoji: rule.emoji, mode: rule.mode }));
  }

  // MARK: Award show settings

  /** A single ID saved in its own text file. Null when the file is missing or blank. */
  private readID(name: string): string | null {
    try {
      const id = fs.readFileSync(this.file(name), 'utf8').trim();
      return id === '' ? null : id;
    } catch {
      return null;
    }
  }

  /** Null or blank deletes the file. */
  private saveID(name: string, id: string | null) {
    const trimmed = id?.trim() ?? '';
    if (trimmed === '') this.remove(name);
    else this.writeAtomic(this.file(name), trimmed);
  }

  /** The user ID of whoever hosts this server's show; their messages never count as votes. Null when nobody's picked. */
  showHostID(guildID: string) { return this.readID(`${guildID}-show-host.txt`); }
  saveShowHostID(guildID: string, userID: string | null) { this.saveID(`${guildID}-show-host.txt`, userID); }

  /** The channel whose messages are read as votes. Named for the single show channel that came before separate vote
   *  and post channels. Null when none is picked. */
  voteChannelID(guildID: string) { return this.readID(`${guildID}-show-channel.txt`); }
  saveVoteChannelID(guildID: string, channelID: string | null) { this.saveID(`${guildID}-show-channel.txt`, channelID); }

  /** The most awards one person can win in this server's show. Null when there's no limit. */
  maxAwardsPerPerson(guildID: string): number | null {
    const n = wholeNumber(this.readID(`${guildID}-max-awards.txt`) ?? undefined);
    return n !== null && n > 0 ? n : null;
  }
  /** Null or zero (no limit) deletes the file. */
  saveMaxAwardsPerPerson(guildID: string, limit: number | null) {
    this.saveID(`${guildID}-max-awards.txt`, limit && limit > 0 ? String(limit) : null);
  }

  /** When this server's rare awards show their share of the total, e.g. "atLeast 10". Always when nothing's saved. */
  rareShareRule(guildID: string): RareRule {
    const parts = this.readID(`${guildID}-rare-shares.txt`)?.split(' ');
    const mode = parts?.[0] as RareMode | undefined;
    if (!parts || !mode || !(mode in RARE_MODE_TITLES)) return defaultRareRule();
    return { mode, minimum: wholeNumber(parts[1]) ?? DEFAULT_RARE_MINIMUM };
  }
  /** The default rule deletes the file. */
  saveRareShareRule(guildID: string, rule: RareRule) {
    const isDefault = rule.mode === 'always' && rule.minimum === DEFAULT_RARE_MINIMUM;
    this.saveID(`${guildID}-rare-shares.txt`, isDefault ? null : `${rule.mode} ${rule.minimum}`);
  }

  /** This server's scoring mode, saved as e.g. "both 100 cap", plus the spotlight threshold when it's on. */
  scoringSettings(guildID: string): ScoringSettings {
    try {
      return parseScoring(fs.readFileSync(this.file(`${guildID}-scoring.txt`), 'utf8'));
    } catch {
      return parseScoring(null);
    }
  }
  /** The defaults delete the file. */
  saveScoringSettings(guildID: string, settings: ScoringSettings) {
    const text = serializeScoring(settings);
    if (text === null) this.remove(`${guildID}-scoring.txt`);
    else this.writeAtomic(this.file(`${guildID}-scoring.txt`), text);
  }

  /** The fewest messages for the per-message boards in the CSV, from the Mac app's scoring file. */
  minMessages(guildID: string): number {
    try {
      const parts = fs.readFileSync(this.file(`${guildID}-scoring.txt`), 'utf8').trim().split(/\s+/);
      const n = Number(parts[1]);
      return Number.isInteger(n) && n > 0 ? n : DEFAULT_MIN_MESSAGES;
    } catch {
      return DEFAULT_MIN_MESSAGES;
    }
  }
}
