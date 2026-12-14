// Ported from ShowMusicTests.swift, MusicDirectorTests.swift, and MusicLibraryTests.swift.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import {
  type MusicSection, type MusicSettings, MUSIC_EXTENSIONS, MUSIC_SECTIONS, MUSIC_SECTION_TITLES, clamp, crossfade,
  defaultMusicSettings, sectionFor, sectionVolume, volume,
} from '../src/core/showMusic';
import { MusicLibrary, NotAudioError } from '../src/core/musicLibrary';
import { MusicDirector, type MusicTrack } from '../src/core/musicDirector';
import { AwardShow } from '../src/core/awardShow';
import { ShowSession } from '../src/core/showSession';
import type { ArchivedUser, Category, Haiku, Leaderboard } from '../src/core/types';

// MARK: Show fixtures (AwardShowTests / ShowSessionTests helpers)

function board(id: string, values: [string, number][], category: Category = 'Activity'): Leaderboard {
  return {
    id, title: id, blurb: '', category,
    entries: values.map(([who, value]) => ({ id: who, label: who[0].toUpperCase() + who.slice(1), value, people: [who] })),
  };
}

function pairBoard(id: string, values: [string[], number][]): Leaderboard {
  return {
    id, title: id, blurb: '', category: 'Pairs',
    entries: values.map(([people, value]) => ({
      id: people.join('+'), label: people.map((p) => p[0].toUpperCase() + p.slice(1)).join(' & '), value, people,
    })),
  };
}

function users(): Record<string, ArchivedUser> {
  const out: Record<string, ArchivedUser> = {};
  for (const name of ['alice', 'bob', 'carl', 'dana', 'eve', 'fred', 'gina', 'host']) {
    out[name] = { id: name, displayName: name[0].toUpperCase() + name.slice(1), isBot: false };
  }
  out.robo = { id: 'robo', displayName: 'Robo', isBot: true };
  return out;
}

function mostsBoard(stat: string, title: string, values: [string, number][]): Leaderboard {
  return { id: stat, title, blurb: '', category: 'Server Mosts', entries: values.map(([id, value]) => ({ id, label: id, value, people: [] })) };
}

const twoMosts = () => [
  mostsBoard('busiestDay', 'Busiest day', [['2026-03-03', 900], ['2026-07-04', 800]]),
  mostsBoard('topWords', 'Top words', [['pizza', 50]]),
];

function gameShow(mosts: Leaderboard[] = []): AwardShow {
  return new AwardShow({
    boards: [
      board('messages', [['alice', 50], ['bob', 30], ['robo', 10]]),
      board('weekend', [['bob', 7], ['carl', 7], ['alice', 2]]),
      board('averageLength', [['alice', 40], ['bob', 3], ['carl', 3], ['dana', 0]]),
      pairBoard('duos', [[['alice', 'bob'], 12], [['carl', 'dana'], 4]]),
    ],
    afterHoursBoards: [], users: users(), hidden: new Set(), hostID: 'host', serverMosts: mosts,
  });
}

const haiku = (id: string): Haiku => ({ messageID: id, lines: ['a', 'b', 'c'], author: 'Alice', authorID: 'alice', channel: '#general', date: Date.now() });
const session = (haikus: Haiku[] = []) => new ShowSession(gameShow(), haikus);
const mostsSession = () => new ShowSession(gameShow(twoMosts()), []);

/** VotingRoundTests' ShowSession extension. */
function selectAndOpenVoting(s: ShowSession, awardID: string): boolean {
  if (!s.select(awardID)) return false;
  s.setGuessMode('winner');
  s.openVoting();
  return true;
}

function votedSession(haikus: Haiku[] = []): ShowSession {
  const s = session(haikus);
  selectAndOpenVoting(s, 'yapper');
  s.enterPrediction('bob', 'alice');
  s.reveal();
  s.backToGrid();
  return s;
}

// MARK: ShowMusicTests — which section plays

test('startingSoonPlaysTheStandBySong', () => {
  assert.equal(sectionFor(null, false), 'standBy');
  assert.equal(sectionFor(null, true), 'standBy');
});

