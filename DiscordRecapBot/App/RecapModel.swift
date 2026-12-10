import Foundation
import Observation

/// One saved server's archive plus everything computed from it, minus omitted people.
/// Building one runs every leaderboard, which takes seconds on a big server, so it's built off the main actor.
nonisolated struct ServerResults: Sendable {
    let archive: ServerArchive
    private let allBoards: [Leaderboard]
    private let allHaikus: [Haiku.Found]
    private var allAfterHoursBoards: [Leaderboard] = []
    /// The host's own picks.
    private(set) var omitted: Set<String> = []
    /// Also hide everyone no longer in the server.
    private(set) var omitsFormerMembers = false
    private(set) var boards: [Leaderboard] = []
    private(set) var haikus: [Haiku.Found] = []
    /// Boards behind the 🔞 After Hours awards. Not part of `boards`, so they stay out of Raw Stats.
    private(set) var afterHoursBoards: [Leaderboard] = []
    /// The host's NSFW channel picks, or nil to use Discord's flags.
    private(set) var nsfwOverride: Set<String>?
    var nsfwChannelIDs: Set<String> { archive.nsfwChannelIDs(override: nsfwOverride) }
    /// Which awards the host cuts or forces.
    private(set) var awardSettings = AwardSettings()

    init(archive: ServerArchive, omitted: Set<String>, omitsFormerMembers: Bool = false, nsfwOverride: Set<String>?,
         awardSettings: AwardSettings = AwardSettings()) {
        self.archive = archive
        allBoards = RecapStats.leaderboards(for: archive, timeZone: .current)
        allHaikus = RecapStats.haikus(for: archive)
        self.omitted = omitted
        self.omitsFormerMembers = omitsFormerMembers
        self.awardSettings = awardSettings
        setNSFWChannels(nsfwOverride)
    }

    /// Whether an award is shown, judged on the boards after omitting people.
    func visibility(of award: Award) -> AwardFilter.Visibility {
        AwardFilter.visibility(for: award, boards: boards + afterHoursBoards, settings: awardSettings)
    }

    /// These awards minus the ones that are cut or hidden, in the same order.
    func shownAwards(_ awards: [Award]) -> [Award] {
        awards.filter { visibility(of: $0).isShown }
    }

    mutating func setAwardSettings(_ settings: AwardSettings) {
        awardSettings = settings
    }

    /// Hides these people everywhere; their messages still count toward everyone else's numbers.
    mutating func setOmitted(_ userIDs: Set<String>) {
        omitted = userIDs
        let hidden = omitsFormerMembers ? userIDs.union(archive.formerMemberIDs) : userIDs
        boards = allBoards.map { $0.omitting(hidden) }
        haikus = allHaikus.filter { !hidden.contains($0.authorID) }
        afterHoursBoards = allAfterHoursBoards.map { $0.omitting(hidden) }
    }

    mutating func setOmitsFormerMembers(_ omits: Bool) {
        omitsFormerMembers = omits
        setOmitted(omitted)
    }

    /// Recomputes the After Hours boards from these channels (nil goes back to Discord's flags).
    mutating func setNSFWChannels(_ override: Set<String>?) {
        nsfwOverride = override
        allAfterHoursBoards = RecapStats.afterHoursBoards(for: archive, nsfwChannels: nsfwChannelIDs, timeZone: .current)
        setOmitted(omitted)
    }

    /// Reads a saved server and builds its results with its saved settings. nil when it has no archive.
    @concurrent static func load(guildID: String, from store: ArchiveStore) async throws -> ServerResults? {
        guard let archive = try store.load(guildID: guildID) else { return nil }
        return ServerResults(archive: archive, settingsFrom: store)
    }

    /// Builds results for an archive already in hand, e.g. one a scan just finished, with its saved settings.
    @concurrent static func build(_ archive: ServerArchive, store: ArchiveStore) async -> ServerResults {
        ServerResults(archive: archive, settingsFrom: store)
    }

    private init(archive: ServerArchive, settingsFrom store: ArchiveStore) {
        self.init(archive: archive, omitted: store.omitted(guildID: archive.guildID),
                  omitsFormerMembers: store.omitsFormerMembers(guildID: archive.guildID),
                  nsfwOverride: store.nsfwOverride(guildID: archive.guildID),
                  awardSettings: store.awardSettings(guildID: archive.guildID))
    }

    /// Reapplies any settings the host saved while these results were being built. Doesn't recompute the main leaderboards.
    func catchingUp(with store: ArchiveStore) -> ServerResults {
        var results = self
        let guildID = archive.guildID
        let omitsFormerMembers = store.omitsFormerMembers(guildID: guildID)
        if results.omitsFormerMembers != omitsFormerMembers { results.setOmitsFormerMembers(omitsFormerMembers) }
        let omitted = store.omitted(guildID: guildID)
        if results.omitted != omitted { results.setOmitted(omitted) }
        let nsfwOverride = store.nsfwOverride(guildID: guildID)
        if results.nsfwOverride != nsfwOverride { results.setNSFWChannels(nsfwOverride) }
        results.setAwardSettings(store.awardSettings(guildID: guildID))
        return results
    }
}

