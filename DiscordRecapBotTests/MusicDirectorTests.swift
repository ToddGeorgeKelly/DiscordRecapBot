import Foundation
import Testing
@testable import DiscordRecapBot

/// A stand-in for an audio player: records what the director asked of it.
@MainActor
final class FakeTrack: MusicTrack {
    let url: URL
    private(set) var isPlaying = false
    private(set) var volume: Float = 1
    private(set) var lastFade: TimeInterval?
    private(set) var rewinds = 0

    init(url: URL) { self.url = url }

    func play() { isPlaying = true }
    func pause() { isPlaying = false }
    func rewind() { rewinds += 1 }
    func fade(to volume: Float, over seconds: TimeInterval) {
        self.volume = volume
        lastFade = seconds
    }
}

/// Crossfading between section songs, skip and restart, and the host's volume controls.
@MainActor
struct MusicDirectorTests {

    let root = FileManager.default.temporaryDirectory.appending(path: "MusicDirectorTests-\(UUID().uuidString)")
    var library: MusicLibrary { MusicLibrary(directory: root.appending(path: "Music")) }

    /// Every track the director made, newest last.
    final class Made {
        var tracks: [FakeTrack] = []
        var scheduled: [@MainActor () -> Void] = []
    }
    let made = Made()

    /// A director with a song for each of `sections`, master 1, every section at full volume.
    func director(songs sections: [ShowMusic.Section] = ShowMusic.Section.allCases) throws -> MusicDirector {
        var settings = MusicSettings()
        settings.masterVolume = 1
        let folder = root.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for section in sections {
            let url = folder.appending(path: "\(section.title).mp3")
            try Data("audio".utf8).write(to: url)
            try library.importSong(from: url, for: section, into: &settings)
        }
        return reopened()
    }

    /// A director reading whatever is saved in the library, as after a relaunch.
    func reopened() -> MusicDirector {
        let made = made
        return MusicDirector(library: library,
                             makeTrack: { url in let track = FakeTrack(url: url); made.tracks.append(track); return track },
                             schedule: { _, work in made.scheduled.append(work) })
    }

    func runScheduled() {
        let work = made.scheduled
        made.scheduled = []
        work.forEach { $0() }
    }

    func track(_ director: MusicDirector, _ section: ShowMusic.Section) throws -> FakeTrack {
        let title = try #require(director.settings.tracks[section]?.fileName)
        return try #require(made.tracks.last { $0.url.lastPathComponent == title })
    }

    // MARK: Switching sections

