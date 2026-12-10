import Foundation
import Observation

/// App state: connection, the selected server's archive, scan progress, and computed leaderboards.
@Observable
final class RecapModel {
    var token: String = TokenStore.load() ?? ""
    var guilds: [DiscordGuild] = []
    var selectedGuildID: String? {
        didSet { loadSavedArchive() }
    }
    var includeReactors = true
    private(set) var archive: ServerArchive?
    private(set) var boards: [Leaderboard] = []
    private(set) var haikus: [Haiku.Found] = []
    private(set) var progress: ScanProgress?
    private(set) var isConnecting = false
    var errorMessage: String?

    private var scanTask: Task<Void, Never>?
    private let store = ArchiveStore.standard

    var isScanning: Bool { scanTask != nil }
    var selectedGuild: DiscordGuild? { guilds.first { $0.id == selectedGuildID } }

    /// Calendar year 2026 in the Mac's time zone.
    let rangeStart = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    let rangeEnd = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))!

    func connect() async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        token = trimmed
        isConnecting = true
        defer { isConnecting = false }
        do {
            guilds = try await DiscordClient(token: trimmed).guilds()
            TokenStore.save(trimmed)
            errorMessage = guilds.isEmpty ? "The bot isn't in any servers yet. Use the invite link from step 4." : nil
            if selectedGuildID == nil { selectedGuildID = guilds.first?.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startScan() {
        guard let guild = selectedGuild, scanTask == nil else { return }
        let initial = archive ?? ServerArchive(guildID: guild.id, guildName: guild.name, rangeStart: rangeStart, rangeEnd: rangeEnd)
        let stats = RequestStats()
        let client = DiscordClient(token: token, stats: stats)
        let statsFile = store.directory.appending(path: "\(guild.id)-scan-stats.txt")
        let includeReactors = includeReactors
        let store = store
        errorMessage = nil

        // Runs off the main actor; only progress updates hop back.
        scanTask = Task.detached { [self] in
            var archive = initial
            var lastSave = Date()
            var failure: Error?
            // Writes the request timing report every 15 seconds so a long channel can be measured mid-scan.
            let statsWriter = Task {
                while !Task.isCancelled {
                    try? FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
                    try? stats.report().write(to: statsFile, atomically: true, encoding: .utf8)
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            do {
                try await ServerScanner(client: client).scan(
                    into: &archive, includeReactors: includeReactors,
                    onProgress: { progress in await self.show(progress) },
                    onChannelFinished: { snapshot in
                        // Checkpoint at most every 30 seconds so big archives don't spend all their time saving.
                        guard Date().timeIntervalSince(lastSave) > 30 else { return }
                        try? store.save(snapshot)
                        lastSave = Date()
                    })
            } catch {
                failure = error
            }
            statsWriter.cancel()
            try? stats.report().write(to: statsFile, atomically: true, encoding: .utf8)
            try? store.save(archive)
            await self.finishScan(archive, error: failure)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    /// Deletes the saved archive so the next scan starts fresh.
    func startOver() {
        guard let id = selectedGuildID else { return }
        try? store.delete(guildID: id)
        archive = nil
        boards = []
        haikus = []
    }

    private func show(_ progress: ScanProgress) {
        self.progress = progress
    }

    private func finishScan(_ archive: ServerArchive, error: Error?) {
        scanTask = nil
        progress = nil
        self.archive = archive
        boards = RecapStats.leaderboards(for: archive, timeZone: .current)
        haikus = RecapStats.haikus(for: archive)
        if let error, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
            errorMessage = error.localizedDescription + " Progress was saved; press Resume Scan to continue."
        }
    }

    private func loadSavedArchive() {
        guard let id = selectedGuildID else { archive = nil; boards = []; haikus = []; return }
        do {
            archive = try store.load(guildID: id)
        } catch {
            archive = nil
            errorMessage = "Couldn't read the saved scan: \(error.localizedDescription)"
        }
        boards = archive.map { RecapStats.leaderboards(for: $0, timeZone: .current) } ?? []
        haikus = archive.map { RecapStats.haikus(for: $0) } ?? []
    }
}
