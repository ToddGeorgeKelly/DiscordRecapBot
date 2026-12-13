import Foundation

/// The messages behind the message awards: Accidental Poet, Pangram and Palindrome, Keyboard Smash, Nice., Make a Wish,
/// Talking to Myself, and Jinx!. The award page lists every match; the stage quotes one.
/// Counted the same way as their boards in `RecapStats`, so a person's matches add up to their number.
nonisolated struct AwardExamples: Hashable, Sendable {

    /// One matching message, ready to show.
    struct Example: Identifiable, Hashable, Sendable {
        var messageID: String
        /// The author, or both people for a jinx (sorted by ID).
        var people: [String]
        /// The message on one line, with mentions, channels, and custom emoji as names. Empty for a message with no text.
        var text: String
        var channelID: String
        /// "#general".
        var channel: String
        var date: Date
        /// Reactions on the message (both messages, for a jinx). Picks the quote.
        var reactions: Int
        var id: String { messageID }
    }

    /// Boards whose number is a count of matching messages.
    static let boardIDs: [String] = ["haikus", "pangrams", "palindromes", "keyboardSmashes", "nice", "wishes", "selfReplies", "jinxes"]

    /// Messages in these channels are listed on the award page but never quoted on stage, since these awards
    /// aren't After Hours ones.
    var nsfwChannels: Set<String> = []

    /// Board ID → people key → matches, oldest first.
    private var byBoard: [String: [String: [Example]]] = [:]

    init() {}

    /// `timeZone` decides which messages were sent at 11:11, as on the boards.
    init(archive: ServerArchive, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let channelNames = Dictionary(archive.channels.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let roleNames = Dictionary((archive.roles ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        func example(_ message: ArchivedMessage, people: [String], text: String? = nil, reactions: Int? = nil) -> Example {
            Example(messageID: message.id, people: people.sorted(),
                    text: text ?? Self.readable(message.content, users: archive.users, channels: channelNames, roles: roleNames),
                    channelID: message.channelID, channel: "#" + (channelNames[message.channelID] ?? message.channelID),
                    date: message.timestamp, reactions: reactions ?? Self.reactionCount(message))
        }
        func add(_ boardID: String, _ example: Example) {
            byBoard[boardID, default: [:]][Self.key(example.people), default: []].append(example)
        }

        let ordered = archive.messages
            .filter { archive.users[$0.authorID]?.isBot != true }
            .sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
        for message in ordered {
            let content = message.content
            let author = [message.authorID]
            if let lines = Haiku.lines(in: content) {
                add("haikus", example(message, people: author, text: lines.joined(separator: " / ")))
            }
            if Wordplay.isPangram(content) { add("pangrams", example(message, people: author)) }
            if Wordplay.isPalindrome(content) { add("palindromes", example(message, people: author)) }
            if Wordplay.isKeyboardSmash(content) { add("keyboardSmashes", example(message, people: author)) }
            if Wordplay.isNice(content) { add("nice", example(message, people: author)) }
            let time = calendar.dateComponents([.hour, .minute], from: message.timestamp)
            if time.hour.map({ $0 % 12 == 11 }) == true && time.minute == 11 { add("wishes", example(message, people: author)) }
            if message.replyToAuthorID == message.authorID { add("selfReplies", example(message, people: author)) }
        }

        let jinxes = RecapStats.jinxes(in: archive).sorted { ($0.later.timestamp, $0.later.id) < ($1.later.timestamp, $1.later.id) }
        for jinx in jinxes {
            add("jinxes", example(jinx.later, people: [jinx.earlier.authorID, jinx.later.authorID],
                                  reactions: Self.reactionCount(jinx.earlier) + Self.reactionCount(jinx.later)))
        }
    }

    /// Every match by this row's person (or pair), oldest first. Empty for boards that aren't message awards.
    func matches(boardID: String, for entry: Leaderboard.Entry) -> [Example] {
        byBoard[boardID]?[Self.key(entry.people)] ?? []
    }

    /// The match to quote on stage: the most-reacted one with text, outside NSFW channels; ties go to the most recent.
    func quote(boardID: String, for entry: Leaderboard.Entry) -> Example? {
        matches(boardID: boardID, for: entry)
            .filter { !$0.text.isEmpty && !isNSFW($0) }
            .max { ($0.reactions, $0.date, $0.messageID) < ($1.reactions, $1.date, $1.messageID) }
    }

    func isNSFW(_ example: Example) -> Bool {
        nsfwChannels.contains(example.channelID)
    }

    /// The text cut to at most `limit` characters, ellipsis included: at the last word break when there's one
    /// in the second half, without trailing punctuation, and ending in "…".
    static func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let room = max(limit - 1, 1)
        var cut = String(text.prefix(room))
        let endsAtWord = text.dropFirst(room).first?.isWhitespace == true
        if !endsAtWord, let space = cut.lastIndex(where: \.isWhitespace), cut.distance(from: cut.startIndex, to: space) >= room / 2 {
            cut = String(cut[..<space])
        }
        while let last = cut.last, last.isPunctuation || last.isWhitespace { cut.removeLast() }
        return cut + "…"
    }

    // MARK: Helpers

    private static func key(_ people: [String]) -> String {
        people.sorted().joined(separator: "|")
    }

    private static func reactionCount(_ message: ArchivedMessage) -> Int {
        message.reactions.reduce(0) { $0 + $1.count }
    }

    private static let userMention = /<@!?([^<>\s&!]+)>/
    private static let roleMention = /<@&([^<>\s]+)>/
    private static let channelMention = /<#([^<>\s]+)>/
    private static let customEmoji = /<a?:(\w+):\d+>/

    /// Discord's markup as people see it, all on one line.
    private static func readable(_ content: String, users: [String: ArchivedUser], channels: [String: String],
                                 roles: [String: String]) -> String {
        content
            .replacing(roleMention) { "@" + (roles[String($0.1)] ?? "role") }
            .replacing(userMention) { "@" + (users[String($0.1)]?.displayName ?? "someone") }
            .replacing(channelMention) { "#" + (channels[String($0.1)] ?? "channel") }
            .replacing(customEmoji) { ":\($0.1):" }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
