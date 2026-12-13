import Foundation

/// Saves one JSON archive per server in the app's Application Support folder.
nonisolated struct ArchiveStore: Sendable {
    let directory: URL

    static let standard = ArchiveStore(directory: URL.applicationSupportDirectory.appending(path: "Archives"))

    func url(guildID: String) -> URL {
        directory.appending(path: "\(guildID).json")
    }

    func save(_ archive: ServerArchive) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(archive).write(to: url(guildID: archive.guildID), options: .atomic)
    }

    func load(guildID: String) throws -> ServerArchive? {
        let file = url(guildID: guildID)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ServerArchive.self, from: Data(contentsOf: file))
    }

    /// Just enough of an archive to list it in the sidebar without connecting to Discord.
    struct SavedServer: Hashable, Sendable, Identifiable, Decodable {
        var guildID: String
        var guildName: String
        var id: String { guildID }
    }

    /// Every server archive in the folder, sorted by name. Stats files, settings files, and unreadable archives are skipped.
    func savedServers() -> [SavedServer] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix("-awards.json") }
            .compactMap { try? JSONDecoder().decode(SavedServer.self, from: Data(contentsOf: $0)) }
            .sorted { $0.guildName.localizedStandardCompare($1.guildName) == .orderedAscending }
    }

    private func omittedURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-omitted.txt")
    }

    /// User IDs hidden from this server's results, one per line on disk.
    func omitted(guildID: String) -> Set<String> {
        guard let text = try? String(contentsOf: omittedURL(guildID: guildID), encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map(String.init))
    }

    func saveOmitted(_ userIDs: Set<String>, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try userIDs.sorted().joined(separator: "\n").write(to: omittedURL(guildID: guildID), atomically: true, encoding: .utf8)
    }

    private func omitFormerMembersURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-omit-former-members.txt")
    }

    /// Whether the host chose to hide people no longer in this server. On when the file exists.
    func omitsFormerMembers(guildID: String) -> Bool {
        FileManager.default.fileExists(atPath: omitFormerMembersURL(guildID: guildID).path)
    }

    func saveOmitsFormerMembers(_ omits: Bool, guildID: String) throws {
        let file = omitFormerMembersURL(guildID: guildID)
        if omits {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try "on".write(to: file, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func nsfwURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-nsfw.txt")
    }

    /// Channel IDs the host picked for the After Hours awards, one per line on disk.
    /// nil when the host never picked, so Discord's NSFW flags apply.
    func nsfwOverride(guildID: String) -> Set<String>? {
        guard let text = try? String(contentsOf: nsfwURL(guildID: guildID), encoding: .utf8) else { return nil }
        return Set(text.split(separator: "\n").map(String.init))
    }

    func saveNSFWOverride(_ channelIDs: Set<String>, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try channelIDs.sorted().joined(separator: "\n").write(to: nsfwURL(guildID: guildID), atomically: true, encoding: .utf8)
    }

    /// Goes back to Discord's NSFW flags.
    func clearNSFWOverride(guildID: String) throws {
        let file = nsfwURL(guildID: guildID)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Role IDs the host marked as games for Server Mosts, one per line on disk. Empty when none are picked.
    func gameRoleIDs(guildID: String) -> Set<String> {
        readIDs(at: directory.appending(path: "\(guildID)-game-roles.txt"))
    }

    func saveGameRoleIDs(_ roleIDs: Set<String>, guildID: String) throws {
        try saveIDs(roleIDs, at: directory.appending(path: "\(guildID)-game-roles.txt"))
    }

    /// Channel IDs left out of Server Mosts' Busiest chats, one per line on disk. Empty when nothing is excluded.
    func mostsExcludedChannelIDs(guildID: String) -> Set<String> {
        readIDs(at: directory.appending(path: "\(guildID)-mosts-excluded-channels.txt"))
    }

    func saveMostsExcludedChannelIDs(_ channelIDs: Set<String>, guildID: String) throws {
        try saveIDs(channelIDs, at: directory.appending(path: "\(guildID)-mosts-excluded-channels.txt"))
    }

    /// A set of IDs saved one per line. Empty when the file is missing.
    private func readIDs(at file: URL) -> Set<String> {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map(String.init))
    }

    private func saveIDs(_ ids: Set<String>, at file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ids.sorted().joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    private func likeRuleURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-like-rule.json")
    }

    /// What counts as a like for this server's Certified Banger and recap slides. All reactions when never saved.
    func likeRule(guildID: String) -> LikeRule {
        guard let data = try? Data(contentsOf: likeRuleURL(guildID: guildID)),
              let rule = try? JSONDecoder().decode(LikeRule.self, from: data) else { return LikeRule() }
        return rule
    }

    func saveLikeRule(_ rule: LikeRule, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(rule).write(to: likeRuleURL(guildID: guildID), options: .atomic)
    }

    private func winnerRolesURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-winner-roles.json")
    }

    /// This server's winner role switches and the role IDs found or made for it. Off when never saved.
    func winnerRoleSettings(guildID: String) -> WinnerRoleSettings {
        guard let data = try? Data(contentsOf: winnerRolesURL(guildID: guildID)),
              let settings = try? JSONDecoder().decode(WinnerRoleSettings.self, from: data) else { return WinnerRoleSettings() }
        return settings
    }

    func saveWinnerRoleSettings(_ settings: WinnerRoleSettings, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: winnerRolesURL(guildID: guildID), options: .atomic)
    }

    private func recapReleaseURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-recap-release.json")
    }

    /// This server's Release recaps switch, `!recap` channel, and where reading left off. Off when never saved.
    func recapRelease(guildID: String) -> RecapRelease {
        guard let data = try? Data(contentsOf: recapReleaseURL(guildID: guildID)),
              let release = try? JSONDecoder().decode(RecapRelease.self, from: data) else { return RecapRelease() }
        return release
    }

    func saveRecapRelease(_ release: RecapRelease, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(release).write(to: recapReleaseURL(guildID: guildID), options: .atomic)
    }

    private func awardSettingsURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-awards.json")
    }

    /// Which awards the host cuts or forces for this server. Defaults when never saved.
    func awardSettings(guildID: String) -> AwardSettings {
        guard let data = try? Data(contentsOf: awardSettingsURL(guildID: guildID)),
              let settings = try? JSONDecoder().decode(AwardSettings.self, from: data) else { return AwardSettings() }
        return settings
    }

    func saveAwardSettings(_ settings: AwardSettings, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(settings).write(to: awardSettingsURL(guildID: guildID), options: .atomic)
    }

    private func customAwardsURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-custom-awards.json")
    }

    /// The host's custom awards and renamed built-ins for this server. Empty when never saved.
    func customAwards(guildID: String) -> CustomAwardSettings {
        guard let data = try? Data(contentsOf: customAwardsURL(guildID: guildID)),
              let settings = try? JSONDecoder().decode(CustomAwardSettings.self, from: data) else { return CustomAwardSettings() }
        return settings
    }

    func saveCustomAwards(_ settings: CustomAwardSettings, guildID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: customAwardsURL(guildID: guildID), options: .atomic)
    }

    private func showHostURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-show-host.txt")
    }

    /// The user ID of whoever hosts this server's show; their messages never count as votes. Nil when nobody's picked.
    func showHostID(guildID: String) -> String? {
        readID(at: showHostURL(guildID: guildID))
    }

    /// Nil or blank clears the host, so nobody's votes are skipped.
    func saveShowHostID(_ userID: String?, guildID: String) throws {
        try saveID(userID, at: showHostURL(guildID: guildID))
    }

    /// Named for the single show channel that came before separate vote and post channels.
    private func voteChannelURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-show-channel.txt")
    }

    /// The channel whose messages are read as votes. Nil when none is picked.
    func voteChannelID(guildID: String) -> String? {
        readID(at: voteChannelURL(guildID: guildID))
    }

    /// Nil or blank clears the vote channel.
    func saveVoteChannelID(_ channelID: String?, guildID: String) throws {
        try saveID(channelID, at: voteChannelURL(guildID: guildID))
    }

    private func postChannelURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-post-channel.txt")
    }

    /// Written in place of a channel ID when the host picked None, so slides don't fall back to the vote channel.
    private static let noPostChannel = "none"

    /// The post channel the host picked: nil when they never picked one, `.some(nil)` when they picked None.
    func savedPostChannelID(guildID: String) -> String?? {
        guard let id = readID(at: postChannelURL(guildID: guildID)) else { return nil }
        return .some(id == Self.noPostChannel ? nil : id)
    }

    /// The channel stage slides are posted to: the vote channel until the host picks one. Nil when there's none.
    func postChannelID(guildID: String) -> String? {
        savedPostChannelID(guildID: guildID) ?? voteChannelID(guildID: guildID)
    }

    /// Nil or blank saves None: no slides are posted, even with a vote channel.
    func savePostChannelID(_ channelID: String?, guildID: String) throws {
        let id = channelID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try saveID(id.isEmpty ? Self.noPostChannel : id, at: postChannelURL(guildID: guildID))
    }

    private func postingPolicyURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-post-slides.txt")
    }

    /// Whether the bot posts stage slides to the post channel. Ask each time unless the host chose otherwise.
    func postingPolicy(guildID: String) -> PostingPolicy {
        readID(at: postingPolicyURL(guildID: guildID)).flatMap(PostingPolicy.init(rawValue:)) ?? .ask
    }

    /// Ask each time, the default, deletes the file.
    func savePostingPolicy(_ policy: PostingPolicy, guildID: String) throws {
        try saveID(policy == .ask ? nil : policy.rawValue, at: postingPolicyURL(guildID: guildID))
    }

    private func postAnimatedURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-post-animated.txt")
    }

    /// Whether slides and `!recap` replies that move are posted as animated GIFs. Off unless the host turned it on.
    func postsAnimatedImages(guildID: String) -> Bool {
        readID(at: postAnimatedURL(guildID: guildID)) == "on"
    }

    /// Off, the default, deletes the file.
    func savePostsAnimatedImages(_ on: Bool, guildID: String) throws {
        try saveID(on ? "on" : nil, at: postAnimatedURL(guildID: guildID))
    }

    private func maxAwardsURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-max-awards.txt")
    }

    /// The most awards one person can win in this server's show. Nil when there's no limit.
    func maxAwardsPerPerson(guildID: String) -> Int? {
        readID(at: maxAwardsURL(guildID: guildID)).flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Nil or zero (no limit) deletes the file.
    func saveMaxAwardsPerPerson(_ limit: Int?, guildID: String) throws {
        try saveID(limit.flatMap { $0 > 0 ? String($0) : nil }, at: maxAwardsURL(guildID: guildID))
    }

    private func rareSharesURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-rare-shares.txt")
    }

    /// When this server's rare awards show their share of the total, e.g. "atLeast 10". Always when nothing's saved.
    func rareShareRule(guildID: String) -> ShareOfTotal.RareRule {
        guard let parts = readID(at: rareSharesURL(guildID: guildID))?.split(separator: " "),
              let mode = parts.first.flatMap({ ShareOfTotal.RareRule.Mode(rawValue: String($0)) }) else { return ShareOfTotal.RareRule() }
        let minimum = parts.dropFirst().first.flatMap { Int($0) } ?? ShareOfTotal.RareRule.defaultMinimum
        return ShareOfTotal.RareRule(mode: mode, minimum: minimum)
    }

    /// The default rule deletes the file.
    func saveRareShareRule(_ rule: ShareOfTotal.RareRule, guildID: String) throws {
        try saveID(rule == ShareOfTotal.RareRule() ? nil : "\(rule.mode.rawValue) \(rule.minimum)", at: rareSharesURL(guildID: guildID))
    }

    /// A single ID saved in its own text file. Nil when the file is missing or blank.
    private func readID(at file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    /// Writes a single ID to its own file; nil or blank deletes the file.
    private func saveID(_ id: String?, at file: URL) throws {
        if let id, !id.isEmpty {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try id.write(to: file, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    func delete(guildID: String) throws {
        let file = url(guildID: guildID)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
