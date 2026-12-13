import Foundation

/// What counts as a "like" on a message. Picked by the host per server; drives Certified Banger and each person's
/// most-liked message.
nonisolated struct LikeRule: Codable, Hashable, Sendable {
    enum Mode: String, Codable, CaseIterable, Sendable {
        /// Every reaction on the message, added up (Discord's counts, so self-reacts and bots' reactions count too).
        case allReactions
        /// Different people who reacted at all, not counting the author or bots. Needs a scan that read who reacted.
        case uniquePeople
        /// Only reactions with one of the host's chosen emoji, added up.
        case chosenEmoji

        /// A short name for pickers and the sidebar.
        var title: String {
            switch self {
            case .allReactions: "All reactions"
            case .uniquePeople: "People who reacted"
            case .chosenEmoji: "Like emoji"
            }
        }
    }

    /// The everyday "I like this" emoji, ready for when the host switches to chosen emoji.
    static let defaultEmoji = ["❤️", "👍", "🔥", "😂", "💯"]

    var mode: Mode = .allReactions
    /// For `.chosenEmoji`: emoji keys as `ArchivedReaction.emojiKey` has them ("😂", or "pog:123" for a custom emoji).
    var emoji: [String] = LikeRule.defaultEmoji

    init(mode: Mode = .allReactions, emoji: [String] = LikeRule.defaultEmoji) {
        self.mode = mode
        self.emoji = emoji
    }

    /// Missing keys fall back to the defaults.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .allReactions
        emoji = try container.decodeIfPresent([String].self, forKey: .emoji) ?? Self.defaultEmoji
    }

    /// Whether the archive knows who reacted, which `.uniquePeople` needs.
    static func canCountPeople(in archive: ServerArchive) -> Bool {
        archive.includesReactors && archive.messages.contains { $0.reactions.contains { $0.userIDs != nil } }
    }

    /// This rule as it can run on the archive: `.uniquePeople` becomes `.allReactions` when nobody's reactions were read.
    func effective(in archive: ServerArchive) -> LikeRule {
        guard mode == .uniquePeople, !Self.canCountPeople(in: archive) else { return self }
        var rule = self
        rule.mode = .allReactions
        return rule
    }

    /// The reactions that count: the chosen emoji for `.chosenEmoji`, otherwise all of them.
    func countedReactions(of message: ArchivedMessage) -> [ArchivedReaction] {
        guard mode == .chosenEmoji else { return message.reactions }
        let chosen = Set(emoji.map(Self.normalized))
        return message.reactions.filter { chosen.contains(Self.normalized($0.emojiKey)) || chosen.contains(Self.normalized($0.emoji)) }
    }

    /// The message's likes under this rule. `isBot` says which user IDs are bots.
    func likes(on message: ArchivedMessage, isBot: (String) -> Bool) -> Int {
        switch mode {
        case .allReactions, .chosenEmoji:
            return countedReactions(of: message).reduce(0) { $0 + $1.count }
        case .uniquePeople:
            let people = Set(message.reactions.flatMap { $0.userIDs ?? [] })
            return people.count { $0 != message.authorID && !isBot($0) }
        }
    }

    /// A count with this rule's unit: "3 reactions", "1 person", "2 likes".
    func countLabel(_ count: Int) -> String {
        let (one, many) = switch mode {
        case .allReactions: ("reaction", "reactions")
        case .uniquePeople: ("person", "people")
        case .chosenEmoji: ("like", "likes")
        }
        return "\(count.formatted()) \(count == 1 ? one : many)"
    }

    /// Emoji keys compare without the variation selector, since Discord sends "❤️" both with and without it.
    static func normalized(_ emoji: String) -> String {
        String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0 != "\u{FE0F}" }))
    }

    /// A reaction emoji the host can pick, with how often the server used it.
    struct ReactionOption: Identifiable, Hashable, Sendable {
        var key: String
        var emoji: String
        var count: Int
        var id: String { key }
    }

    /// Every reaction emoji in the archive, most used first (ties by key).
    static func reactionOptions(in archive: ServerArchive) -> [ReactionOption] {
        var options: [String: ReactionOption] = [:]
        for reaction in archive.messages.lazy.flatMap(\.reactions) {
            options[reaction.emojiKey, default: ReactionOption(key: reaction.emojiKey, emoji: reaction.emoji, count: 0)].count += reaction.count
        }
        return options.values.sorted { ($1.count, $0.key) < ($0.count, $1.key) }
    }
}

