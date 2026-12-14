// The show's music director for the main window, with songs played by <audio> elements. Like the Mac app there's one
// director for every server's show; the songs follow the open stage. It runs here rather than in the stage window so
// the host page's controls and Settings previews work with or without a stage open.
import { useEffect, useState } from 'react';
import { MusicDirector, type MusicTrack } from '../core/musicDirector';
import type { MusicStore } from '../core/musicLibrary';
import type { MusicSection, MusicSettings, MusicTrackInfo } from '../core/showMusic';
import { api } from './shared';

/** A song that loops, with volume fades done by hand: <audio> has no fade of its own. */
class AudioTrack implements MusicTrack {
  private audio: HTMLAudioElement;
  private fading: number | null = null;

  constructor(url: string) {
    this.audio = new Audio(url);
    this.audio.loop = true;
    this.audio.volume = 0;
    this.audio.preload = 'auto';
  }

  get isPlaying() { return !this.audio.paused; }
  play() { this.audio.play().catch(() => { /* a file that won't play is silence */ }); }
  pause() { this.audio.pause(); }
  rewind() { this.audio.currentTime = 0; }

  fade(volume: number, seconds: number) {
    if (this.fading !== null) clearInterval(this.fading);
    this.fading = null;
    const from = this.audio.volume;
    if (seconds <= 0) { this.audio.volume = volume; return; }
    const start = performance.now();
    this.fading = window.setInterval(() => {
      const t = Math.min(1, (performance.now() - start) / (seconds * 1000));
      this.audio.volume = Math.min(1, Math.max(0, from + (volume - from) * t));
      if (t >= 1 && this.fading !== null) { clearInterval(this.fading); this.fading = null; }
    }, 30);
  }
}

/** The Music folder, reached through the main process. */
const store: MusicStore = {
  load: () => api.music.load() as MusicSettings,
  save: (settings) => {
    const error = api.music.save(settings);
    if (error) throw new Error(error);
  },
  url: (track: MusicTrackInfo) => `recap-music://song/${encodeURIComponent(track.fileName)}`,
  importSong: (source, section, settings) => unwrap(api.music.importSong(source, section, settings)),
  clear: (section, settings) => unwrap(api.music.clear(section, settings)),
};

function unwrap(result: { settings?: MusicSettings; error?: string }): MusicSettings {
  if (result.error || !result.settings) throw new Error(result.error ?? 'Unknown error');
  return result.settings;
}

export const music = new MusicDirector(store, (url) => new AudioTrack(url));

const listeners = new Set<() => void>();

/** Runs a change on the director and redraws whatever shows its state. */
export function changeMusic<T>(change: (m: MusicDirector) => T): T {
  const result = change(music);
  for (const listener of listeners) listener();
  return result;
}

/** Redraws the component when the music changes. */
export function useMusic(): MusicDirector {
  const [, setVersion] = useState(0);
  useEffect(() => {
    const listener = () => setVersion((v) => v + 1);
    listeners.add(listener);
    return () => { listeners.delete(listener); };
  }, []);
  return music;
}

/** M on the stage. */
api.music.onToggleMute(() => changeMusic((m) => m.toggleMute()));

/** Follows the stage: its section's song while it's open, nothing once it closes. */
export function followStage(section: MusicSection | null) {
  if (section !== music.section) changeMusic((m) => m.enter(section));
}
