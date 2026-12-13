import Foundation

/// The picture to show for a liked message: the first image file, else the still of an image or GIF link preview,
/// plus how many more pictures the message has (the "+N" badge).
nonisolated struct LikedImage: Hashable, Sendable {
    var url: URL
    var moreCount: Int

    /// Picks the picture from a freshly fetched message, whose file links are signed and still good. Nil when it has none.
    static func pick(from message: DiscordMessage) -> LikedImage? {
        let files = (message.attachments ?? [])
            .filter { LikedMessage.isImage(filename: $0.filename, contentType: $0.contentType) }
            .compactMap { $0.url.flatMap(URL.init(string:)) }
        let previews = (message.embeds ?? [])
            .filter { LikedMessage.imageEmbedTypes.contains($0.type ?? "") }
            .compactMap { embed -> URL? in
                // The still: Discord's copy first, then the original; an image link with no preview is the picture itself.
                let link = [embed.thumbnail?.proxyUrl, embed.image?.proxyUrl, embed.thumbnail?.url, embed.image?.url,
                            embed.type == "image" ? embed.url : nil]
                return link.lazy.compactMap { $0.flatMap(URL.init(string:)) }.first
            }
        let pictures = files + previews
        guard let first = pictures.first else { return nil }
        return LikedImage(url: first, moreCount: pictures.count - 1)
    }
}

/// Downloads the pictures in liked messages once and keeps them on disk next to the archives, keyed by message ID, so the
/// stage, sidebar, and posted slides can draw them (a snapshot reads them straight from disk). The archive doesn't keep
/// file links (they expire), so each message is fetched again from Discord for fresh ones. A message found to have no
/// picture is remembered too; failed fetches and downloads aren't, so they're tried again later.
nonisolated struct LikedImageCache: Sendable {
    typealias FetchMessage = @Sendable (_ channelID: String, _ messageID: String) async throws -> DiscordMessage

    /// A downloaded picture and how many more the message has.
    struct Cached: Hashable, Sendable {
        var file: URL
        var moreCount: Int
    }

    /// What's saved next to the picture: its file name (nil when the message turned out to have none) and the extra count.
    private struct Info: Codable {
        var fileName: String?
        var moreCount: Int
    }

    let directory: URL
    var transport: HTTPTransport = URLSessionTransport()
    /// Nil without a bot token: nothing can be fetched, so messages show their text.
    var fetchMessage: FetchMessage?

    static let standardDirectory = ArchiveStore.standard.directory.appending(path: "Liked Images")

    /// Message IDs are snowflakes; anything else can't name a file.
    private static func isSafe(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private func infoURL(for id: String) -> URL {
        directory.appending(path: id + ".json")
    }

    private func info(for id: String) -> Info? {
        guard Self.isSafe(id), let data = try? Data(contentsOf: infoURL(for: id)) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: data)
    }

    /// The message's picture if it's already downloaded, read from disk right now. Nil otherwise.
    func cached(for message: LikedMessage) -> Cached? {
        guard let info = info(for: message.id), let name = info.fileName else { return nil }
        let file = directory.appending(path: name)
        return FileManager.default.fileExists(atPath: file.path) ? Cached(file: file, moreCount: info.moreCount) : nil
    }

    /// The message's picture, from disk if downloaded, else fetched fresh and downloaded. Nil when the message can't
    /// have one, has none, or the fetch or download fails.
    @concurrent func image(for message: LikedMessage) async -> Cached? {
        guard message.mayHaveImage, Self.isSafe(message.id) else { return nil }
        if let info = info(for: message.id) { return info.fileName == nil ? nil : cached(for: message) }
        guard let fetchMessage,
              let fresh = try? await fetchMessage(message.channelID, message.id) else { return nil }
        guard let picture = LikedImage.pick(from: fresh) else {
            save(Info(fileName: nil, moreCount: 0), for: message.id)
            return nil
        }
        guard let (data, response) = try? await transport.data(for: URLRequest(url: picture.url)),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        return store(data, pathExtension: picture.url.pathExtension, moreCount: picture.moreCount, for: message)
    }

    /// Saves a message's downloaded picture. Nil when it can't be written or the ID can't name a file.
    func store(_ data: Data, pathExtension: String, moreCount: Int, for message: LikedMessage) -> Cached? {
        guard Self.isSafe(message.id) else { return nil }
        let found = pathExtension.lowercased()
        let name = message.id + "." + (LikedMessage.imageExtensions.contains(found) ? found : "img")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appending(path: name), options: .atomic)
        } catch {
            return nil
        }
        save(Info(fileName: name, moreCount: moreCount), for: message.id)
        return cached(for: message)
    }

    /// Downloads every message's picture that isn't on disk yet, one at a time so Discord isn't asked for many messages at once.
    @concurrent func prefetch(_ messages: [LikedMessage]) async {
        var seen = Set<String>()
        for message in messages where seen.insert(message.id).inserted {
            if Task.isCancelled { return }
            _ = await image(for: message)
        }
    }

    private func save(_ info: Info, for id: String) {
        guard let data = try? JSONEncoder().encode(info) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: infoURL(for: id), options: .atomic)
    }
}