/// One message and its likes under the host's rule, ready to quote.
nonisolated struct LikedMessage: Identifiable, Hashable, Sendable {
    var id: String
    var channelID: String
    var authorID: String
    var authorName: String
    var timestamp: Date
    /// The text to show: mentions, channels, and custom emoji spelled out; a stand-in when there's no text.
    var quote: String
    var likes: Int
    /// The biggest counted reaction, as people see it ("😂" or ":pog:"). Nil in unique-people mode with no reactions left.
    var topReaction: String?
    /// The message has an image file or an image/GIF link preview (or a file an older archive didn't describe), so a
    /// fresh copy of it may have a picture to show (see `LikedImageCache`).
    var mayHaveImage = false

    /// What a message with a picture and no text quotes when the picture can't be shown.
    static let imageStandIn = "🖼️ An image"

    /// The text to put under the picture: the quote, or nil when the quote is only the picture's stand-in.
    var caption: String? {
        quote == Self.imageStandIn || quote.isEmpty ? nil : quote
    }

    /// The caption under its picture: a link preview's title in place of the bare link, else `caption`.
    func caption(linkTitle: String?) -> String? {
        linkTitle ?? caption
    }

    /// The quote for a message, with a stand-in like "🖼️ An image" when it has no text.
    static func quote(for message: ArchivedMessage, in archive: ServerArchive) -> String {
        let text = quote(message.content, in: archive).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        if message.attachmentCount > 0 || !message.attachments.isEmpty || !message.embeds.isEmpty { return imageStandIn }
        if message.stickerCount > 0 { return "🏷️ A sticker" }
        return ""
    }

    /// File extensions drawn as pictures.
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "avif"]

    /// Whether a file is a picture, by its type or else its extension.
    static func isImage(filename: String?, contentType: String?) -> Bool {
        if let contentType { return contentType.lowercased().hasPrefix("image/") }
        return imageExtensions.contains((filename.map { URL(filePath: $0).pathExtension } ?? "").lowercased())
    }

    /// Embed types that carry a picture: an image link, or a GIF (Tenor, Giphy) whose preview is a still.
    static let imageEmbedTypes: Set<String> = ["image", "gifv"]

    /// Link preview types (a YouTube video, a website's card) whose thumbnail shows for a message that's only a link.
    static let linkEmbedTypes: Set<String> = ["link", "video", "rich", "article"]

    /// Whether the text is only links (with a scheme, as Discord previews them; `<…>` too) and space. Anything else
    /// someone wrote is the joke, so their words show alone.
    static func isLinkOnly(_ content: String) -> Bool {
        let words = content.split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { $0.wholeMatch(of: /<?https?:\/\/[^\s<>]+>?/) != nil }
    }

    /// Whether a fresh copy of the message may have a picture to show: an image file, an image or GIF preview, or the
    /// thumbnail of a link preview when the message is only a link.
    static func mayHaveImage(_ message: ArchivedMessage) -> Bool {
        message.attachmentCount > message.attachments.count
            || message.attachments.contains { isImage(filename: $0.filename, contentType: $0.contentType) }
            || message.embeds.contains { imageEmbedTypes.contains($0.type ?? "") }
            || (isLinkOnly(message.content) && message.embeds.contains { linkEmbedTypes.contains($0.type ?? "") })
    }

    /// Discord's markup made readable: `<@id>` → "@Name", `<#id>` → "#channel", `<@&id>` → "@Role", `<:pog:123>` → ":pog:".
    static func quote(_ content: String, in archive: ServerArchive) -> String {
        content
            .replacing(/<@!?(\d+|[a-z]+)>/) { match in
                archive.users[String(match.output.1)].map { "@" + $0.displayName } ?? "@someone"
            }
            .replacing(/<@&(\w+)>/) { match in
                archive.roles?.first { $0.id == match.output.1 }.map { "@" + $0.name } ?? "@role"
            }
            .replacing(/<#(\w+)>/) { match in
                archive.channels.first { $0.id == match.output.1 }.map { "#" + $0.name } ?? "#channel"
            }
            .replacing(/<a?:(\w+):\d+>/) { match in ":\(match.output.1):" }
    }
}

