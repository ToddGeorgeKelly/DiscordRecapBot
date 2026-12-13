import Foundation

/// The show music the host picked: a song per section, each section's volume, the master volume, and mute.
/// App-wide, so every server's show uses the same music.
nonisolated struct MusicSettings: Codable, Hashable, Sendable {
    /// A song copied into the app's Music folder.
    struct Track: Codable, Hashable, Sendable {
        /// The copy's file name inside the Music folder.
        var fileName: String
        /// The original file's name without its extension, for the host page.
        var title: String
    }

    var tracks: [ShowMusic.Section: Track] = [:]
    /// Each section's volume, 0…1. A section not listed plays at full volume.
    private(set) var sectionVolumes: [ShowMusic.Section: Float] = [:]
    var masterVolume: Float = 0.8
    var muted = false

    func volume(for section: ShowMusic.Section) -> Float { sectionVolumes[section] ?? 1 }

    mutating func setVolume(_ volume: Float, for section: ShowMusic.Section) {
        sectionVolumes[section] = min(max(volume, 0), 1)
    }
}

/// The app's own Music folder: picked songs are copied in, so they keep working when the original moves,
/// and the settings are saved beside them as `music.json`.
nonisolated struct MusicLibrary: Sendable {
    let directory: URL

    static let standard = MusicLibrary(directory: URL.applicationSupportDirectory.appending(path: "Music"))

    /// The audio files the host can pick.
    static let extensions = ["mp3", "m4a", "wav", "aiff", "aif"]

    enum ImportError: Error, LocalizedError {
        case notAudio
        var errorDescription: String? { "Pick an MP3, M4A, WAV, or AIFF file." }
    }

    private var settingsURL: URL { directory.appending(path: "music.json") }

    func url(of track: MusicSettings.Track) -> URL { directory.appending(path: track.fileName) }

    /// The saved settings, or the defaults when nothing's saved or the file can't be read.
    func load() -> MusicSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(MusicSettings.self, from: data) else { return MusicSettings() }
        return settings
    }

    func save(_ settings: MusicSettings) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: settingsURL, options: .atomic)
    }

    /// Copies `source` in as `section`'s song, deleting the song it replaces, and saves.
    func importSong(from source: URL, for section: ShowMusic.Section, into settings: inout MusicSettings) throws {
        let ext = source.pathExtension.lowercased()
        guard Self.extensions.contains(ext) else { throw ImportError.notAudio }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let track = MusicSettings.Track(fileName: "\(section.rawValue)-\(UUID().uuidString).\(ext)",
                                        title: source.deletingPathExtension().lastPathComponent)
        try FileManager.default.copyItem(at: source, to: url(of: track))
        if let old = settings.tracks[section] { try? FileManager.default.removeItem(at: url(of: old)) }
        settings.tracks[section] = track
        try save(settings)
    }

    /// Deletes `section`'s song and saves. That section plays silence.
    func clear(_ section: ShowMusic.Section, in settings: inout MusicSettings) throws {
        guard let old = settings.tracks.removeValue(forKey: section) else { return }
        try? FileManager.default.removeItem(at: url(of: old))
        try save(settings)
    }
}

/// Which part of the show Settings → Music's file picker is choosing a song for.
/// SwiftUI closes the picker (setting `isPresented` to false) *before* it hands over the file, so the section is
/// kept separately and only forgotten once the file has arrived.
nonisolated struct SongPick: Hashable, Sendable {
    var isPresented = false
    private var section: ShowMusic.Section?

    mutating func choose(_ section: ShowMusic.Section) {
        self.section = section
        isPresented = true
    }

    /// The section the picked file is for, forgetting it.
    mutating func finish() -> ShowMusic.Section? {
        defer { section = nil }
        return section
    }
}
