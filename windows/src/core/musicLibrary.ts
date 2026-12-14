// The app's own Music folder: picked songs are copied in, so they keep working when the original moves, and the
// settings are saved beside them as music.json. Ported from MusicLibrary.swift.
import * as fs from 'node:fs';
import * as path from 'node:path';
import { randomUUID } from 'node:crypto';
import {
  type MusicSection, type MusicSettings, type MusicTrackInfo, MUSIC_EXTENSIONS, decodeMusicSettings, defaultMusicSettings,
  encodeMusicSettings,
} from './showMusic';

/** What the music director needs from wherever the songs live: the folder on disk here, or the main process over
 *  IPC for the stage window, which can't touch files. */
export interface MusicStore {
  load(): MusicSettings;
  save(settings: MusicSettings): void;
  /** Where the song can be loaded from. */
  url(track: MusicTrackInfo): string;
  /** Copies a song in for `section` and saves; returns the new settings. Throws `NotAudioError` for other files. */
  importSong(source: string, section: MusicSection, settings: MusicSettings): MusicSettings;
  /** Forgets `section`'s song and saves; returns the new settings. */
  clear(section: MusicSection, settings: MusicSettings): MusicSettings;
}

export class NotAudioError extends Error {
  constructor() { super('Pick an MP3, M4A, WAV, or AIFF file.'); }
}

export class MusicLibrary implements MusicStore {
  constructor(readonly directory: string) {}

  private get settingsPath() { return path.join(this.directory, 'music.json'); }

  /** The song's file path. */
  url(track: MusicTrackInfo): string { return path.join(this.directory, track.fileName); }

  /** The saved settings, or the defaults when nothing's saved or the file can't be read. */
  load(): MusicSettings {
    try {
      return decodeMusicSettings(fs.readFileSync(this.settingsPath, 'utf8'));
    } catch {
      return defaultMusicSettings();
    }
  }

  save(settings: MusicSettings) {
    fs.mkdirSync(this.directory, { recursive: true });
    const temp = `${this.settingsPath}.${process.pid}.tmp`;
    fs.writeFileSync(temp, encodeMusicSettings(settings), 'utf8');
    fs.renameSync(temp, this.settingsPath);
  }

  /** Copies `source` in as `section`'s song, deleting the song it replaces, and saves. Returns the new settings. */
  importSong(source: string, section: MusicSection, settings: MusicSettings): MusicSettings {
    const ext = path.extname(source).slice(1).toLowerCase();
    if (!MUSIC_EXTENSIONS.includes(ext)) throw new NotAudioError();
    fs.mkdirSync(this.directory, { recursive: true });
    const track: MusicTrackInfo = { fileName: `${section}-${randomUUID().toUpperCase()}.${ext}`, title: path.basename(source, path.extname(source)) };
    fs.copyFileSync(source, this.url(track));
    const old = settings.tracks[section];
    if (old) try { fs.unlinkSync(this.url(old)); } catch { /* already gone */ }
    const next: MusicSettings = { ...settings, tracks: { ...settings.tracks, [section]: track } };
    this.save(next);
    return next;
  }

  /** Deletes `section`'s song and saves. That section plays silence. Returns the new settings. */
  clear(section: MusicSection, settings: MusicSettings): MusicSettings {
    const old = settings.tracks[section];
    if (!old) return settings;
    try { fs.unlinkSync(this.url(old)); } catch { /* already gone */ }
    const tracks = { ...settings.tracks };
    delete tracks[section];
    const next: MusicSettings = { ...settings, tracks };
    this.save(next);
    return next;
  }
}
