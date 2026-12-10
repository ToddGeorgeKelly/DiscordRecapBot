import Foundation

/// Downloads people's avatars from Discord's CDN once and keeps them on disk, next to the archives,
/// so the stage can draw them offline. The CDN is public, so no bot token is sent.
nonisolated struct AvatarCache: Sendable {
    let directory: URL
    var transport: HTTPTransport = URLSessionTransport()

    static let standard = AvatarCache(directory: ArchiveStore.standard.directory.appending(path: "Avatars"))

    /// The hash to draw: the server avatar if they set one, else their own. Nil when they have neither
    /// (or the hash isn't a plain Discord hash, so it can't escape the cache folder).
    private static func hash(for user: ArchivedUser) -> String? {
        guard let hash = user.guildAvatarHash ?? user.avatarHash, !hash.isEmpty,
              hash.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        return hash
    }

    /// Where Discord serves this person's avatar in this server, 256 px square. Nil when they have none.
    static func url(for user: ArchivedUser, guildID: String, size: Int = 256) -> URL? {
        guard let hash = hash(for: user) else { return nil }
        let path = user.guildAvatarHash == nil
            ? "avatars/\(user.id)/\(hash).png"
            : "guilds/\(guildID)/users/\(user.id)/avatars/\(hash).png"
        return URL(string: "https://cdn.discordapp.com/\(path)?size=\(size)")
    }

    /// The cached file, named by user and hash so a new avatar gets a new file.
    func fileURL(for user: ArchivedUser) -> URL? {
        Self.hash(for: user).map { directory.appending(path: "\(user.id)-\($0).png") }
    }

    /// The avatar's image bytes, from disk if cached, else downloaded and cached. Nil when there's no avatar
    /// or the download fails; failures aren't remembered, so the next call tries again.
    @concurrent func imageData(for user: ArchivedUser, guildID: String) async -> Data? {
        guard let file = fileURL(for: user), let url = Self.url(for: user, guildID: guildID) else { return nil }
        if let cached = try? Data(contentsOf: file) { return cached }
        guard let (data, response) = try? await transport.data(for: URLRequest(url: url)),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }
}
