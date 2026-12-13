import Foundation
import os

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
        return await download(url, to: file)
    }

    // MARK: Banners and decorations

    /// Where a banner or decoration (see `ProfileArt`) is cached, next to the avatars.
    func fileURL(for image: CDNImage) -> URL {
        directory.appending(path: image.fileName)
    }

    /// A banner's or decoration's bytes, from disk if cached, else downloaded and cached. Nil when the download fails.
    @concurrent func imageData(for image: CDNImage) async -> Data? {
        await download(image.url, to: fileURL(for: image))
    }

    /// A banner's or decoration's cached file, downloading it first if needed, for decoding animated frames.
    @concurrent func file(for image: CDNImage) async -> URL? {
        await imageData(for: image) == nil ? nil : fileURL(for: image)
    }

    /// Where the still picture of a banner or decoration is: a GIF's chosen frame (see `BannerStill`) is kept as a PNG
    /// next to it; anything else is its own still.
    func stillFileURL(for image: CDNImage) -> URL {
        guard image.fileName.hasSuffix(".gif") else { return fileURL(for: image) }
        return directory.appending(path: image.fileName.dropLast(".gif".count) + "-still.png")
    }

    /// The still picture's bytes if its file is on disk, without downloading. For a GIF whose still hasn't been picked
    /// yet, picks it from the cached GIF and saves it. Nil when it was never downloaded.
    func cachedStillData(for image: CDNImage) -> Data? {
        let stillFile = stillFileURL(for: image)
        if let still = try? Data(contentsOf: stillFile) { return still }
        guard stillFile != fileURL(for: image), let gif = try? Data(contentsOf: fileURL(for: image)),
              let still = BannerStill.png(fromAnimated: gif) else { return nil }
        try? still.write(to: stillFile, options: .atomic)
        return still
    }

    /// The still picture's bytes, downloading the image first if needed. Nil when the download fails.
    @concurrent func stillData(for image: CDNImage) async -> Data? {
        if let still = cachedStillData(for: image) { return still }
        guard await imageData(for: image) != nil else { return nil }
        return cachedStillData(for: image)
    }

    private func download(_ url: URL, to file: URL) async -> Data? {
        if let cached = try? Data(contentsOf: file) { return cached }
        guard let (data, response) = try? await transport.data(for: URLRequest(url: url)),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            profileLog.error("download failed: \(url.absoluteString, privacy: .public)")
            return nil
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }
}