/// Every liked message in a server, most liked first, under the host's like rule.
nonisolated struct MostLiked: Hashable, Sendable {
    /// The board behind Certified Banger. Built here rather than in `RecapStats` because it follows the host's rule.
    static let boardID = "mostLikedMessages"
    /// How many messages the board keeps.
    static let boardLength = 50

    /// The rule as applied (unique people falls back to all reactions when the scan didn't read reactors).
    private(set) var rule = LikeRule()
    /// Messages with at least one like: most first, then earliest, then by ID.
    private var ranked: [LikedMessage] = []
    private var indexByID: [String: Int] = [:]

    init() {}

    /// Bots' messages never rank. Messages in `excludedChannels` (the NSFW channels, so a public quote stays clean) don't either.
    init(archive: ServerArchive, rule: LikeRule, excludedChannels: Set<String> = []) {
        let rule = rule.effective(in: archive)
        self.rule = rule
        func isBot(_ id: String) -> Bool { archive.users[id]?.isBot == true }
        ranked = archive.messages.compactMap { message -> LikedMessage? in
            guard !isBot(message.authorID), !excludedChannels.contains(message.channelID) else { return nil }
            let likes = rule.likes(on: message, isBot: isBot)
            guard likes > 0 else { return nil }
            var top: ArchivedReaction?
            for reaction in rule.countedReactions(of: message) where reaction.count > (top?.count ?? 0) { top = reaction }
            return LikedMessage(id: message.id, channelID: message.channelID, authorID: message.authorID,
                                authorName: archive.users[message.authorID]?.displayName ?? "Unknown (\(message.authorID.suffix(4)))",
                                timestamp: message.timestamp, quote: LikedMessage.quote(for: message, in: archive),
                                likes: likes, topReaction: top?.emoji, mayHaveImage: LikedMessage.mayHaveImage(message))
        }
        .sorted { ($1.likes, $0.timestamp, $0.id) < ($0.likes, $1.timestamp, $1.id) }
        indexByID = Dictionary(ranked.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    /// The most-liked messages, leaving out `hidden` people's.
    func top(_ limit: Int = 3, hiding hidden: Set<String> = []) -> [LikedMessage] {
        Array(ranked.lazy.filter { !hidden.contains($0.authorID) }.prefix(limit))
    }

    /// This person's most-liked message under the host's rule, or nil when none of theirs got a like.
    func mostLikedMessage(by userID: String) -> LikedMessage? {
        ranked.first { $0.authorID == userID }
    }

    /// A ranked message by its ID.
    func message(id: String) -> LikedMessage? {
        indexByID[id].map { ranked[$0] }
    }

    /// Certified Banger's board: one row per message, about its author. When one person's messages tie for the top,
    /// only their earliest stays, so a tie is between people.
    var board: Leaderboard {
        let best = ranked.first?.likes
        var topAuthors: Set<String> = []
        let entries = ranked
            .filter { message in message.likes != best || topAuthors.insert(message.authorID).inserted }
            .prefix(Self.boardLength)
            .map { message in
                Leaderboard.Entry(id: message.id, label: message.authorName, value: Double(message.likes), detail: message.quote,
                                  people: [message.authorID])
            }
        return Leaderboard(id: Self.boardID, title: "Most-liked messages",
                           blurb: "Single messages with the most likes, counted the way you picked on the Likes page.",
                           category: .reactions, entries: Array(entries))
    }
}