    @Test func enteringASectionFadesItsSongIn() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        #expect(grid.isPlaying)
        #expect(grid.volume == 1)
        #expect(grid.lastFade == 1.5)
        #expect(director.section == .grid)
    }

    @Test func switchingCrossfadesAndPausesTheOldSongOnceItsFadedOut() throws {
        let director = try director()
        director.enter(.grid)
        director.enter(.voting)
        let grid = try track(director, .grid), voting = try track(director, .voting)
        #expect(grid.volume == 0)
        #expect(grid.lastFade == 1.5)
        #expect(grid.isPlaying)
        #expect(voting.isPlaying)
        #expect(voting.volume == 1)
        runScheduled()
        #expect(!grid.isPlaying)
        #expect(voting.isPlaying)
    }

    @Test func comingBackBeforeTheFadeEndsKeepsTheSongPlaying() throws {
        let director = try director()
        director.enter(.grid)
        director.enter(.voting)
        director.enter(.grid)
        runScheduled()
        let grid = try track(director, .grid)
        #expect(grid.isPlaying)
        #expect(grid.volume == 1)
        #expect(made.tracks.count == 2)
    }

    @Test func theRevealFadesInQuicklyAndStartsFromTheTopEveryTime() throws {
        let director = try director()
        director.enter(.voting)
        director.enter(.reveal)
        let reveal = try track(director, .reveal)
        #expect(reveal.lastFade == 0.3)
        #expect(try track(director, .voting).lastFade == 0.3)
        #expect(reveal.rewinds == 1)
        director.enter(.grid)
        director.enter(.reveal)
        #expect(reveal.rewinds == 2)
    }

    @Test func gridAndVotingPickUpWhereTheyLeftOff() throws {
        let director = try director()
        director.enter(.grid)
        director.enter(.voting)
        director.enter(.grid)
        #expect(try track(director, .grid).rewinds == 0)
    }

    @Test func aSectionWithNoSongIsSilence() throws {
        let director = try director(songs: [.grid])
        director.enter(.grid)
        director.enter(.voting)
        runScheduled()
        #expect(!(try track(director, .grid).isPlaying))
        #expect(director.nowPlaying == "Voting: no song")
        director.enter(nil)
        #expect(director.nowPlaying == "No music")
    }

    @Test func enteringTheSameSectionAgainChangesNothing() throws {
        let director = try director()
        director.enter(.reveal)
        director.enter(.reveal)
        #expect(try track(director, .reveal).rewinds == 1)
    }

    // MARK: Volume

    @Test func volumeIsMasterTimesSectionAndAppliesRightAway() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        director.setMasterVolume(0.5)
        #expect(grid.volume == 0.5)
        director.setVolume(0.5, for: .grid)
        #expect(grid.volume == 0.25)
        director.setVolume(0.1, for: .voting)
        #expect(grid.volume == 0.25)
    }

    @Test func muteSilencesTheSongAndUnmuteBringsItBack() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        director.toggleMute()
        #expect(director.settings.muted)
        #expect(grid.volume == 0)
        #expect(director.nowPlaying == "Muted · Selection board: Selection board")
        director.toggleMute()
        #expect(grid.volume == 1)
    }

    @Test func volumesAndMuteAreSaved() throws {
        let director = try director()
        director.setMasterVolume(0.3)
        director.setVolume(0.6, for: .reveal)
        director.toggleMute()
        let reloaded = reopened()
        #expect(reloaded.settings.masterVolume == 0.3)
        #expect(reloaded.settings.volume(for: .reveal) == 0.6)
        #expect(reloaded.settings.muted)
    }

    // MARK: Skip and restart

    @Test func skipFadesTheSongOutUntilTheNextSection() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        director.skip()
        #expect(grid.volume == 0)
        runScheduled()
        #expect(!grid.isPlaying)
        #expect(director.isSkipped)
        #expect(director.nowPlaying == "Selection board: skipped")
        director.enter(.voting)
        #expect(!director.isSkipped)
        #expect(try track(director, .voting).isPlaying)
    }

    @Test func restartPlaysTheSongFromTheTopEvenAfterASkip() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        director.restart()
        #expect(grid.rewinds == 1)
        director.skip()
        runScheduled()
        director.restart()
        #expect(!director.isSkipped)
        #expect(grid.isPlaying)
        #expect(grid.rewinds == 2)
        #expect(grid.volume == 1)
    }

    // MARK: Picking songs

    @Test func pickingASongForThePlayingSectionSwapsItIn() throws {
        let director = try director(songs: [])
        director.enter(.grid)
        #expect(made.tracks.isEmpty)
        let url = root.appending(path: "Downloads/New Board.m4a")
        try Data("audio".utf8).write(to: url)
        try director.importSong(from: url, for: .grid)
        let grid = try track(director, .grid)
        #expect(grid.isPlaying)
        #expect(director.nowPlaying == "Selection board: New Board")
        #expect(reopened().settings.tracks[.grid]?.title == "New Board")
    }

    @Test func clearingThePlayingSectionsSongFadesItOut() throws {
        let director = try director()
        director.enter(.grid)
        let grid = try track(director, .grid)
        director.clear(.grid)
        runScheduled()
        #expect(!grid.isPlaying)
        #expect(director.settings.tracks[.grid] == nil)
    }

    // MARK: Preview

    @Test func previewPlaysASectionsSongAtItsVolumeEvenWhileMuted() throws {
        let director = try director()
        director.setVolume(0.4, for: .voting)
        director.toggleMute()
        director.preview(.voting)
        let preview = try #require(made.tracks.last)
        #expect(preview.isPlaying)
        #expect(preview.volume == 0.4)
        #expect(director.previewing == .voting)
        director.preview(.reveal)
        #expect(!preview.isPlaying)
        director.stopPreview()
        #expect(made.tracks.last?.isPlaying == false)
        #expect(director.previewing == nil)
    }
}
