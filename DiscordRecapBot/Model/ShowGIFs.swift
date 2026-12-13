import Foundation

/// A message that posted a GIF. The archive keeps no playable media (Discord's file links expire, and a Tenor link
/// is a web page), so at show time the message is fetched again for fresh links.
nonisolated struct GIFSource: Hashable, Sendable {
    var channelID: String
    var messageID: String
}

/// One GIF the show can play, as counted by Server Mosts.
nonisolated struct GIFRef: Hashable, Sendable {
    /// The Server Mosts key, like `tenor:12345` or `file:party.gif`; `upload:<messageID>` for an unnamed upload.
    var key: String
    var label: String
    /// A lasting public link to post in chat so Discord plays it there (Tenor, Giphy, or a web .gif). Nil for uploads.
    var link: String?
    /// The first few messages that posted it, tried in order.
    var sources: [GIFSource]
}

/// The GIFs the two GIF slides play: Most-posted GIF's rows, and each person's go-to GIF for Reaction GIF Dispenser.
nonisolated struct ShowGIFs: Hashable, Sendable {
    /// By Server Mosts key, for the Most-posted GIF board's rows.
    var byKey: [String: GIFRef] = [:]
    /// Each person's most-posted GIF, by user ID.
    var byPerson: [String: GIFRef] = [:]
}

/// Finding a GIF's playable file.
nonisolated enum GIFMedia {
    enum Kind: Hashable, Sendable {
        /// Plays in a looping, muted video player (Tenor and Giphy previews are MP4s).
        case video
        /// A .gif (or a still), shown in an animating image view.
        case image

        init(url: URL) {
            self = ["mp4", "webm", "mov", "m4v"].contains(url.pathExtension.lowercased()) ? .video : .image
        }
    }

    /// Hosts whose file links are signed and expire, so they're fetched fresh from the message instead.
    private static let expiringHosts = ["discordapp.com", "discordapp.net", "discord.com"]

    /// A playable URL known without asking Discord: a Giphy ID, or a direct link to a GIF file that doesn't expire.
    static func directURL(for ref: GIFRef) -> URL? {
        if ref.key.hasPrefix("giphy:") {
            let id = ref.key.dropFirst("giphy:".count)
            guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            return URL(string: "https://media.giphy.com/media/\(id)/giphy.gif")
        }
        guard let link = ref.link, let url = URL(string: link), let host = url.host?.lowercased(),
              url.pathExtension.lowercased() == "gif",
              !expiringHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return url
    }

    /// The GIF's playable file in a freshly fetched copy of a message that posted it: the matching link preview's
    /// video (or its image), or the matching uploaded file. Nil when the message no longer has it.
    static func mediaURL(for ref: GIFRef, in message: DiscordMessage) -> URL? {
        let attachments = message.attachments ?? []
        func isGIF(_ file: DiscordMessage.Attachment) -> Bool {
            file.contentType == "image/gif" || file.filename?.lowercased().hasSuffix(".gif") == true
        }
        if ref.key.hasPrefix("file:") {
            let name = ref.key.dropFirst("file:".count)
            return attachments.first { $0.filename?.lowercased() == String(name) }?.url.flatMap(URL.init(string:))
        }
        if ref.key.hasPrefix("upload:") {
            return attachments.first(where: isGIF)?.url.flatMap(URL.init(string:))
        }
        for embed in message.embeds ?? [] {
            guard let url = embed.url, ServerMosts.gifKey(at: url, isPreview: embed.type == "gifv") == ref.key else { continue }
            if let media = embed.video?.url ?? embed.thumbnail?.url ?? embed.image?.url { return URL(string: media) }
        }
        return nil
    }
}
