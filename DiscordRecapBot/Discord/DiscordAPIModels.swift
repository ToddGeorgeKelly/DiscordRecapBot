import Foundation

// Just the parts of Discord's API objects this app needs.
// Keys are decoded with `.convertFromSnakeCase`, so `global_name` becomes `globalName`.

nonisolated struct DiscordUser: Decodable, Sendable {
    var id: String
    var username: String
    var globalName: String?
    var avatar: String?
    var bot: Bool?
    /// Profile banner hash ("a_" when animated). Only `GET /users/{id}` sends it.
    var banner: String?
    /// The profile color as 0xRRGGBB. Only `GET /users/{id}` sends it.
    var accentColor: Int?
    /// The avatar decoration ("frame") they wear everywhere.
    var avatarDecorationData: DiscordDecoration?

    var displayName: String { globalName ?? username }
}

nonisolated struct DiscordGuild: Decodable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
}

nonisolated struct DiscordMember: Decodable, Sendable {
    var user: DiscordUser
    var nick: String?
    /// The member's server-specific avatar hash, if they set one.
    var avatar: String?
    /// IDs of the roles they hold, not including @everyone.
    var roles: [String]?
    /// A server-specific profile banner hash, used over their own banner.
    var banner: String?
    /// A server-specific avatar decoration, used over their own.
    var avatarDecorationData: DiscordDecoration?
}

/// An avatar decoration: its CDN asset ("a_" when animated) and the shop item it came from.
nonisolated struct DiscordDecoration: Decodable, Sendable {
    var asset: String
    var skuId: String?
}

nonisolated struct DiscordRole: Decodable, Sendable {
    var id: String
    var name: String
    var color: Int
    var position: Int
    /// Created by an integration, like a bot's own role. People can't be given these.
    var managed: Bool
    /// The role's permission bits as a decimal string, e.g. "268435456" for Manage Roles.
    var permissions: String? = nil
}

nonisolated struct DiscordChannel: Decodable, Sendable {
    struct ThreadMetadata: Decodable, Sendable {
        var archiveTimestamp: String
    }

    var id: String
    var name: String?
    var type: Int
    var parentId: String?
    var threadMetadata: ThreadMetadata?
    /// Age-restricted. Discord leaves it off threads; the scanner copies the parent's.
    var nsfw: Bool?

    /// Text-like channels whose message history can be read directly
    /// (text, voice text chat, announcement, threads, stage).
    var hasMessages: Bool { [0, 2, 5, 10, 11, 12, 13].contains(type) }
    /// Channels that can contain threads (text, announcement, forum, media).
    var hasThreads: Bool { [0, 5, 15, 16].contains(type) }
}

nonisolated struct DiscordThreadList: Decodable, Sendable {
    var threads: [DiscordChannel]
    var hasMore: Bool?
}

nonisolated struct DiscordMessage: Decodable, Sendable {
    /// `referenced_message` is a full message; only its author matters here.
    struct ReferencedMessage: Decodable, Sendable {
        var author: DiscordUser
    }

    struct Reaction: Decodable, Sendable {
        struct Emoji: Decodable, Sendable {
            var id: String?
            var name: String?
        }
        var count: Int
        var emoji: Emoji
    }

    /// Matches any JSON object; used where only the count matters.
    struct Anything: Decodable, Sendable {}

    struct Attachment: Decodable, Sendable {
        var filename: String?
        var contentType: String?
        /// The file's link. Signed, so it expires; not archived.
        var url: String?
    }

    struct Embed: Decodable, Sendable {
        /// A link preview's video or picture. Only read at show time, to play GIFs; not archived.
        struct Media: Decodable, Sendable {
            var url: String?
            /// Discord's own copy of a preview picture, which loads even when the original site blocks downloads.
            var proxyUrl: String?
        }
        var type: String?
        var url: String?
        /// A link preview's headline, like a YouTube video's name. Only read at show time; not archived.
        var title: String?
        /// A Tenor or Giphy preview's MP4.
        var video: Media?
        var thumbnail: Media?
        var image: Media?
    }

    /// The sender's server profile. Only some endpoints include it.
    struct Member: Decodable, Sendable {
        var nick: String?
    }

    var id: String
    var channelId: String
    /// 0 is a normal message, 19 a reply; the rest are system messages (joins, pins, boosts).
    var type: Int?
    var author: DiscordUser
    var member: Member?
    var content: String
    var timestamp: String?
    var editedTimestamp: String?
    var pinned: Bool?
    var mentions: [DiscordUser]?
    var attachments: [Attachment]?
    var embeds: [Embed]?
    var stickerItems: [Anything]?
    var reactions: [Reaction]?
    var referencedMessage: ReferencedMessage?
}

nonisolated struct DiscordErrorBody: Decodable, Sendable {
    var message: String?
    var retryAfter: Double?
}

nonisolated extension JSONDecoder {
    static var discord: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

nonisolated extension ArchivedUser {
    /// A message author or reactor; no nickname or server avatar is known from these.
    init(_ user: DiscordUser) {
        self.init(id: user.id, displayName: user.displayName, isBot: user.bot ?? false,
                  username: user.username, globalName: user.globalName, avatarHash: user.avatar,
                  decorationAsset: user.avatarDecorationData?.asset)
    }

    init(_ member: DiscordMember) {
        self.init(member.user)
        displayName = member.nick ?? member.user.displayName
        nickname = member.nick
        guildAvatarHash = member.avatar
        guildBannerHash = member.banner
        decorationAsset = member.avatarDecorationData?.asset ?? member.user.avatarDecorationData?.asset
    }
}

nonisolated extension ArchivedMessage {
    init(_ message: DiscordMessage) {
        self.init(
            id: message.id,
            channelID: message.channelId,
            authorID: message.author.id,
            timestamp: Snowflake.date(from: message.id) ?? .distantPast,
            content: message.content,
            attachmentCount: message.attachments?.count ?? 0,
            stickerCount: message.stickerItems?.count ?? 0,
            mentionedUserIDs: message.mentions?.map(\.id) ?? [],
            replyToAuthorID: message.referencedMessage?.author.id,
            isEdited: message.editedTimestamp != nil,
            isPinned: message.pinned ?? false,
            reactions: (message.reactions ?? []).map { reaction in
                let name = reaction.emoji.name ?? "?"
                if let id = reaction.emoji.id {
                    return ArchivedReaction(emoji: ":\(name):", emojiKey: "\(name):\(id)", count: reaction.count, userIDs: nil)
                }
                return ArchivedReaction(emoji: name, emojiKey: name, count: reaction.count, userIDs: nil)
            },
            attachments: (message.attachments ?? []).map { ArchivedAttachment(filename: $0.filename ?? "", contentType: $0.contentType) },
            embeds: (message.embeds ?? []).map { ArchivedEmbed(type: $0.type, url: $0.url) }
        )
    }
}
