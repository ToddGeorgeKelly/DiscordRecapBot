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

    /// Every server archive in the folder, sorted by name. Stats files and unreadable archives are skipped.
    func savedServers() -> [SavedServer] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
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

    func delete(guildID: String) throws {
        let file = url(guildID: guildID)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