test('theGridPlaysTheSelectionBoardSong', () => {
  assert.equal(sectionFor(session(), false), 'grid');
});

test('anAwardBeforeVotingOpensKeepsTheGridSong', () => {
  const s = session();
  s.select('yapper');
  assert.equal(sectionFor(s, false), 'grid');
});

test('openVotingPlaysTheVotingSong', () => {
  const s = session();
  selectAndOpenVoting(s, 'yapper');
  assert.equal(sectionFor(s, false), 'voting');
});

test('theRevealSongPlaysFromTheRevealThroughTheWinnerAndTheChart', () => {
  const s = session();
  selectAndOpenVoting(s, 'yapper');
  s.reveal();
  assert.equal(sectionFor(s, false), 'reveal');
  s.showChart();
  assert.equal(sectionFor(s, false), 'reveal');
  s.backToGrid();
  assert.equal(sectionFor(s, false), 'grid');
});

test('aServerMostsTileIsRevealedSoItPlaysTheRevealSong', () => {
  const s = mostsSession();
  s.select('mosts-busiestDay');
  assert.equal(sectionFor(s, false), 'reveal');
});

test('theFinalePlaysItsOwnSongThroughTheHaikusAndTheScoreboard', () => {
  const s = votedSession([haiku('h1')]);
  s.toggleHaiku('h1');
  s.startFinale();
  assert.deepEqual(s.screen, { kind: 'haiku', index: 0 });
  assert.equal(sectionFor(s, false), 'finale');
  s.advance();
  assert.deepEqual(s.screen, { kind: 'scoreboard' });
  assert.equal(sectionFor(s, false), 'finale');
});

test('theWrapScreenPlaysTheFinaleSong', () => {
  const s = session();
  s.startFinale();
  assert.ok(s.isWrapScreen);
  assert.equal(sectionFor(s, false), 'finale');
});

test('standingByOverridesWhateverIsOnStage', () => {
  const s = session();
  selectAndOpenVoting(s, 'yapper');
  assert.equal(sectionFor(s, true), 'standBy');
});

// MARK: ShowMusicTests — crossfades and volume

test('songsCrossfadeQuicklyAndTheRevealEvenQuicker', () => {
  assert.equal(crossfade('grid', 'voting'), 1.5);
  assert.equal(crossfade('reveal', 'grid'), 1.5);
  assert.equal(crossfade(null, 'standBy'), 1.5);
  assert.equal(crossfade('grid', null), 1.5);
  assert.equal(crossfade('voting', 'reveal'), 0.3);
  assert.equal(crossfade('grid', 'reveal'), 0.3);
});

test('volumeIsMasterTimesSectionAndZeroWhenMuted', () => {
  // Swift compares Float 0.5 * 0.8 == 0.4, which holds in Float; in doubles it's 0.4 too.
  assert.equal(volume(0.5, 0.8, false), 0.4);
  assert.equal(volume(1, 1, true), 0);
  assert.equal(volume(2, 1, false), 1);
  assert.equal(volume(-1, 1, false), 0);
});

test('everySectionHasAHostFacingTitle', () => {
  assert.deepEqual(MUSIC_SECTIONS.map((s) => MUSIC_SECTION_TITLES[s]), ['Selection board', 'Voting', 'Award reveal', 'Finale', 'Stand by']);
});

// MARK: MusicDirectorTests

/** A stand-in for an audio player: records what the director asked of it. */
class FakeTrack implements MusicTrack {
  isPlaying = false;
  volume = 1;
  lastFade: number | undefined;
  rewinds = 0;
  constructor(readonly url: string) {}
  play() { this.isPlaying = true; }
  pause() { this.isPlaying = false; }
  rewind() { this.rewinds += 1; }
  fade(volume: number, seconds: number) {
    this.volume = volume;
    this.lastFade = seconds;
  }
}

function tempRoot(name: string) { return fs.mkdtempSync(path.join(os.tmpdir(), `${name}-`)); }

class DirectorFixture {
  readonly root = tempRoot('MusicDirectorTests');
  readonly tracks: FakeTrack[] = [];
  scheduled: (() => void)[] = [];
  get library() { return new MusicLibrary(path.join(this.root, 'Music')); }