/// App state: connection, saved servers and their computed leaderboards, and scan progress.
@Observable
final class RecapModel {
    var token: String = TokenStore.load() ?? ""
    var guilds: [DiscordGuild] = []
    /// The connected server picked as the scan target.
    var selectedGuildID: String? {
        didSet { if let id = selectedGuildID { loadResults(guildID: id) } }
    }
    var includeReactors = true
    /// Every server with an archive on disk, readable without connecting.
    private(set) var savedServers: [ArchiveStore.SavedServer] = []
    /// Loaded archives and leaderboards, keyed by guild ID. Filled when a server's sidebar section expands.
    private(set) var results: [String: ServerResults] = [:]
    private(set) var expandedGuildIDs: Set<String> = []
    private(set) var progress: ScanProgress?
    private(set) var isConnecting = false
    var errorMessage: String?

    private var scanTask: Task<Void, Never>?
    /// Servers whose results are being built in the background.
    private var loads = LoadTracker()
    private let store = ArchiveStore.standard

    var isScanning: Bool { scanTask != nil }
    /// The scan target's saved archive, if it has one.
    var archive: ServerArchive? { selectedGuildID.flatMap { results[$0]?.archive } }
    var selectedGuild: DiscordGuild? { guilds.first { $0.id == selectedGuildID } }

    /// Calendar year 2026 in the Mac's time zone.
    let rangeStart = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    let rangeEnd = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))!

    init() {
        savedServers = store.savedServers()
        if let first = savedServers.first { setExpanded(true, guildID: first.guildID) }
    }

    func isExpanded(_ guildID: String) -> Bool { expandedGuildIDs.contains(guildID) }
    /// Whether this server's results are still being crunched.
    func isLoading(_ guildID: String) -> Bool { loads.isLoading(guildID) }

    /// Expanding a server's section loads its archive from disk the first time.
    func setExpanded(_ expanded: Bool, guildID: String) {
        if expanded {
            expandedGuildIDs.insert(guildID)
            loadResults(guildID: guildID)
        } else {
            expandedGuildIDs.remove(guildID)
        }
    }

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
                    onCheckpoint: { snapshot in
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

    /// Saves who's hidden from this server's results and reapplies it right away.
    func setOmitted(_ userIDs: Set<String>, guildID: String) {
        results[guildID]?.setOmitted(userIDs)
        do {
            try store.saveOmitted(userIDs, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the omitted people: \(error.localizedDescription)"
        }
    }

    /// Saves whether people no longer in this server are hidden and reapplies it right away.
    func setOmitsFormerMembers(_ omits: Bool, guildID: String) {
        results[guildID]?.setOmitsFormerMembers(omits)
        do {
            try store.saveOmitsFormerMembers(omits, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the omit setting: \(error.localizedDescription)"
        }
    }

    /// Saves which channels count for the After Hours awards (nil goes back to Discord's flags) and reapplies it.
    func setNSFWChannels(_ channelIDs: Set<String>?, guildID: String) {
        results[guildID]?.setNSFWChannels(channelIDs)
        do {
            if let channelIDs {
                try store.saveNSFWOverride(channelIDs, guildID: guildID)
            } else {
                try store.clearNSFWOverride(guildID: guildID)
            }
        } catch {
            errorMessage = "Couldn't save the NSFW channels: \(error.localizedDescription)"
        }
    }

    /// Saves which awards are cut or forced for this server and applies it right away.
    func setAwardSettings(_ settings: AwardSettings, guildID: String) {
        results[guildID]?.setAwardSettings(settings)
        do {
            try store.saveAwardSettings(settings, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the award settings: \(error.localizedDescription)"
        }
    }

    /// Deletes the saved archive so the next scan starts fresh.
    func startOver() {
        guard let id = selectedGuildID else { return }
        try? store.delete(guildID: id)
        loads.cancel(id)
        results[id] = nil
        expandedGuildIDs.remove(id)
        savedServers = store.savedServers()
    }

    private func show(_ progress: ScanProgress) {
        self.progress = progress
    }

    private func finishScan(_ archive: ServerArchive, error: Error?) {
        scanTask = nil
        progress = nil
        // Replaces any load still running, which would have older messages.
        if let ticket = loads.start(archive.guildID, replacing: true) {
            let store = store
            Task {
                let built = await ServerResults.build(archive, store: store)
                guard loads.finish(ticket, guildID: archive.guildID) else { return }
                results[archive.guildID] = built.catchingUp(with: store)
            }
        }
        savedServers = store.savedServers()
        expandedGuildIDs.insert(archive.guildID)
        if let error, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
            errorMessage = error.localizedDescription + " Progress was saved; press Resume Scan to continue."
        }
    }

    /// Reads and crunches a server's archive in the background, unless it's loaded or already loading.
    private func loadResults(guildID: String) {
        guard results[guildID] == nil, let ticket = loads.start(guildID) else { return }
        let store = store
        Task {
            do {
                let loaded = try await ServerResults.load(guildID: guildID, from: store)
                guard loads.finish(ticket, guildID: guildID) else { return }
                results[guildID] = loaded?.catchingUp(with: store)
            } catch {
                guard loads.finish(ticket, guildID: guildID) else { return }
                errorMessage = "Couldn't read the saved scan: \(error.localizedDescription)"
            }
        }
    }
}
