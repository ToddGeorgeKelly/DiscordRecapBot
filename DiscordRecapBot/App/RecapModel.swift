import Foundation
import Observation
import SwiftUI

/// One saved server's archive plus everything computed from it, minus omitted people.
/// Building one runs every leaderboard, which takes seconds on a big server, so it's built off the main actor.
nonisolated struct ServerResults: Sendable {
    let archive: ServerArchive
    private let allBoards: [Leaderboard]
    private let allHaikus: [Haiku.Found]
    /// Who pinged whom, for Most Wanted's "pinged most by".
    let mentioners: Mentioners
    /// The matching messages behind the message awards (pangrams, Nice., jinxes…). Quotes skip `nsfwChannelIDs`.
    private(set) var examples: AwardExamples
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
    /// The host's custom awards and renamed built-ins.
    private(set) var customAwards = CustomAwardSettings()
    /// Boards behind the custom awards, before omitting people. Part of `boards`, so they show in Raw Stats.
    private var allCustomBoards: [Leaderboard] = []
    /// Server Mosts' message counts, read once; the host's picks below only re-rank them.
    private let mostsCounts: ServerMosts.Counts
    /// The server's favorites: emoji, games, chats, days, sites, GIFs, and words.
    private(set) var serverMosts = ServerMosts()
    /// Role IDs the host marked as games, for Server Mosts' game stats.
    private(set) var gameRoleIDs: Set<String> = []
    /// Channels left out of Server Mosts' Busiest chats.
    private(set) var mostsExcludedChannelIDs: Set<String> = []
    /// What counts as a like, as the host picked it.
    private(set) var likeRule = LikeRule()
    /// Every liked message under `likeRule`, NSFW channels left out. Unfiltered: pass `hidden` when reading it.
    private(set) var mostLiked = MostLiked()
    /// Certified Banger's board before omitting people.
    private var allMostLikedBoard: Leaderboard?
    /// Everyone's favorite emoji and GIF for their `!recap` slide, NSFW channels left out.
    private(set) var recapFavorites: [String: PersonalRecap.Favorites] = [:]
    /// The host's pick among each person's tied favorite GIFs: GIF key by user ID. Ignored once the GIF isn't tied.
    private(set) var gifPicks: [String: String] = [:]
    /// Server-wide totals for "17% of all messages", summed before hidden people are taken out.
    private var shareTotals = ShareOfTotal()

    /// Built-in awards as renamed, then custom awards.
    var awards: [Award] { customAwards.mainAwards }
    /// The 🔞 After Hours awards as renamed.
    var afterHoursAwards: [Award] { customAwards.afterHoursAwards }

    init(archive: ServerArchive, omitted: Set<String>, omitsFormerMembers: Bool = false, nsfwOverride: Set<String>?,
         awardSettings: AwardSettings = AwardSettings(), customAwards: CustomAwardSettings = CustomAwardSettings(),
         gameRoleIDs: Set<String> = [], mostsExcludedChannelIDs: Set<String> = [], likeRule: LikeRule = LikeRule(),
         gifPicks: [String: String] = [:]) {
        self.archive = archive
        self.gifPicks = gifPicks
        mostsCounts = ServerMosts.Counts(archive: archive, timeZone: .current)
        self.gameRoleIDs = gameRoleIDs
        self.mostsExcludedChannelIDs = mostsExcludedChannelIDs
        self.likeRule = likeRule
        allBoards = RecapStats.leaderboards(for: archive, timeZone: .current)
        allHaikus = RecapStats.haikus(for: archive)
        mentioners = Mentioners(archive: archive)
        examples = AwardExamples(archive: archive, timeZone: .current)
        self.omitted = omitted
        self.omitsFormerMembers = omitsFormerMembers
        self.awardSettings = awardSettings
        self.customAwards = customAwards
        allCustomBoards = CustomAwardStats.boards(for: archive, awards: customAwards.awards)
        setNSFWChannels(nsfwOverride)
        recountMosts()
    }

    /// Recounts every message's likes under this rule (a pass over every message) and reranks Certified Banger.
    mutating func setLikeRule(_ rule: LikeRule) {
        likeRule = rule
        recountLikes()
        setOmitted(omitted)
    }

    /// Makes this GIF the person's favorite while it's tied for their most posted; nil goes back to the first posted.
    mutating func setGIFPick(_ key: String?, for userID: String) {
        gifPicks[userID] = key
    }

    /// NSFW channels are left out so the quoted message is safe for the main show.
    private mutating func recountLikes() {
        mostLiked = MostLiked(archive: archive, rule: likeRule, excludedChannels: nsfwChannelIDs)
        allMostLikedBoard = mostLiked.board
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

    /// Applies new custom awards and renames. Recounts the custom boards only when the custom awards changed.
    mutating func setCustomAwards(_ settings: CustomAwardSettings) {
        let recount = settings.awards != customAwards.awards
        customAwards = settings
        guard recount else { return }
        allCustomBoards = CustomAwardStats.boards(for: archive, awards: settings.awards)
        setOmitted(omitted)
    }

    /// These results with new custom awards, recounted off the main actor (a pass over every message).
    @concurrent static func applying(_ settings: CustomAwardSettings, to results: ServerResults) async -> ServerResults {
        var results = results
        results.setCustomAwards(settings)
        return results
    }

    /// Everyone left out of the results: the host's picks, plus former members if those are hidden too.
    var hidden: Set<String> { omitsFormerMembers ? omitted.union(archive.formerMemberIDs) : omitted }

    /// A fresh awards show with this server's awards, renames, cut settings, and hidden people.
    /// After Hours tiles are on when the server has NSFW channels, as in the sidebar.
    /// `maxAwardsPerPerson` is the host's limit for the show only (nil = none); the sidebar keeps the true winners.
    /// `rareShares` is when the rare awards show their share of the total. `scoring` is how the rate-able awards are scored.
    func makeShow(hostID: String, maxAwardsPerPerson: Int? = nil, rareShares: ShareOfTotal.RareRule = ShareOfTotal.RareRule(),
                  scoring: ScoringSettings = ScoringSettings()) -> AwardShow {
        var show = AwardShow(boards: boards, afterHoursBoards: afterHoursBoards, users: archive.users, hidden: hidden, hostID: hostID,
                             awardSettings: awardSettings, awards: awards + afterHoursAwards, maxAwardsPerPerson: maxAwardsPerPerson,
                             serverMosts: serverMosts.stats, gifs: serverMosts.gifs, mentioners: mentioners,
                             mostLiked: mostLiked, shares: shares(rareRule: rareShares), scoring: scoring, examples: examples)
        show.includesAfterHours = !nsfwChannelIDs.isEmpty
        return show
    }

    /// Hides these people everywhere; their messages still count toward everyone else's numbers.
    mutating func setOmitted(_ userIDs: Set<String>) {
        omitted = userIDs
        boards = (allBoards + [allMostLikedBoard].compactMap(\.self) + allCustomBoards).map { $0.omitting(hidden) }
        haikus = allHaikus.filter { !hidden.contains($0.authorID) }
        afterHoursBoards = allAfterHoursBoards.map { $0.omitting(hidden) }
        shareTotals = ShareOfTotal(boards: allBoards + allCustomBoards + allAfterHoursBoards, customAwards: customAwards.awards)
    }

    /// Each winner's share of the server-wide total, hidden people counted, with this rule for the rare awards.
    func shares(rareRule: ShareOfTotal.RareRule = ShareOfTotal.RareRule()) -> ShareOfTotal {
        var shares = shareTotals
        shares.rareRule = rareRule
        return shares
    }

    mutating func setOmitsFormerMembers(_ omits: Bool) {
        omitsFormerMembers = omits
        setOmitted(omitted)
    }

    /// Recomputes the After Hours boards from these channels (nil goes back to Discord's flags).
    mutating func setNSFWChannels(_ override: Set<String>?) {
        nsfwOverride = override
        examples.nsfwChannels = nsfwChannelIDs
        recountLikes()
        recapFavorites = PersonalRecap.favorites(in: archive, excludingChannels: nsfwChannelIDs)
        allAfterHoursBoards = RecapStats.afterHoursBoards(for: archive, nsfwChannels: nsfwChannelIDs, timeZone: .current)
        setOmitted(omitted)
    }

    /// Re-ranks Server Mosts with these game roles. Doesn't reread messages.
    mutating func setGameRoles(_ roleIDs: Set<String>) {
        gameRoleIDs = roleIDs
        recountMosts()
    }

    /// Re-ranks Server Mosts' Busiest chats without these channels. Doesn't reread messages.
    mutating func setMostsExcludedChannels(_ channelIDs: Set<String>) {
        mostsExcludedChannelIDs = channelIDs
        recountMosts()
    }

    private mutating func recountMosts() {
        serverMosts = ServerMosts(counts: mostsCounts, gameRoleIDs: gameRoleIDs, excludedChannelIDs: mostsExcludedChannelIDs)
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
                  awardSettings: store.awardSettings(guildID: archive.guildID),
                  customAwards: store.customAwards(guildID: archive.guildID),
                  gameRoleIDs: store.gameRoleIDs(guildID: archive.guildID),
                  mostsExcludedChannelIDs: store.mostsExcludedChannelIDs(guildID: archive.guildID),
                  likeRule: store.likeRule(guildID: archive.guildID),
                  gifPicks: store.gifPicks(guildID: archive.guildID))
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
        let gameRoleIDs = store.gameRoleIDs(guildID: guildID)
        if results.gameRoleIDs != gameRoleIDs { results.setGameRoles(gameRoleIDs) }
        let mostsExcluded = store.mostsExcludedChannelIDs(guildID: guildID)
        if results.mostsExcludedChannelIDs != mostsExcluded { results.setMostsExcludedChannels(mostsExcluded) }
        let likeRule = store.likeRule(guildID: guildID)
        if results.likeRule != likeRule { results.setLikeRule(likeRule) }
        results.setAwardSettings(store.awardSettings(guildID: guildID))
        results.setCustomAwards(store.customAwards(guildID: guildID))
        results.gifPicks = store.gifPicks(guildID: guildID)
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
    private(set) var results: [String: ServerResults] = [:] {
        // A released server starts answering `!recap` once its results load, and stops if they go.
        didSet { for guildID in Set(results.keys).union(recapResponders.keys) { syncRecapResponder(guildID: guildID) } }
    }
    private(set) var expandedGuildIDs: Set<String> = []

    #if DEBUG
    /// Puts results in place without loading an archive, for previews.
    func setPreviewResults(_ results: ServerResults, guildID: String) { self.results[guildID] = results }
    #endif
    /// Running awards shows, one per server, shared by the host page and the stage window. Kept in memory only.
    var shows: [String: ShowSession] = [:]
    /// The show's music, shared by every server's stage.
    let music = MusicDirector()
    /// Servers whose stage shows "Please stand by" over whatever's on it. Kept in memory only.
    private(set) var standingBy: Set<String> = []

    func isStandingBy(guildID: String) -> Bool { standingBy.contains(guildID) }

    /// Puts "Please stand by" up on the stage, or takes it down so the stage is back where it was.
    func setStandingBy(_ on: Bool, guildID: String) {
        if on { standingBy.insert(guildID) } else { standingBy.remove(guildID) }
    }

    /// The music section for this server's stage.
    func musicSection(guildID: String) -> ShowMusic.Section? {
        ShowMusic.section(for: shows[guildID], standingBy: isStandingBy(guildID: guildID))
    }
    private(set) var progress: ScanProgress?
    private(set) var isConnecting = false
    var errorMessage: String?

    private var scanTask: Task<Void, Never>?
    /// Servers whose results are being built in the background.
    private var loads = LoadTracker()
    /// Servers whose custom awards are being recounted in the background; only the newest edit's recount is kept.
    private var customAwardRecounts = LoadTracker()
    private let store = ArchiveStore.standard
    /// Fetched banners and profile colors by user ID, shared by every server. Read from disk at launch.
    private(set) var profiles: [String: UserProfile] = [:]
    /// Running profile fetches, one per server.
    @ObservationIgnored private var profileFetches: [String: Task<Void, Never>] = [:]
    /// Each server's people a running profile fetch hasn't reached yet, so their banners show as loading.
    private var pendingProfiles: [String: Set<String>] = [:]
    /// Batch downloads running in the background (profiles, show GIFs), for the progress bars.
    private(set) var downloads = DownloadTracker()

    var isScanning: Bool { scanTask != nil }
    /// The scan target's saved archive, if it has one.
    var archive: ServerArchive? { selectedGuildID.flatMap { results[$0]?.archive } }
    var selectedGuild: DiscordGuild? { guilds.first { $0.id == selectedGuildID } }

    /// Calendar year 2026 in the Mac's time zone.
    let rangeStart = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    let rangeEnd = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))!

    init() {
        savedServers = store.savedServers()
        Task { profiles.merge(await Self.savedProfiles()) { fetchedMeanwhile, _ in fetchedMeanwhile } }
        if let first = savedServers.first { setExpanded(true, guildID: first.guildID) }
        // Recaps the host left released keep being answered: load those servers so their responders can start.
        for server in savedServers where store.recapRelease(guildID: server.guildID).pollingChannelID != nil {
            loadResults(guildID: server.guildID)
        }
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
            for guildID in results.keys { syncRecapResponder(guildID: guildID) }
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

    /// Saves which roles are games for this server's Server Mosts and re-ranks them right away.
    func setGameRoles(_ roleIDs: Set<String>, guildID: String) {
        results[guildID]?.setGameRoles(roleIDs)
        do {
            try store.saveGameRoleIDs(roleIDs, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the game roles: \(error.localizedDescription)"
        }
    }

    /// Saves which channels are left out of this server's Busiest chats and re-ranks them right away.
    func setMostsExcludedChannels(_ channelIDs: Set<String>, guildID: String) {
        results[guildID]?.setMostsExcludedChannels(channelIDs)
        do {
            try store.saveMostsExcludedChannelIDs(channelIDs, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the excluded chats: \(error.localizedDescription)"
        }
    }

    /// Saves what counts as a like for this server and reranks Certified Banger right away.
    func setLikeRule(_ rule: LikeRule, guildID: String) {
        results[guildID]?.setLikeRule(rule)
        do {
            try store.saveLikeRule(rule, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the like rule: \(error.localizedDescription)"
        }
    }

    /// Saves the host's pick among someone's tied favorite GIFs; the Recaps page and `!recap` use it right away.
    func setGIFPick(_ key: String?, userID: String, guildID: String) {
        guard var picks = results[guildID]?.gifPicks else { return }
        results[guildID]?.setGIFPick(key, for: userID)
        picks[userID] = key
        do {
            try store.saveGIFPicks(picks, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the favorite GIF pick: \(error.localizedDescription)"
        }
    }

    /// Servers whose roles are being re-read from Discord.
    private(set) var refreshingRoles: Set<String> = []

    /// Re-reads a saved server's roles and members from Discord without rescanning messages, then saves and rebuilds
    /// its results. Needs the bot token. Skipped while that server is scanning or already refreshing.
    func refreshRoles(guildID: String) {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            errorMessage = "Connect with the bot token first to refresh roles."
            return
        }
        guard let archive = results[guildID]?.archive, !refreshingRoles.contains(guildID),
              !(isScanning && selectedGuildID == guildID) else { return }
        refreshingRoles.insert(guildID)
        let store = store
        Task {
            defer { refreshingRoles.remove(guildID) }
            do {
                let refreshed = try await Self.refreshedRoles(of: archive, token: token, store: store)
                // A scan that finished meanwhile has newer messages; its rebuild wins.
                guard results[guildID]?.archive.lastUpdated == archive.lastUpdated,
                      let ticket = loads.start(guildID, replacing: true) else { return }
                let built = await ServerResults.build(refreshed, store: store)
                guard loads.finish(ticket, guildID: guildID) else { return }
                results[guildID] = built.catchingUp(with: store)
                fetchProfiles(for: refreshed)
            } catch {
                errorMessage = "Couldn't refresh the roles: \(error.localizedDescription)"
            }
        }
    }

    /// Fetches roles and members into the archive and saves it, off the main actor (big archives take a while to write).
    @concurrent private static func refreshedRoles(of archive: ServerArchive, token: String,
                                                   store: ArchiveStore) async throws -> ServerArchive {
        var archive = archive
        try await ServerScanner(client: DiscordClient(token: token)).refreshRoles(in: &archive)
        try store.save(archive)
        return archive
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

    /// Saves this server's custom awards and renames. Renames apply right away; changed custom awards are
    /// recounted in the background, since that reads every message.
    func setCustomAwards(_ settings: CustomAwardSettings, guildID: String) {
        do {
            try store.saveCustomAwards(settings, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the custom awards: \(error.localizedDescription)"
        }
        // A load still running picks the saved file up when it catches up.
        guard let current = results[guildID] else { return }
        guard settings.awards != current.customAwards.awards else {
            results[guildID]?.setCustomAwards(settings)
            return
        }
        guard let ticket = customAwardRecounts.start(guildID, replacing: true) else { return }
        let store = store
        Task {
            let recounted = await ServerResults.applying(settings, to: current)
            // Dropped if a newer edit replaced it, or a scan replaced the archive it counted.
            guard customAwardRecounts.finish(ticket, guildID: guildID),
                  let latest = results[guildID], latest.archive.lastUpdated == current.archive.lastUpdated else { return }
            // Other settings may have changed while recounting.
            results[guildID] = recounted.catchingUp(with: store)
        }
    }

    /// Host picks made this session, by guild ID (nil = cleared). Anything else is read from disk.
    private var showHosts: [String: String?] = [:]

    /// The user ID of this server's show host, whose messages never count as votes. Nil when nobody's picked.
    func showHostID(guildID: String) -> String? {
        if let picked = showHosts[guildID] { return picked }
        return store.showHostID(guildID: guildID)
    }

    /// Saves who hosts this server's show. Takes effect when the show next starts or restarts.
    func setShowHostID(_ userID: String?, guildID: String) {
        showHosts[guildID] = .some(userID)
        do {
            try store.saveShowHostID(userID, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the show host: \(error.localizedDescription)"
        }
    }

    /// Limits picked this session, by guild ID (nil = no limit). Anything else is read from disk.
    private var maxAwards: [String: Int?] = [:]

    /// The most awards one person can win in this server's show. Nil when there's no limit.
    func maxAwardsPerPerson(guildID: String) -> Int? {
        if let picked = maxAwards[guildID] { return picked }
        return store.maxAwardsPerPerson(guildID: guildID)
    }

    /// Saves the show's max awards per person (nil or zero = no limit). Takes effect when the show next starts or restarts.
    func setMaxAwardsPerPerson(_ limit: Int?, guildID: String) {
        maxAwards[guildID] = .some(limit.flatMap { $0 > 0 ? $0 : nil })
        do {
            try store.saveMaxAwardsPerPerson(limit, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the max awards per person: \(error.localizedDescription)"
        }
    }

    /// Scoring modes picked this session, by guild ID. Anything else is read from disk.
    private var scoringPicks: [String: ScoringSettings] = [:]

    /// How this server's rate-able awards are scored: Totals, Per message, or Both, with the message minimum.
    func scoringSettings(guildID: String) -> ScoringSettings {
        scoringPicks[guildID] ?? store.scoringSettings(guildID: guildID)
    }

    /// Saves the scoring mode. The show picks it up when it next starts or restarts; `!recap` ranks and the CSV
    /// use it straight away. `save` false keeps it for this session only, for previews.
    func setScoringSettings(_ settings: ScoringSettings, guildID: String, save: Bool = true) {
        scoringPicks[guildID] = settings
        guard save else { return }
        do {
            try store.saveScoringSettings(settings, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the scoring mode: \(error.localizedDescription)"
        }
    }

    /// Rare-award share rules picked this session, by guild ID. Anything else is read from disk.
    private var rareShareRules: [String: ShareOfTotal.RareRule] = [:]

    /// When this server's rare awards (haikus, pangrams…) show their share of the total, on stage and on `!recap` slides.
    func rareShareRule(guildID: String) -> ShareOfTotal.RareRule {
        rareShareRules[guildID] ?? store.rareShareRule(guildID: guildID)
    }

    /// Saves the rare-award share rule and applies it to a running show straight away.
    func setRareShareRule(_ rule: ShareOfTotal.RareRule, guildID: String) {
        rareShareRules[guildID] = rule
        shows[guildID]?.setRareShares(rule)
        do {
            try store.saveRareShareRule(rule, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save when rare awards show their share: \(error.localizedDescription)"
        }
    }

    /// Starts (or restarts) a server's awards show from its current results, settings, host, and max awards per person.
    func startShow(guildID: String) {
        guard let results = results[guildID] else { return }
        let show = results.makeShow(hostID: showHostID(guildID: guildID) ?? "", maxAwardsPerPerson: maxAwardsPerPerson(guildID: guildID),
                                    rareShares: rareShareRule(guildID: guildID), scoring: scoringSettings(guildID: guildID))
        shows[guildID] = ShowSession(show: show, haikus: results.haikus)
        // Download the GIF slides' GIFs now, so their reveals don't wait on them.
        gifPrefetches[guildID]?.cancel()
        let refs = show.gifsToPrefetch
        let cache = gifCache()
        let ticket = downloads.start(.showGIFs, guildID: guildID)
        gifPrefetches[guildID] = Task {
            await cache.prefetch(refs) { @MainActor [weak self] event in
                switch event {
                case .started(let total): self?.downloads.setTotal(total, for: ticket)
                case .item(let succeeded): self?.downloads.record(succeeded: succeeded, for: ticket)
                }
            }
            finishDownload(ticket)
        }
        // And the Certified Banger pictures, so its reveal shows them right away.
        let liked = show.likedMessagesToPrefetch
        if !liked.isEmpty {
            let images = likedImageCache()
            Task { await images.prefetch(liked) }
        }
        slidePosters[guildID]?.stop()
        slidePosters[guildID] = nil
        pausedPosts.remove(guildID)
        syncVotePoller(guildID: guildID)
    }

    /// Changes a running show in place. Does nothing when the server has no show.
    /// A change that reveals an award whose votes are being read from chat waits for one last read of the channel first,
    /// so votes from the final seconds count. That read is capped at a second; usually it's a fraction of one.
    func updateShow(guildID: String, _ change: (inout ShowSession) -> Void) {
        guard var session = shows[guildID] else { return }
        if let poller = votePollers[guildID], poller.awardID == session.show.votingAward, poller.state != .stopped,
           session.reveals(change) {
            guard poller.state == .listening else { return } // Already revealing.
            Task {
                await poller.finish()
                withAnimation(.spring(duration: 0.5)) { self.updateShow(guildID: guildID) { $0.reveal() } }
            }
            return
        }
        let before = session
        change(&session)
        shows[guildID] = session
        syncVotePoller(guildID: guildID)
        queueSlides(Slide.changes(from: before, to: session), session: session, guildID: guildID)
        giveWinnerRoles(WinnerRoles.reveals(from: before, to: session, settings: winnerRoleSettings(guildID: guildID)),
                        guildID: guildID)
    }

    /// True while a reveal waits on its last read of the vote channel. A second Reveal is ignored until it's done.
    func isRevealing(guildID: String) -> Bool {
        votePollers[guildID]?.state == .finishing
    }

    // MARK: Posting slides

    /// Posting setting picks made this session, by guild ID. Anything else is read from disk.
    private var postingPolicies: [String: PostingPolicy] = [:]
    /// Each running show's slide poster, made when its first slide goes up.
    private(set) var slidePosters: [String: SlidePoster] = [:]
    /// Servers whose slide posts the host paused. Not saved; Restart Show clears it.
    private var pausedPosts: Set<String> = []
    /// Post channel picks made this session, by guild ID (nil = None). Anything else is read from disk.
    private var postChannels: [String: String?] = [:]

    /// The channel stage slides are posted to: the vote channel until the host picks one. Nil when there's none.
    func postChannelID(guildID: String) -> String? {
        postChannels[guildID] ?? store.savedPostChannelID(guildID: guildID) ?? voteChannelID(guildID: guildID)
    }

    /// Saves the post channel (nil = None). Slides not yet sent go to the new channel; None drops them.
    func setPostChannelID(_ channelID: String?, guildID: String) {
        let channelID = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        postChannels[guildID] = .some(channelID?.isEmpty == true ? nil : channelID)
        do {
            try store.savePostChannelID(channelID, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the post channel: \(error.localizedDescription)"
        }
        retargetSlidePosts(guildID: guildID)
    }

    /// Points slides not yet sent at the current post channel.
    private func retargetSlidePosts(guildID: String) {
        let channelID = postChannelID(guildID: guildID)
        slidePosters[guildID]?.setChannel(id: channelID, name: channelID.map { channelName($0, guildID: guildID) } ?? "")
    }

    /// Whether the host paused slide posts for this server's show.
    func isPostingPaused(guildID: String) -> Bool {
        pausedPosts.contains(guildID)
    }

    /// Pauses or resumes slide posts. While paused, slides queue without asking or posting; on resume they go in order.
    func setPostingPaused(_ paused: Bool, guildID: String) {
        if paused {
            pausedPosts.insert(guildID)
            slidePosters[guildID]?.pause()
        } else {
            pausedPosts.remove(guildID)
            slidePosters[guildID]?.resume()
        }
    }

    /// "Post animated images" picks made this session, by guild ID. Anything else is read from disk.
    private var animatedPosts: [String: Bool] = [:]
    /// Draws posted slides and `!recap` replies one at a time, across every server.
    @ObservationIgnored private let renderQueue = RenderQueue()

    /// Whether slides and `!recap` replies where something moves are posted as animated GIFs. Off by default.
    func postsAnimatedImages(guildID: String) -> Bool {
        animatedPosts[guildID] ?? store.postsAnimatedImages(guildID: guildID)
    }

    /// Saves "Post animated images". Applies from the next slide or reply drawn.
    func setPostsAnimatedImages(_ on: Bool, guildID: String) {
        animatedPosts[guildID] = on
        do {
            try store.savePostsAnimatedImages(on, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the animated images setting: \(error.localizedDescription)"
        }
    }

    /// Whether stage slides are posted to the post channel: ask each time (the default), always, or never.
    func postingPolicy(guildID: String) -> PostingPolicy {
        postingPolicies[guildID] ?? store.postingPolicy(guildID: guildID)
    }

    /// Saves the posting setting. Always posts any slides waiting on the host; Never drops them.
    func setPostingPolicy(_ policy: PostingPolicy, guildID: String) {
        postingPolicies[guildID] = policy
        do {
            try store.savePostingPolicy(policy, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the posting setting: \(error.localizedDescription)"
        }
        slidePosters[guildID]?.apply(policy)
    }

    /// The host's answer to "Post this slide?". Always post and Never post change the setting too.
    func decideSlidePost(_ decision: SlideQueue.Decision, guildID: String) {
        guard let policy = slidePosters[guildID]?.decide(decision) else { return }
        setPostingPolicy(policy, guildID: guildID)
    }

    /// Hands slides that just went up on stage to the poster. Nothing is posted (or asked) without a post channel and a token.
    private func queueSlides(_ slides: [Slide], session: ShowSession, guildID: String) {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !slides.isEmpty, let channelID = postChannelID(guildID: guildID), !token.isEmpty else { return }
        let poster = slidePosters[guildID] ?? makeSlidePoster(guildID: guildID, token: token)
        if slidePosters[guildID] == nil, isPostingPaused(guildID: guildID) { poster.pause() }
        slidePosters[guildID] = poster
        for slide in slides {
            poster.add(slide, session: session, channelID: channelID, channelName: channelName(channelID, guildID: guildID),
                       policy: postingPolicy(guildID: guildID))
        }
    }

    /// Running downloads of each server's show GIFs.
    @ObservationIgnored private var gifPrefetches: [String: Task<Void, Never>] = [:]

    /// The show's GIF cache. With the bot token it can fetch the messages that posted GIFs, for fresh links;
    /// without it only Giphy and direct links download.
    func gifCache() -> GIFCache {
        var cache = GIFCache(directory: GIFCache.standardDirectory, makeStill: GIFCache.videoStill)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let client = DiscordClient(token: token)
            cache.fetchMessage = { try await client.message(channelID: $0, messageID: $1) }
        }
        return cache
    }

    /// Pictures in liked messages. With the bot token it fetches the messages again for fresh file links; without it
    /// only already-downloaded pictures show.
    func likedImageCache() -> LikedImageCache {
        var cache = LikedImageCache(directory: LikedImageCache.standardDirectory)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let client = DiscordClient(token: token)
            cache.fetchMessage = { try await client.message(channelID: $0, messageID: $1) }
        }
        return cache
    }

    private func makeSlidePoster(guildID: String, token: String) -> SlidePoster {
        let client = DiscordClient(token: token)
        return SlidePoster(render: { [weak self] post in
            guard let self else { return nil }
            let archive = results[guildID]?.archive
            let avatars = avatars(guildID: guildID)
            let animated = postsAnimatedImages(guildID: guildID)
            // A lone winner's banner goes behind their reveal; the live stage has usually fetched it already.
            if let tile = post.session.currentTile, let winnerID = ProfileBackdrop.soloWinnerID(tile.winners),
               let art = avatars.art(userID: winnerID) {
                // Their avatar too: without a profile color, its main color fills behind them.
                if let user = avatars.users[winnerID] { _ = await AvatarCache.standard.imageData(for: user, guildID: guildID) }
                if let banner = art.banner() { _ = await AvatarCache.standard.stillData(for: banner) }
                if animated {
                    for image in art.movingDownloads { _ = await AvatarCache.standard.file(for: image) }
                }
            }
            // The winners' server emoji for their emoji bubbles.
            for winner in post.session.currentTile?.everyWinner ?? [] {
                for case let custom? in avatars.emojiBubbles(for: winner).map(\.custom) {
                    _ = await AvatarCache.standard.imageData(for: custom.cdnImage)
                }
            }
            // Certified Banger's pictures, in case the show-start download hasn't finished or failed.
            if post.session.currentTile?.award.boardID == MostLiked.boardID {
                await avatars.likedImages?.prefetch(post.session.show.likedMessagesToPrefetch)
            }
            let gifs = gifCache()
            return await renderQueue.run {
                await SlideRenderer.image(of: post.session, serverName: archive?.guildName ?? "Server", avatars: avatars,
                                          gifs: gifs, animated: animated)
            }
        }, upload: { channelID, png, filename, content in
            try await client.postImage(channelID: channelID, png: png, filename: filename, content: content)
        })
    }

    // MARK: Winner roles

    /// Winner role settings changed this session, by guild ID. Anything else is read from disk.
    private var winnerRoles: [String: WinnerRoleSettings] = [:]
    /// Each server's role giver, made at the first reveal with the switch on. Kept across restarts so the reveals
    /// stay in order and the log stays on the host page.
    private(set) var roleGivers: [String: WinnerRoleGiver] = [:]
    /// The latest permission check for each server's winner roles.
    private(set) var roleChecks: [String: RoleCheck] = [:]

    enum RoleCheck: Equatable {
        case checking
        case ready
        /// The bot can't give the roles; the text says how to fix it.
        case problem(String)
        /// The check itself couldn't run.
        case failed(String)
    }

    func winnerRoleSettings(guildID: String) -> WinnerRoleSettings {
        winnerRoles[guildID] ?? store.winnerRoleSettings(guildID: guildID)
    }

    /// Saves the winner role switches. A new shared role name stops using the old shared role. Turning roles on, or
    /// changing which roles are used, checks the bot's permissions again.
    func setWinnerRoleSettings(_ settings: WinnerRoleSettings, guildID: String) {
        let old = winnerRoleSettings(guildID: guildID)
        var settings = settings
        if settings.trimmedSharedRoleName != old.trimmedSharedRoleName { settings.sharedRoleID = nil }
        saveWinnerRoles(settings, guildID: guildID)
        if settings.givesRoles, !old.givesRoles || settings.givesSharedRole != old.givesSharedRole
            || settings.includesAfterHours != old.includesAfterHours {
            checkWinnerRoles(guildID: guildID)
        }
    }

    private func saveWinnerRoles(_ settings: WinnerRoleSettings, guildID: String) {
        winnerRoles[guildID] = settings
        do {
            try store.saveWinnerRoleSettings(settings, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the winner role settings: \(error.localizedDescription)"
        }
    }

    /// Checks that the bot has Manage Roles and sits above the award roles it would give tonight.
    func checkWinnerRoles(guildID: String) {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            roleChecks[guildID] = .failed("Connect with the bot token to check the bot's permissions.")
            return
        }
        guard roleChecks[guildID] != .checking else { return }
        let settings = winnerRoleSettings(guildID: guildID)
        let show = shows[guildID]?.show ?? results[guildID]?.makeShow(hostID: "", maxAwardsPerPerson: maxAwardsPerPerson(guildID: guildID),
                                                                      scoring: scoringSettings(guildID: guildID))
        let awards = (show?.tiles.flatMap(\.tiles) ?? []).filter { tile in
            !tile.isMosts && (settings.includesAfterHours || tile.award.column != .afterHours)
        }.map(\.award)
        roleChecks[guildID] = .checking
        Task {
            do {
                let problem = try await WinnerRoleGiver.check(guildID: guildID, client: DiscordClient(token: token),
                                                              settings: settings, awards: awards)
                roleChecks[guildID] = problem.map { .problem($0.explanation) } ?? .ready
            } catch {
                roleChecks[guildID] = .failed("Couldn't check the bot's permissions — \(WinnerRoleGiver.problem(error))")
            }
        }
    }

    /// Hands roles for awards just revealed on the live stage to the server's giver. Needs the switch on and a token.
    private func giveWinnerRoles(_ reveals: [WinnerRoles.Reveal], guildID: String) {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reveals.isEmpty, !token.isEmpty else { return }
        let giver = roleGivers[guildID] ?? WinnerRoleGiver(
            guildID: guildID, client: DiscordClient(token: token),
            settings: { [weak self] in self?.winnerRoleSettings(guildID: guildID) ?? WinnerRoleSettings() },
            save: { [weak self] in self?.saveWinnerRoles($0, guildID: guildID) },
            name: { [weak self] id in self?.shows[guildID]?.show.name(of: id) ?? id })
        roleGivers[guildID] = giver
        giver.give(reveals)
    }

    // MARK: Reading votes from chat

    /// Vote channel picks made this session, by guild ID (nil = cleared). Anything else is read from disk.
    private var voteChannels: [String: String?] = [:]
    /// The running vote reader for each server whose show has an award taking predictions in a picked channel.
    private(set) var votePollers: [String: VotePoller] = [:]

    /// The channel whose messages are read as votes. Nil when none is picked.
    func voteChannelID(guildID: String) -> String? {
        if let picked = voteChannels[guildID] { return picked }
        return store.voteChannelID(guildID: guildID)
    }

    /// Saves the vote channel. An award taking predictions starts reading the new channel right away.
    /// Slides follow it too while the host hasn't picked a post channel of their own.
    func setVoteChannelID(_ channelID: String?, guildID: String) {
        let channelID = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        voteChannels[guildID] = .some(channelID?.isEmpty == true ? nil : channelID)
        do {
            try store.saveVoteChannelID(channelID, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the vote channel: \(error.localizedDescription)"
        }
        syncVotePoller(guildID: guildID)
        retargetSlidePosts(guildID: guildID)
    }

    /// A channel's name from the server's archive, or its ID when the archive doesn't have it.
    func channelName(_ channelID: String, guildID: String) -> String {
        results[guildID]?.archive.channels.first { $0.id == channelID }?.name ?? channelID
    }

    /// Reads chat while an award takes predictions in a picked channel, and stops otherwise.
    private func syncVotePoller(guildID: String) {
        let awardID = shows[guildID]?.show.votingAward
        let channelID = voteChannelID(guildID: guildID)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let poller = votePollers[guildID], poller.state != .stopped, poller.awardID == awardID, poller.channelID == channelID { return }
        votePollers[guildID]?.stop()
        votePollers[guildID] = nil
        guard let awardID, let channelID, !token.isEmpty else { return }
        let client = DiscordClient(token: token)
        let poller = VotePoller(channelID: channelID, channelName: channelName(channelID, guildID: guildID), awardID: awardID,
                                since: .now, fetch: { try await client.messages(channelID: $0, after: $1) }) { [weak self] messages in
            guard let self, var session = self.shows[guildID] else { return }
            guard session.receive(messages, for: awardID) > 0 else { return }
            withAnimation(.spring(duration: 0.5)) { self.shows[guildID] = session }
        }
        votePollers[guildID] = poller
        poller.start()
    }

    // MARK: Answering !recap

    /// Release switches and channels as last saved, by guild ID. Anything else is read from disk.
    private var recapReleases: [String: RecapRelease] = [:]
    /// Each released server's `!recap` responder. A stopped one stays so its log stays on the Recaps page.
    private(set) var recapResponders: [String: RecapResponder] = [:]

    /// This server's Release recaps switch and `!recap` channel.
    func recapRelease(guildID: String) -> RecapRelease {
        recapReleases[guildID] ?? store.recapRelease(guildID: guildID)
    }

    /// Flips Release recaps. On (with a channel) starts answering requests sent from now; off stops right away.
    func setRecapsReleased(_ released: Bool, guildID: String) {
        var release = recapRelease(guildID: guildID)
        release.setReleased(released, now: .now)
        saveRecapRelease(release, guildID: guildID)
        syncRecapResponder(guildID: guildID)
    }

    /// Saves the channel `!recap` is answered in. While released, answering moves there, starting from now.
    func setRecapChannelID(_ channelID: String?, guildID: String) {
        let channelID = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        var release = recapRelease(guildID: guildID)
        release.setChannel(channelID?.isEmpty == true ? nil : channelID, now: .now)
        saveRecapRelease(release, guildID: guildID)
        syncRecapResponder(guildID: guildID)
    }

    private func saveRecapRelease(_ release: RecapRelease, guildID: String) {
        recapReleases[guildID] = release
        do {
            try store.saveRecapRelease(release, guildID: guildID)
        } catch {
            errorMessage = "Couldn't save the recap settings: \(error.localizedDescription)"
        }
    }

    /// Answers `!recap` while the server is released with a channel picked, its results are loaded, and there's a token.
    /// Stops otherwise.
    private func syncRecapResponder(guildID: String) {
        let release = recapReleases[guildID] ?? store.recapRelease(guildID: guildID)
        recapReleases[guildID] = release
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let channelID = results[guildID] != nil && !token.isEmpty ? release.pollingChannelID : nil
        if let responder = recapResponders[guildID], responder.isRunning, responder.channelID == channelID { return }
        recapResponders[guildID]?.stop()
        guard let channelID else { return }
        let client = DiscordClient(token: token)
        let responder = RecapResponder(
            channelID: channelID, channelName: channelName(channelID, guildID: guildID), cursor: release.startCursor(now: .now),
            fetch: { try await client.messages(channelID: $0, after: $1) },
            recap: { [weak self] in
                guard let self else { return nil }
                return results[guildID]?.recap(for: $0, rareShares: rareShareRule(guildID: guildID), scoring: scoringSettings(guildID: guildID))
            },
            send: { [weak self] channelID, replyTo, answer in
                switch answer {
                case .text(let text):
                    try await client.postMessage(channelID: channelID, content: text, replyTo: replyTo)
                case .slide(let recap):
                    guard let image = await self?.recapImage(recap, guildID: guildID) else { throw RecapDrawingError() }
                    try await client.postImage(channelID: channelID, png: image, filename: "recap-\(recap.userID).png",
                                               content: "📊 \(recap.name)’s 2026 in \(recap.serverName)", replyTo: replyTo)
                }
            },
            saveCursor: { [weak self] cursor in
                guard let self, var release = recapReleases[guildID], release.channelID == channelID else { return }
                release.cursor = cursor
                saveRecapRelease(release, guildID: guildID)
            })
        recapResponders[guildID] = responder
        responder.start()
    }

    /// Draws a recap slide, fetching the person's avatar, banner, frame, liked message's picture, favorite server emoji, and favorite GIF first so they're in the picture.
    /// A PNG, or an animated GIF when "Post animated images" is on and something on it moves. Drawn in the shared render
    /// queue, so only one slide is ever drawn at a time.
    private func recapImage(_ recap: PersonalRecap, guildID: String) async -> Data? {
        let avatars = avatars(guildID: guildID)
        let animated = postsAnimatedImages(guildID: guildID)
        if let user = avatars.users[recap.userID] { _ = await AvatarCache.standard.imageData(for: user, guildID: guildID) }
        for image in avatars.art(userID: recap.userID)?.stillDownloads ?? [] { _ = await AvatarCache.standard.stillData(for: image) }
        if animated {
            for image in avatars.art(userID: recap.userID)?.movingDownloads ?? [] { _ = await AvatarCache.standard.file(for: image) }
        }
        if let emoji = recap.favorites.customEmoji { _ = await AvatarCache.standard.imageData(for: emoji.cdnImage) }
        if let liked = recap.likedMessage { _ = await avatars.likedImages?.image(for: liked) }
        let gifs = gifCache()
        if let gif = recap.favorites.gif { await gifs.prefetch([gif]) }
        return await renderQueue.run { await SlideRenderer.image(of: recap, avatars: avatars, gifs: gifs, animated: animated) }
    }

    private struct RecapDrawingError: LocalizedError {
        var errorDescription: String? { "couldn't draw the slide" }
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
        fetchProfiles(for: archive)
        if let error, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
            errorMessage = error.localizedDescription + " Progress was saved; press Resume Scan to continue."
        }
    }

    // MARK: Profiles

    /// Who's who for avatar circles, banners, and frames in this server, and the pictures in its liked messages.
    func avatars(guildID: String) -> StageAvatars {
        StageAvatars(guildID: guildID, users: results[guildID]?.archive.users ?? [:], profiles: profiles, cache: .standard,
                     pendingProfileIDs: pendingProfiles[guildID] ?? [], likedImages: likedImageCache(),
                     favorites: results[guildID]?.recapFavorites ?? [:])
    }

    /// Fetches the banners and profile colors of the server's members who don't have them yet (everyone, with
    /// `refresh`), one at a time in the background. Needs the bot token; skipped while a fetch for the server runs.
    func fetchProfiles(for archive: ServerArchive, refresh: Bool = false) {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let guildID = archive.guildID
        guard !token.isEmpty, profileFetches[guildID] == nil else { return }
        let userIDs = ProfileFetcher.userIDs(in: archive)
        guard !userIDs.isEmpty else { return }
        let fetcher = ProfileFetcher(cache: .standard, client: DiscordClient(token: token))
        let ticket = downloads.start(.profiles, guildID: guildID)
        profileFetches[guildID] = Task {
            // Each profile goes in as it arrives, so banners pop in one by one instead of all at the end.
            await fetcher.fetch(userIDs, refresh: refresh) { @MainActor [weak self] event in
                guard let self else { return }
                switch event {
                case .started(let pending):
                    pendingProfiles[guildID] = Set(pending)
                    downloads.setTotal(pending.count, for: ticket)
                case .fetched(let userID, let profile):
                    if let profile { profiles[userID] = profile }
                    pendingProfiles[guildID]?.remove(userID)
                    downloads.record(succeeded: profile != nil, for: ticket)
                }
            }
            pendingProfiles[guildID] = nil
            finishDownload(ticket)
            profileFetches[guildID] = nil
        }
    }

    /// Ends a download's progress bar: it says how it went for a moment (longer when some failed), then fades away.
    private func finishDownload(_ ticket: DownloadTracker.Ticket) {
        guard downloads.finish(ticket) else { return }
        let hadFailures = (downloads.progress(for: ticket)?.failed ?? 0) > 0
        Task {
            try? await Task.sleep(for: .seconds(hadFailures ? 5 : 2))
            withAnimation(.easeOut(duration: 0.4)) { downloads.dismiss(ticket) }
        }
    }

    @concurrent private static func savedProfiles() async -> [String: UserProfile] {
        ProfileCache.standard.all()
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
                // Picks up members a fetch never reached (the app quit mid-fetch); a no-op when everyone's saved.
                if let loaded { fetchProfiles(for: loaded.archive) }
            } catch {
                guard loads.finish(ticket, guildID: guildID) else { return }
                errorMessage = "Couldn't read the saved scan: \(error.localizedDescription)"
            }
        }
    }
}
