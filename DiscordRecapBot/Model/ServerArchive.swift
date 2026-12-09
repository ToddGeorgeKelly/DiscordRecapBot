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
}

nonisolated struct ArchivedUser: Codable, Hashable, Sendable {
    var id: String
    var displayName: String
    var isBot: Bool
}

nonisolated struct ArchivedChannel: Codable, Hashable, Sendable, Identifiable {
    enum Status: String, Codable, Sendable {
        case pending, complete, noAccess
    }

    var id: String
    var name: String
    var status: Status
    var messageCount = 0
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
