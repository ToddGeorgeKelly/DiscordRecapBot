// Plays the show's music: the stage's section song, crossfading when the section changes, plus the host's volume,
// mute, skip, restart, and song previews. Settings are saved through the store as they change.
// Ported from MusicDirector.swift. The audio itself is behind `MusicTrack`, so this file has no DOM or file access
// and tests can drive it with fake tracks and a fake clock.
import type { MusicStore } from './musicLibrary';
import {
  type MusicSection, type MusicSettings, MUSIC_SECTION_TITLES, clamp, crossfade, sectionVolume, volume,
} from './showMusic';

/** One loaded song the director can play, pause, rewind, and fade. Songs loop until paused. */
export interface MusicTrack {
  readonly isPlaying: boolean;
  /** Plays from where it left off. */
  play(): void;
  pause(): void;
  /** Back to the start, playing or not. */
  rewind(): void;
  fade(volume: number, seconds: number): void;
}

/** Quick fade for the host's volume and mute changes. */
export const ADJUST_FADE = 0.2;
/** Fade-out when the host skips a song. */
export const SKIP_FADE = 0.5;

export type MakeTrack = (url: string) => MusicTrack | null;
/** Runs `work` after `seconds`. */
export type Schedule = (seconds: number, work: () => void) => void;

export const after: Schedule = (seconds, work) => { setTimeout(work, seconds * 1000); };

export class MusicDirector {
  private _settings: MusicSettings;
  /** The section the stage wants, or null for no music. */
  private _section: MusicSection | null = null;
  /** The host skipped the current song; silence until the next section or Restart. */
  private _isSkipped = false;
  /** The section whose song is playing as a preview in Settings. */
  private _previewing: MusicSection | null = null;

  /** Each section's loaded song, with the file it was loaded from. */
  private loaded = new Map<MusicSection, { fileName: string; track: MusicTrack }>();
  /** The song meant to be heard right now. Anything else still playing is fading out. */
  private active: MusicTrack | null = null;
  private previewTrack: MusicTrack | null = null;

  constructor(private readonly library: MusicStore, private readonly makeTrack: MakeTrack, private readonly schedule: Schedule = after) {
    this._settings = library.load();
  }

  get settings() { return this._settings; }
  get section() { return this._section; }
  get isSkipped() { return this._isSkipped; }
  get previewing() { return this._previewing; }

  // MARK: Sections

  /** Switches to `section`'s song with a crossfade. A section with no song is silence. */
  enter(section: MusicSection | null) {
    if (section === this._section) return;
    const fade = crossfade(this._section, section);
    this._section = section;
    this._isSkipped = false;
    this.fadeOutActive(fade);
    this.startSection(fade, section === 'reveal');
  }

  /** Fades out the song playing now; silence until the section changes or the host restarts it. */
  skip() {
    if (!this.active) return;
    this._isSkipped = true;
    this.fadeOutActive(SKIP_FADE);
  }

  /** Plays the current section's song from the start, even after a skip. */
  restart() {
    const track = this._section && this.track(this._section);
    if (!track) return;
    this._isSkipped = false;
    track.rewind();
    if (this.active !== track) {
      this.active = track;
      track.play();
      track.fade(this.targetVolume, ADJUST_FADE);
    }
  }

  // MARK: Volume

  setMasterVolume(v: number) {
    this._settings = { ...this._settings, masterVolume: clamp(v) };
    this.changed();
  }

  setVolume(v: number, section: MusicSection) {
    this._settings = { ...this._settings, sectionVolumes: { ...this._settings.sectionVolumes, [section]: clamp(v) } };
    this.changed();
  }

  toggleMute() {
    this._settings = { ...this._settings, muted: !this._settings.muted };
    this.changed();
  }

  /** Saves the settings and brings the playing songs to their new volume. */
  private changed() {
    try { this.library.save(this._settings); } catch { /* the next change tries again */ }
    this.active?.fade(this.targetVolume, ADJUST_FADE);
    if (this._previewing) this.previewTrack?.fade(this.previewVolume(this._previewing), ADJUST_FADE);
  }

  private get targetVolume(): number {
    if (!this._section) return 0;
    return volume(this._settings.masterVolume, sectionVolume(this._settings, this._section), this._settings.muted);
  }

  // MARK: Picking songs

  /** Copies a song in for `section`. If that section is on, the new song takes over. */
  importSong(source: string, section: MusicSection) {
    this._settings = this.library.importSong(source, section, this._settings);
    this.songChanged(section);
  }

  /** Forgets `section`'s song. If that section is on, it goes silent. */
  clear(section: MusicSection) {
    try { this._settings = this.library.clear(section, this._settings); } catch { /* keep the old settings */ }
    this.songChanged(section);
  }

  /** Takes settings changed somewhere else (another window picked or cleared a song) and plays the new song if its
   *  section is on. */
  reload(section: MusicSection) {
    this._settings = this.library.load();
    this.songChanged(section);
  }

  private songChanged(section: MusicSection) {
    if (this._previewing === section) this.stopPreview();
    if (section !== this._section) { this.loaded.delete(section); return; }
    this.fadeOutActive(crossfade(section, null));
    this.loaded.delete(section);
    if (!this._isSkipped) this.startSection(crossfade(null, section), true);
  }

  // MARK: Preview

  /** Plays `section`'s song from the start in Settings, at its volume, even while muted. */
  preview(section: MusicSection) {
    this.stopPreview();
    const song = this._settings.tracks[section];
    const player = song && this.makeTrack(this.library.url(song));
    if (!player) return;
    player.fade(this.previewVolume(section), 0);
    player.play();
    this.previewTrack = player;
    this._previewing = section;
  }

  stopPreview() {
    this.previewTrack?.pause();
    this.previewTrack = null;
    this._previewing = null;
  }

  private previewVolume(section: MusicSection) {
    return volume(this._settings.masterVolume, sectionVolume(this._settings, section), false);
  }

  // MARK: Now playing

  /** "Voting: Drumline Groove", "Muted · …", "Voting: skipped", "Voting: no song", or "No music". */
  get nowPlaying(): string {
    if (!this._section) return 'No music';
    const title = MUSIC_SECTION_TITLES[this._section];
    const song = this._settings.tracks[this._section];
    if (!song) return `${title}: no song`;
    if (this._isSkipped) return `${title}: skipped`;
    return (this._settings.muted ? 'Muted · ' : '') + `${title}: ${song.title}`;
  }

  // MARK: Players

  private track(section: MusicSection): MusicTrack | null {
    const song = this._settings.tracks[section];
    if (!song) return null;
    const entry = this.loaded.get(section);
    if (entry && entry.fileName === song.fileName) return entry.track;
    const track = this.makeTrack(this.library.url(song));
    if (!track) return null;
    this.loaded.set(section, { fileName: song.fileName, track });
    return track;
  }

  private startSection(fade: number, fromTheTop: boolean) {
    const track = this._section && this.track(this._section);
    if (!track) return;
    if (fromTheTop) track.rewind();
    if (!track.isPlaying) {
      track.fade(0, 0);
      track.play();
    }
    track.fade(this.targetVolume, fade);
    this.active = track;
  }

  private fadeOutActive(fade: number) {
    const track = this.active;
    if (!track) return;
    this.active = null;
    track.fade(0, fade);
    this.schedule(fade, () => {
      if (this.active !== track) track.pause();
    });
  }
}