  /** A director with a song for each of `sections`, master 1, every section at full volume. */
  director(sections: MusicSection[] = MUSIC_SECTIONS): MusicDirector {
    let settings: MusicSettings = { ...defaultMusicSettings(), masterVolume: 1 };
    const folder = path.join(this.root, 'Downloads');
    fs.mkdirSync(folder, { recursive: true });
    for (const section of sections) {
      const url = path.join(folder, `${MUSIC_SECTION_TITLES[section]}.mp3`);
      fs.writeFileSync(url, 'audio');
      settings = this.library.importSong(url, section, settings);
    }
    return this.reopened();
  }

  /** A director reading whatever is saved in the library, as after a relaunch. */
  reopened(): MusicDirector {
    return new MusicDirector(this.library,
      (url) => { const track = new FakeTrack(url); this.tracks.push(track); return track; },
      (_seconds, work) => { this.scheduled.push(work); });
  }

  runScheduled() {
    const work = this.scheduled;
    this.scheduled = [];
    work.forEach((w) => w());
  }

  track(director: MusicDirector, section: MusicSection): FakeTrack {
    const title = director.settings.tracks[section]?.fileName;
    assert.ok(title, `no song for ${section}`);
    const track = [...this.tracks].reverse().find((t) => path.basename(t.url) === title);
    assert.ok(track, `no track made for ${section}`);
    return track;
  }
}

test('enteringASectionFadesItsSongIn', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  assert.ok(grid.isPlaying);
  assert.equal(grid.volume, 1);
  assert.equal(grid.lastFade, 1.5);
  assert.equal(director.section, 'grid');
});

test('switchingCrossfadesAndPausesTheOldSongOnceItsFadedOut', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  director.enter('voting');
  const grid = f.track(director, 'grid'), voting = f.track(director, 'voting');
  assert.equal(grid.volume, 0);
  assert.equal(grid.lastFade, 1.5);
  assert.ok(grid.isPlaying);
  assert.ok(voting.isPlaying);
  assert.equal(voting.volume, 1);
  f.runScheduled();
  assert.ok(!grid.isPlaying);
  assert.ok(voting.isPlaying);
});

test('comingBackBeforeTheFadeEndsKeepsTheSongPlaying', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  director.enter('voting');
  director.enter('grid');
  f.runScheduled();
  const grid = f.track(director, 'grid');
  assert.ok(grid.isPlaying);
  assert.equal(grid.volume, 1);
  assert.equal(f.tracks.length, 2);
});

test('theRevealFadesInQuicklyAndStartsFromTheTopEveryTime', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('voting');
  director.enter('reveal');
  const reveal = f.track(director, 'reveal');
  assert.equal(reveal.lastFade, 0.3);
  assert.equal(f.track(director, 'voting').lastFade, 0.3);
  assert.equal(reveal.rewinds, 1);
  director.enter('grid');
  director.enter('reveal');
  assert.equal(reveal.rewinds, 2);
});

test('gridAndVotingPickUpWhereTheyLeftOff', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  director.enter('voting');
  director.enter('grid');
  assert.equal(f.track(director, 'grid').rewinds, 0);
});

test('aSectionWithNoSongIsSilence', () => {
  const f = new DirectorFixture();
  const director = f.director(['grid']);
  director.enter('grid');
  director.enter('voting');
  f.runScheduled();
  assert.ok(!f.track(director, 'grid').isPlaying);
  assert.equal(director.nowPlaying, 'Voting: no song');
  director.enter(null);
  assert.equal(director.nowPlaying, 'No music');
});

test('enteringTheSameSectionAgainChangesNothing', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('reveal');
  director.enter('reveal');
  assert.equal(f.track(director, 'reveal').rewinds, 1);
});

test('volumeIsMasterTimesSectionAndAppliesRightAway', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  director.setMasterVolume(0.5);
  assert.equal(grid.volume, 0.5);
  director.setVolume(0.5, 'grid');
  assert.equal(grid.volume, 0.25);
  director.setVolume(0.1, 'voting');
  assert.equal(grid.volume, 0.25);
});

