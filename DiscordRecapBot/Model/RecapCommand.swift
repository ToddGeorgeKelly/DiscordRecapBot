import Foundation

/// The `!recap` chat command: anyone types it in the channel the host picked, and the bot replies with their slide.
nonisolated enum RecapCommand {
    static let trigger = "!recap"
    /// What someone with no recap gets: the same for the quiet, bots, and people the host omitted, so nobody learns they were left out.
    static let noRecapReply = "No recap for you this year — not enough activity in 2026."
    /// One reply per person per this many seconds; more requests in between are ignored.
    static let cooldown: TimeInterval = 60
    /// Reopening the app answers requests made while it was closed, up to this many seconds back.
    static let resumeWindow: TimeInterval = 3600

    /// Whether a message asks for a recap: `!recap` alone, in any case, spaces around it ignored.
    static func matches(_ content: String) -> Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trigger
    }
}

/// The Recaps page's Release recaps switch and channel, and where reading left off. Saved per server. Off by default:
/// nobody can use `!recap` until the host releases it with a channel picked.
nonisolated struct RecapRelease: Codable, Equatable, Sendable {
    var isReleased = false
    var channelID: String?
    /// The newest message read in the channel, so each request is answered once, even across restarts.
    var cursor: String?

    /// The channel to read for requests. Nil while the switch is off or no channel is picked.
    var pollingChannelID: String? { isReleased ? channelID : nil }

    /// Flipping the switch on starts reading from now, so requests from before the release aren't answered in a flood.
    mutating func setReleased(_ released: Bool, now: Date) {
        if released, !isReleased { cursor = Snowflake.id(for: now) }
        isReleased = released
    }

    /// Another channel starts afresh from now.
    mutating func setChannel(_ channelID: String?, now: Date) {
        guard channelID != self.channelID else { return }
        self.channelID = channelID
        cursor = isReleased && channelID != nil ? Snowflake.id(for: now) : nil
    }

    /// Where reading picks up when the app opens with the switch on: the saved cursor, but no more than `resumeWindow` back.
    func startCursor(now: Date) -> String {
        let earliest = Snowflake.id(for: now.addingTimeInterval(-RecapCommand.resumeWindow))
        guard let cursor else { return Snowflake.id(for: now) }
        return (UInt64(cursor) ?? 0) > (UInt64(earliest) ?? 0) ? cursor : earliest
    }
}

/// Someone asking for their recap.
nonisolated struct RecapRequest: Equatable, Sendable {
    var messageID: String
    var userID: String
    /// Server nickname, else Discord display name, else username.
    var name: String
    var date: Date
}

/// Picks `!recap` requests out of the channel's new messages: from people only, each message once, oldest first,
/// and one reply per person per cooldown.
nonisolated struct RecapInbox: Sendable {
    /// Reads start after this message ID.
    private(set) var cursor: String
    /// Messages from people that came through with no text: the bot's Message Content intent is off.
    private(set) var emptyMessages = 0
    /// The bot's own user ID, when known. Bots are skipped anyway; this makes sure the bot never answers itself.
    var selfID: String?
    private var lastAnswered: [String: Date] = [:]

    init(cursor: String, selfID: String? = nil) {
        self.cursor = cursor
        self.selfID = selfID
    }

    /// Advances the cursor past `messages` and returns the requests among the ones not seen before.
    mutating func take(_ messages: [DiscordMessage]) -> [RecapRequest] {
        let start = UInt64(cursor) ?? 0
        let new = messages
            .filter { (UInt64($0.id) ?? 0) > start }
            .sorted { (UInt64($0.id) ?? 0) < (UInt64($1.id) ?? 0) }
        if let last = new.last { cursor = last.id }
        let chat = new.filter { $0.author.bot != true && $0.author.id != selfID && [0, 19].contains($0.type ?? 0) }
        emptyMessages += chat.count { $0.content.isEmpty && ($0.stickerItems ?? []).isEmpty }
        return chat.filter { RecapCommand.matches($0.content) }.map { message in
            RecapRequest(messageID: message.id, userID: message.author.id,
                         name: message.member?.nick ?? message.author.displayName,
                         date: Snowflake.date(from: message.id) ?? .now)
        }
    }

    /// Whether to answer this request: not if the same person was answered within the cooldown. Records the answer.
    mutating func allow(_ request: RecapRequest) -> Bool {
        if let last = lastAnswered[request.userID], request.date.timeIntervalSince(last) < RecapCommand.cooldown { return false }
        lastAnswered[request.userID] = request.date
        return true
    }
}
