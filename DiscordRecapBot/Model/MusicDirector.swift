import AVFoundation
import Foundation

/// One loaded song the director can play, pause, rewind, and fade. Songs loop until paused.
@MainActor
protocol MusicTrack: AnyObject {
    var isPlaying: Bool { get }
    /// Plays from where it left off.
    func play()
    func pause()
    /// Back to the start, playing or not.
    func rewind()
    func fade(to volume: Float, over seconds: TimeInterval)
}

/// Plays the show's music: the stage's section song, crossfading when the section changes, plus the host's
/// volume, mute, skip, restart, and song previews. Settings are saved in the app's Music folder as they change.
@MainActor
@Observable
final class MusicDirector {
    private(set) var settings: MusicSettings
    /// The section the stage wants, or nil for no music.
    private(set) var section: ShowMusic.Section?
    /// The host skipped the current song; silence until the next section or Restart.
    private(set) var isSkipped = false
    /// The section whose song is playing as a preview in Settings.
    private(set) var previewing: ShowMusic.Section?

    /// Quick fade for the host's volume and mute changes.
    static let adjustFade: TimeInterval = 0.2
    /// Fade-out when the host skips a song.
    static let skipFade: TimeInterval = 0.5

    @ObservationIgnored private let library: MusicLibrary
    @ObservationIgnored private let makeTrack: @MainActor (URL) -> MusicTrack?
    @ObservationIgnored private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    /// Each section's loaded song, with the file it was loaded from.
    @ObservationIgnored private var loaded: [ShowMusic.Section: (fileName: String, track: MusicTrack)] = [:]
    /// The song meant to be heard right now. Anything else still playing is fading out.
    @ObservationIgnored private var active: MusicTrack?
    @ObservationIgnored private var previewTrack: MusicTrack?

    init(library: MusicLibrary = .standard,
         makeTrack: @escaping @MainActor (URL) -> MusicTrack? = { @MainActor in AudioPlayerTrack(url: $0) },
         schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = MusicDirector.after) {
        self.library = library
        self.makeTrack = makeTrack
        self.schedule = schedule
        settings = library.load()
    }

    /// Runs `work` on the main actor after `seconds`.
    static func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
    }

    // MARK: Sections

    /// Switches to `section`'s song with a crossfade. A section with no song is silence.
    func enter(_ section: ShowMusic.Section?) {
        guard section != self.section else { return }
        let fade = ShowMusic.crossfade(from: self.section, to: section)
        self.section = section
        isSkipped = false
        fadeOutActive(over: fade)
        startSection(over: fade, fromTheTop: section == .reveal)
    }

    /// Fades out the song playing now; silence until the section changes or the host restarts it.
    func skip() {
        guard active != nil else { return }
        isSkipped = true
        fadeOutActive(over: Self.skipFade)
    }

    /// Plays the current section's song from the start, even after a skip.
    func restart() {
        guard let section, let track = track(for: section) else { return }
        isSkipped = false
        track.rewind()
        if active !== track {
            active = track
            track.play()
            track.fade(to: targetVolume, over: Self.adjustFade)
        }
    }

    // MARK: Volume

    func setMasterVolume(_ volume: Float) {
        settings.masterVolume = min(max(volume, 0), 1)
        changed()
    }

    func setVolume(_ volume: Float, for section: ShowMusic.Section) {
        settings.setVolume(volume, for: section)
        changed()
    }

    func toggleMute() {
        settings.muted.toggle()
        changed()
    }

    /// Saves the settings and brings the playing songs to their new volume.
    private func changed() {
        try? library.save(settings)
        active?.fade(to: targetVolume, over: Self.adjustFade)
        if let previewing { previewTrack?.fade(to: previewVolume(previewing), over: Self.adjustFade) }
    }

    private var targetVolume: Float {
        guard let section else { return 0 }
        return ShowMusic.volume(master: settings.masterVolume, section: settings.volume(for: section), muted: settings.muted)
    }

    // MARK: Picking songs

    /// Copies a song in for `section`. If that section is on, the new song takes over.
    func importSong(from url: URL, for section: ShowMusic.Section) throws {
        try library.importSong(from: url, for: section, into: &settings)
        songChanged(section)
    }

    /// Forgets `section`'s song. If that section is on, it goes silent.
    func clear(_ section: ShowMusic.Section) {
        try? library.clear(section, in: &settings)
        songChanged(section)
    }

    private func songChanged(_ section: ShowMusic.Section) {
        if previewing == section { stopPreview() }
        guard section == self.section else { loaded[section] = nil; return }
        fadeOutActive(over: ShowMusic.crossfade(from: section, to: nil))
        loaded[section] = nil
        if !isSkipped { startSection(over: ShowMusic.crossfade(from: nil, to: section), fromTheTop: true) }
    }

    // MARK: Preview

    /// Plays `section`'s song from the start in Settings, at its volume, even while muted.
    func preview(_ section: ShowMusic.Section) {
        stopPreview()
        guard let track = settings.tracks[section], let player = makeTrack(library.url(of: track)) else { return }
        player.fade(to: previewVolume(section), over: 0)
        player.play()
        previewTrack = player
        previewing = section
    }

    func stopPreview() {
        previewTrack?.pause()
        previewTrack = nil
        previewing = nil
    }

    private func previewVolume(_ section: ShowMusic.Section) -> Float {
        ShowMusic.volume(master: settings.masterVolume, section: settings.volume(for: section), muted: false)
    }

    // MARK: Now playing

    /// "Voting: Drumline Groove", "Muted · …", "Voting: skipped", "Voting: no song", or "No music".
    var nowPlaying: String {
        guard let section else { return "No music" }
        guard let track = settings.tracks[section] else { return "\(section.title): no song" }
        if isSkipped { return "\(section.title): skipped" }
        return (settings.muted ? "Muted · " : "") + "\(section.title): \(track.title)"
    }

    // MARK: Players

    private func track(for section: ShowMusic.Section) -> MusicTrack? {
        guard let song = settings.tracks[section] else { return nil }
        if let entry = loaded[section], entry.fileName == song.fileName { return entry.track }
        guard let track = makeTrack(library.url(of: song)) else { return nil }
        loaded[section] = (song.fileName, track)
        return track
    }

    private func startSection(over fade: TimeInterval, fromTheTop: Bool) {
        guard let section, let track = track(for: section) else { return }
        if fromTheTop { track.rewind() }
        if !track.isPlaying {
            track.fade(to: 0, over: 0)
            track.play()
        }
        track.fade(to: targetVolume, over: fade)
        active = track
    }

    private func fadeOutActive(over fade: TimeInterval) {
        guard let track = active else { return }
        active = nil
        track.fade(to: 0, over: fade)
        schedule(fade) { [weak self] in
            if self?.active !== track { track.pause() }
        }
    }
}

/// A looping song played with AVAudioPlayer.
@MainActor
final class AudioPlayerTrack: MusicTrack {
    private let player: AVAudioPlayer

    init?(url: URL) {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.numberOfLoops = -1
        player.prepareToPlay()
        self.player = player
    }

    var isPlaying: Bool { player.isPlaying }
    func play() { player.play() }
    func pause() { player.pause() }
    func rewind() { player.currentTime = 0 }
    func fade(to volume: Float, over seconds: TimeInterval) { player.setVolume(volume, fadeDuration: seconds) }
}