test('muteSilencesTheSongAndUnmuteBringsItBack', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  director.toggleMute();
  assert.ok(director.settings.muted);
  assert.equal(grid.volume, 0);
  assert.equal(director.nowPlaying, 'Muted · Selection board: Selection board');
  director.toggleMute();
  assert.equal(grid.volume, 1);
});

test('volumesAndMuteAreSaved', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.setMasterVolume(0.3);
  director.setVolume(0.6, 'reveal');
  director.toggleMute();
  const reloaded = f.reopened();
  assert.equal(reloaded.settings.masterVolume, 0.3);
  assert.equal(sectionVolume(reloaded.settings, 'reveal'), 0.6);
  assert.ok(reloaded.settings.muted);
});

test('skipFadesTheSongOutUntilTheNextSection', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  director.skip();
  assert.equal(grid.volume, 0);
  f.runScheduled();
  assert.ok(!grid.isPlaying);
  assert.ok(director.isSkipped);
  assert.equal(director.nowPlaying, 'Selection board: skipped');
  director.enter('voting');
  assert.ok(!director.isSkipped);
  assert.ok(f.track(director, 'voting').isPlaying);
});

test('restartPlaysTheSongFromTheTopEvenAfterASkip', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  director.restart();
  assert.equal(grid.rewinds, 1);
  director.skip();
  f.runScheduled();
  director.restart();
  assert.ok(!director.isSkipped);
  assert.ok(grid.isPlaying);
  assert.equal(grid.rewinds, 2);
  assert.equal(grid.volume, 1);
});

test('pickingASongForThePlayingSectionSwapsItIn', () => {
  const f = new DirectorFixture();
  const director = f.director([]);
  director.enter('grid');
  assert.equal(f.tracks.length, 0);
  const url = path.join(f.root, 'Downloads', 'New Board.m4a');
  fs.writeFileSync(url, 'audio');
  director.importSong(url, 'grid');
  const grid = f.track(director, 'grid');
  assert.ok(grid.isPlaying);
  assert.equal(director.nowPlaying, 'Selection board: New Board');
  assert.equal(f.reopened().settings.tracks.grid?.title, 'New Board');
});

test('clearingThePlayingSectionsSongFadesItOut', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.enter('grid');
  const grid = f.track(director, 'grid');
  director.clear('grid');
  f.runScheduled();
  assert.ok(!grid.isPlaying);
  assert.equal(director.settings.tracks.grid, undefined);
});

test('previewPlaysASectionsSongAtItsVolumeEvenWhileMuted', () => {
  const f = new DirectorFixture();
  const director = f.director();
  director.setVolume(0.4, 'voting');
  director.toggleMute();
  director.preview('voting');
  const preview = f.tracks[f.tracks.length - 1];
  assert.ok(preview);
  assert.ok(preview.isPlaying);
  assert.equal(preview.volume, 0.4);
  assert.equal(director.previewing, 'voting');
  director.preview('reveal');
  assert.ok(!preview.isPlaying);
  director.stopPreview();
  assert.equal(f.tracks[f.tracks.length - 1]?.isPlaying, false);
  assert.equal(director.previewing, null);
});

// MARK: MusicLibraryTests

class LibraryFixture {
  readonly root = tempRoot('MusicLibraryTests');
  get library() { return new MusicLibrary(path.join(this.root, 'Music')); }

  /** A fake song somewhere outside the library. */
  song(name: string, contents = 'audio'): string {
    const folder = path.join(this.root, 'Downloads');
    fs.mkdirSync(folder, { recursive: true });
    const url = path.join(folder, name);
    fs.writeFileSync(url, contents);
    return url;
  }
}

test('nothingSavedMeansNoSongsFullSectionVolumesAndUnmuted', () => {
  const settings = new LibraryFixture().library.load();
  assert.deepEqual(settings.tracks, {});
  assert.equal(sectionVolume(settings, 'reveal'), 1);
  assert.equal(settings.masterVolume, 0.8);
  assert.ok(!settings.muted);
});

