import Foundation

/// Everything collected from one server scan. Saved to disk as JSON so a scan
/// only has to happen once and can resume where it left off.
nonisolated struct ServerArchive: Codable, Sendable {
    var guildID: String
    var guildName: String
    var rangeStart: Date
    var rangeEnd: Date
    var users: [String: ArchivedUser] = [:]
    var channels: [ArchivedChannel] = []
    var messages: [ArchivedMessage] = []
    /// Whether "who reacted" was collected for each reaction (costs extra API calls).
    var includesReactors = true
    var lastUpdated = Date()
    /// Who was in the server at the last scan that could list members; nil if no scan could (or the archive predates this).
    var memberIDs: Set<String>?
    /// The server's own roles, highest first (no @everyone or bot roles). Nil until a scan or role refresh records them.
    var roles: [ArchivedRole]?
    /// Each member's role IDs, from the same member list as `memberIDs`. Nil until recorded.
    var memberRoleIDs: [String: [String]]?

    /// People seen in the archive who have since left, been kicked, or been banned. Empty when membership is unknown.
    var formerMemberIDs: Set<String> {
        guard let memberIDs else { return [] }
        return Set(users.keys).subtracting(memberIDs)
    }

    /// Channels the After Hours awards read from: the host's picks for this server if any,
    /// otherwise the ones Discord marks as age-restricted.
    func nsfwChannelIDs(override: Set<String>?) -> Set<String> {
        override ?? Set(channels.filter(\.isNSFW).map(\.id))
    }
}

/// A server role, e.g. one per game. `color` is Discord's RGB integer (0 means no color).
nonisolated struct ArchivedRole: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var color: Int
    var position: Int
}

nonisolated struct ArchivedUser: Codable, Hashable, Sendable {
    var id: String
    /// The server nickname if any, else the Discord display name, else the username.
    var displayName: String
    var isBot: Bool
    // Profile details for matching typed votes and drawing avatars. Missing from older archives (nil until a rescan).
    var username: String?
    /// The account-wide display name, which a server nickname hides from `displayName`.
    var globalName: String?
    var nickname: String?
    var avatarHash: String?
    /// A server-specific avatar, used over `avatarHash` when set.
    var guildAvatarHash: String?
    /// A server-specific profile banner, used over their own (which is fetched separately, see `ProfileCache`).
    var guildBannerHash: String?
    /// The avatar decoration ("frame") they wear here: the server one if set, else their own.
    var decorationAsset: String?

    /// Every name chat might type for this person, display name first, without repeats.
    var names: [String] {
        var names: [String] = []
        for name in [displayName, username, globalName, nickname].compactMap(\.self) where !names.contains(name) {
            names.append(name)
        }
        return names
    }
}

nonisolated struct ArchivedChannel: Codable, Hashable, Sendable, Identifiable {
    enum Status: String, Codable, Sendable {
        case pending, complete, noAccess
    }

    var id: String
    var name: String
    var status: Status
    var messageCount = 0
    /// Discord's age-restricted flag (threads inherit their parent's). Missing from older archives, so it decodes as false.
    var isNSFW = false

    private enum CodingKeys: String, CodingKey {
        case id, name, status, messageCount, isNSFW
    }
}

/// Written by hand so archives saved before `isNSFW` existed still load.
extension ArchivedChannel {
    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        status = try container.decode(Status.self, forKey: .status)
        messageCount = try container.decode(Int.self, forKey: .messageCount)
        isNSFW = try container.decodeIfPresent(Bool.self, forKey: .isNSFW) ?? false
    }
}

nonisolated struct ArchivedMessage: Codable, Hashable, Sendable {
    var id: String
    var channelID: String
    var authorID: String
    var timestamp: Date
    var content: String
    var attachmentCount: Int
    var stickerCount: Int
    var mentionedUserIDs: [String]
    var replyToAuthorID: String?
    var isEdited: Bool
    var isPinned: Bool
    var reactions: [ArchivedReaction]
    /// File names and types, used to spot images and GIFs.
    var attachments: [ArchivedAttachment] = []
    /// Link previews Discord generated (a Tenor link becomes a "gifv" embed).
    var embeds: [ArchivedEmbed] = []
}

nonisolated struct ArchivedAttachment: Codable, Hashable, Sendable {
    var filename: String
    var contentType: String?
}

nonisolated struct ArchivedEmbed: Codable, Hashable, Sendable {
    /// Discord's embed type: "image", "gifv", "video", "rich", "link", …
    var type: String?
    var url: String?
}

nonisolated struct ArchivedReaction: Codable, Hashable, Sendable {
    /// What to show people, e.g. "😂" or ":pog:".
    var emoji: String
    /// What the API expects in URLs, e.g. "😂" or "pog:123".
    var emojiKey: String
    var count: Int
    /// Who reacted; nil when reactors weren't fetched.
    var userIDs: [String]?
}
