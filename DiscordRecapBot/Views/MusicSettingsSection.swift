import SwiftUI
import UniformTypeIdentifiers

/// Settings → Music: a song, a preview, and a volume for each part of the show. App-wide, applies right away.
struct MusicSettingsSection: View {
    let music: MusicDirector
    let title: String
    /// The section whose song the file picker is choosing.
    @State private var choosing: ShowMusic.Section?
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(ShowMusic.Section.allCases, id: \.self) { section in
                row(section)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text(title)
        } footer: {
            Text("Songs are copied into the app, so they keep working if you move the originals. They loop, crossfade when the stage changes, and a part with no song is silent. Every server's show uses the same music.")
        }
        .fileImporter(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                      allowedContentTypes: [.mp3, .mpeg4Audio, .wav, .aiff]) { result in
            guard let section = choosing else { return }
            do {
                try music.importSong(from: result.get(), for: section)
                error = nil
            } catch {
                self.error = "Couldn't add that song: \(error.localizedDescription)"
            }
        }
    }

    private func row(_ section: ShowMusic.Section) -> some View {
        let track = music.settings.tracks[section]
        let isPreviewing = music.previewing == section
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title).font(.headline)
                    Text(section.hint).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if track != nil {
                    Button(isPreviewing ? "Stop" : "Play", systemImage: isPreviewing ? "stop.fill" : "play.fill") {
                        isPreviewing ? music.stopPreview() : music.preview(section)
                    }
                    .help("Preview the song here, at this part's volume")
                    Button("Clear", role: .destructive) { music.clear(section) }
                }
                Button(track == nil ? "Choose…" : "Replace…") { choosing = section }
            }
            Label(track?.title ?? "No song: silence", systemImage: track == nil ? "speaker.slash" : "music.note")
                .foregroundStyle(track == nil ? .secondary : .primary)
                .lineLimit(1)
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(music.settings.volume(for: section)) },
                                      set: { music.setVolume(Float($0), for: section) }), in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                Text(music.settings.volume(for: section), format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            .disabled(track == nil)
        }
        .padding(.vertical, 4)
    }
}

extension ShowMusic.Section {
    /// When this part's song plays, for the host page.
    var hint: String {
        switch self {
        case .grid: "The grid, and an award before its voting opens"
        case .voting: "While voting is open on an award"
        case .reveal: "From the drumroll through the winner and full chart; starts from the top each time"
        case .standBy: "While Please stand by is up"
        case .finale: "The haikus and the prediction scoreboard at the end"
        }
    }
}

#Preview("Music settings") {
    let library = MusicLibrary(directory: .temporaryDirectory.appending(path: "MusicPreview"))
    var settings = MusicSettings()
    settings.tracks[.grid] = .init(fileName: "grid.mp3", title: "Lobby Groove (Instrumental)")
    settings.tracks[.reveal] = .init(fileName: "reveal.mp3", title: "Big Fanfare")
    settings.tracks[.finale] = .init(fileName: "finale.mp3", title: "Curtain Call")
    settings.setVolume(0.6, for: .grid)
    try? library.save(settings)
    return Form {
        MusicSettingsSection(music: MusicDirector(library: library), title: "5  Music")
    }
    .formStyle(.grouped)
    .frame(width: 680, height: 620)
}