test('importingCopiesTheSongInSoItKeepsWorkingWhenTheOriginalMoves', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  const original = f.song('Fanfare Theme.mp3', 'trumpets');
  settings = library.importSong(original, 'reveal', settings);
  fs.rmSync(original);

  const track = settings.tracks.reveal;
  assert.ok(track);
  assert.equal(track.title, 'Fanfare Theme');
  const copy = library.url(track);
  assert.equal(path.resolve(path.dirname(copy)), path.resolve(library.directory));
  assert.equal(path.extname(copy), '.mp3');
  assert.equal(fs.readFileSync(copy, 'utf8'), 'trumpets');
});

test('settingsAreSavedAndReadBack', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  settings = library.importSong(f.song('Board.m4a'), 'grid', settings);
  settings = { ...settings, sectionVolumes: { ...settings.sectionVolumes, grid: clamp(0.25) }, masterVolume: 0.6, muted: true };
  library.save(settings);

  const loaded = library.load();
  assert.deepEqual(loaded, settings);
  assert.equal(loaded.tracks.grid?.title, 'Board');
  assert.equal(sectionVolume(loaded, 'grid'), 0.25);
});

test('replacingASongDeletesTheOldCopy', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  settings = library.importSong(f.song('One.wav'), 'voting', settings);
  assert.ok(settings.tracks.voting);
  const first = library.url(settings.tracks.voting);
  settings = library.importSong(f.song('Two.aiff'), 'voting', settings);

  assert.ok(!fs.existsSync(first));
  assert.equal(settings.tracks.voting?.title, 'Two');
  assert.equal(library.load().tracks.voting?.title, 'Two');
});

test('clearingDeletesTheCopyAndForgetsTheSong', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  settings = library.importSong(f.song('Hold Music.mp3'), 'standBy', settings);
  assert.ok(settings.tracks.standBy);
  const copy = library.url(settings.tracks.standBy);
  settings = library.clear('standBy', settings);

  assert.ok(!fs.existsSync(copy));
  assert.equal(settings.tracks.standBy, undefined);
  assert.equal(library.load().tracks.standBy, undefined);
});

test('onlyAudioFilesCanBeImported', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  assert.throws(() => { settings = library.importSong(f.song('notes.txt'), 'grid', settings); }, NotAudioError);
  assert.deepEqual(settings.tracks, {});
  assert.deepEqual(MUSIC_EXTENSIONS, ['mp3', 'm4a', 'wav', 'aiff', 'aif']);
});

test('sectionVolumesStayBetweenZeroAndOne', () => {
  // Swift's MusicSettings.setVolume clamps; the TS settings are plain data, so the clamp is applied the way the
  // director's setVolume does it.
  const settings = defaultMusicSettings();
  settings.sectionVolumes.grid = clamp(1.4);
  settings.sectionVolumes.voting = clamp(-0.2);
  assert.equal(sectionVolume(settings, 'grid'), 1);
  assert.equal(sectionVolume(settings, 'voting'), 0);
});

test('theFinaleSongAndVolumeAreSavedAndReadBack', () => {
  const f = new LibraryFixture();
  const library = f.library;
  let settings = library.load();
  settings = library.importSong(f.song('Curtain Call.mp3'), 'finale', settings);
  settings = { ...settings, sectionVolumes: { ...settings.sectionVolumes, finale: 0.4 } };
  library.save(settings);

  const loaded = library.load();
  assert.equal(loaded.tracks.finale?.title, 'Curtain Call');
  assert.equal(sectionVolume(loaded, 'finale'), 0.4);
});

test('aMusicFileFromBeforeTheFinaleSectionStillLoads', () => {
  const f = new LibraryFixture();
  const library = f.library;
  const old = '{"tracks":["grid",{"fileName":"grid-1.mp3","title":"Board"}],"sectionVolumes":["grid",0.5],"masterVolume":0.7,"muted":false}';
  fs.mkdirSync(library.directory, { recursive: true });
  fs.writeFileSync(path.join(library.directory, 'music.json'), old);

  const loaded = library.load();
  assert.equal(loaded.tracks.grid?.title, 'Board');
  assert.equal(sectionVolume(loaded, 'grid'), 0.5);
  assert.equal(loaded.masterVolume, 0.7);
  assert.equal(loaded.tracks.finale, undefined);
  assert.equal(sectionVolume(loaded, 'finale'), 1);
});
