// The show's music rules: which section's song plays for what's on stage, how quickly songs switch, and how loud.
// Ported from ShowMusic.swift, plus the settings half of MusicLibrary.swift.
import type { ShowSession } from './showSession';

/** The five parts of the show that can each have their own song. */
export type MusicSection = 'grid' | 'voting' | 'reveal' | 'finale' | 'standBy';

export const MUSIC_SECTIONS: MusicSection[] = ['grid', 'voting', 'reveal', 'finale', 'standBy'];

export const MUSIC_SECTION_TITLES: Record<MusicSection, string> = {
  /** While the grid is up, and on an award before its voting opens. */
  grid: 'Selection board',
  /** While voting is open on an award. */
  voting: 'Voting',
  /** From the reveal's drumroll through the winner screen and its full chart. */
  reveal: 'Award reveal',
  /** The finale: the haiku slides and the prediction scoreboard. */
  finale: 'Finale',
  /** The host's "Please stand by" screen, over whatever's on stage, and "Starting soon" before the show starts. */
  standBy: 'Stand by',
};

/** The section that plays for the stage. Before the show starts ("Starting soon") it's the Stand by song. */
export function sectionFor(session: ShowSession | null, standingBy: boolean): MusicSection {
  if (standingBy || !session) return 'standBy';
  switch (session.screen.kind) {
    case 'grid': return 'grid';
    case 'haiku': case 'scoreboard': return 'finale';
    case 'award': {
      const state = session.currentTile?.state;
      if (state === 'revealed') return 'reveal';
      if (state === 'predicting' && session.show.isVotingOpen) return 'voting';
      return 'grid';
    }
  }
}

/** Seconds to crossfade from one section's song to the next. Into the reveal it's quick, to land with the drumroll. */
export function crossfade(_from: MusicSection | null, to: MusicSection | null): number {
  return to === 'reveal' ? 0.3 : 1.5;
}

/** How loud a song plays: the master volume times its section's, nothing while muted. Clamped to 0…1. */
export function volume(master: number, section: number, muted: boolean): number {
  return muted ? 0 : clamp(master * section);
}

export const clamp = (v: number) => Math.min(Math.max(v, 0), 1);

// MARK: Settings

/** A song copied into the app's Music folder. */
export interface MusicTrackInfo {
  /** The copy's file name inside the Music folder. */
  fileName: string;
  /** The original file's name without its extension, for the host page. */
  title: string;
}

/** The show music the host picked: a song per section, each section's volume, the master volume, and mute.
 *  App-wide, so every server's show uses the same music. */
export interface MusicSettings {
  tracks: Partial<Record<MusicSection, MusicTrackInfo>>;
  /** Each section's volume, 0…1. A section not listed plays at full volume. */
  sectionVolumes: Partial<Record<MusicSection, number>>;
  masterVolume: number;
  muted: boolean;
}

export const defaultMusicSettings = (): MusicSettings => ({ tracks: {}, sectionVolumes: {}, masterVolume: 0.8, muted: false });

export const sectionVolume = (s: MusicSettings, section: MusicSection) => s.sectionVolumes[section] ?? 1;

/** The Mac app's music.json: Swift writes a dictionary keyed by an enum as a flat [key, value, key, value] array. */
export function encodeMusicSettings(s: MusicSettings): string {
  const pairs = <T>(record: Partial<Record<MusicSection, T>>) =>
    MUSIC_SECTIONS.flatMap((k) => (record[k] === undefined ? [] : [k, record[k]]));
  return JSON.stringify({ tracks: pairs(s.tracks), sectionVolumes: pairs(s.sectionVolumes), masterVolume: s.masterVolume, muted: s.muted });
}

/** Reads music.json in either form (pairs array or object); the defaults for anything missing or unreadable. */
export function decodeMusicSettings(text: string): MusicSettings {
  const s = defaultMusicSettings();
  try {
    const raw = JSON.parse(text);
    const record = <T>(value: unknown, valid: (v: unknown) => v is T): Partial<Record<MusicSection, T>> => {
      const out: Partial<Record<MusicSection, T>> = {};
      const entries: [unknown, unknown][] = Array.isArray(value)
        ? Array.from({ length: Math.floor(value.length / 2) }, (_, i) => [value[2 * i], value[2 * i + 1]])
        : value && typeof value === 'object' ? Object.entries(value) : [];
      for (const [k, v] of entries) if (MUSIC_SECTIONS.includes(k as MusicSection) && valid(v)) out[k as MusicSection] = v;
      return out;
    };
    s.tracks = record(raw.tracks, (v): v is MusicTrackInfo =>
      !!v && typeof (v as MusicTrackInfo).fileName === 'string' && typeof (v as MusicTrackInfo).title === 'string');
    s.sectionVolumes = record(raw.sectionVolumes, (v): v is number => typeof v === 'number');
    if (typeof raw.masterVolume === 'number') s.masterVolume = raw.masterVolume;
    if (typeof raw.muted === 'boolean') s.muted = raw.muted;
  } catch {
    return defaultMusicSettings();
  }
  return s;
}

/** The audio files the host can pick. */
export const MUSIC_EXTENSIONS = ['mp3', 'm4a', 'wav', 'aiff', 'aif'];
