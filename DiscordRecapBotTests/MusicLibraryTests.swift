import Foundation
import Testing
@testable import DiscordRecapBot

/// Picked songs are copied into the app's own Music folder, and the music settings are saved beside them.
struct MusicLibraryTests {

    let root = FileManager.default.temporaryDirectory.appending(path: "MusicLibraryTests-\(UUID().uuidString)")
    var library: MusicLibrary { MusicLibrary(directory: root.appending(path: "Music")) }

    /// A fake song somewhere outside the library.
    func song(_ name: String, contents: String = "audio") throws -> URL {
        let folder = root.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @Test func nothingSavedMeansNoSongsFullSectionVolumesAndUnmuted() {
        let settings = library.load()
        #expect(settings.tracks.isEmpty)
        #expect(settings.volume(for: .reveal) == 1)
        #expect(settings.masterVolume == 0.8)
        #expect(!settings.muted)
    }

    @Test func importingCopiesTheSongInSoItKeepsWorkingWhenTheOriginalMoves() throws {
        var settings = library.load()
        let original = try song("Fanfare Theme.mp3", contents: "trumpets")
        try library.importSong(from: original, for: .reveal, into: &settings)
        try FileManager.default.removeItem(at: original)

        let track = try #require(settings.tracks[.reveal])
        #expect(track.title == "Fanfare Theme")
        let copy = library.url(of: track)
        #expect(copy.deletingLastPathComponent().standardizedFileURL.path == library.directory.standardizedFileURL.path)
        #expect(copy.pathExtension == "mp3")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "trumpets")
    }

    @Test func settingsAreSavedAndReadBack() throws {
        var settings = library.load()
        try library.importSong(from: try song("Board.m4a"), for: .grid, into: &settings)
        settings.setVolume(0.25, for: .grid)
        settings.masterVolume = 0.6
        settings.muted = true
        try library.save(settings)

        let loaded = library.load()
        #expect(loaded == settings)
        #expect(loaded.tracks[.grid]?.title == "Board")
        #expect(loaded.volume(for: .grid) == 0.25)
    }

    @Test func replacingASongDeletesTheOldCopy() throws {
        var settings = library.load()
        try library.importSong(from: try song("One.wav"), for: .voting, into: &settings)
        let first = library.url(of: try #require(settings.tracks[.voting]))
        try library.importSong(from: try song("Two.aiff"), for: .voting, into: &settings)

        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(settings.tracks[.voting]?.title == "Two")
        #expect(library.load().tracks[.voting]?.title == "Two")
    }

    @Test func clearingDeletesTheCopyAndForgetsTheSong() throws {
        var settings = library.load()
        try library.importSong(from: try song("Hold Music.mp3"), for: .standBy, into: &settings)
        let copy = library.url(of: try #require(settings.tracks[.standBy]))
        try library.clear(.standBy, in: &settings)

        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(settings.tracks[.standBy] == nil)
        #expect(library.load().tracks[.standBy] == nil)
    }

    @Test func onlyAudioFilesCanBeImported() throws {
        var settings = library.load()
        #expect(throws: MusicLibrary.ImportError.notAudio) {
            try library.importSong(from: try song("notes.txt"), for: .grid, into: &settings)
        }
        #expect(settings.tracks.isEmpty)
        #expect(MusicLibrary.extensions == ["mp3", "m4a", "wav", "aiff", "aif"])
    }

    @Test func sectionVolumesStayBetweenZeroAndOne() {
        var settings = MusicSettings()
        settings.setVolume(1.4, for: .grid)
        settings.setVolume(-0.2, for: .voting)
        #expect(settings.volume(for: .grid) == 1)
        #expect(settings.volume(for: .voting) == 0)
    }
}
