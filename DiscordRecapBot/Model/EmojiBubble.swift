import Foundation

/// The chat bubble with someone's top emoji (their most-used one, see `PersonalRecap.favorites`) that pops up by their
/// avatar: briefly when they win on the live stage, always in the posted image of that reveal, and on their `!recap`
/// slide. Bots can't read bios, so their favorite emoji speaks for them. Nobody without a top emoji gets one.
nonisolated struct EmojiBubble: Hashable, Sendable {
    var userID: String
    /// The emoji as people see it: "😭", or ":pog:" for a server emoji.
    var label: String
    /// The server emoji behind `label`, so its image can be drawn. Nil for Unicode (drawn as Twemoji).
    var custom: CustomEmoji?

    /// How long the bubble stays up on the live stage after the winner pops up.
    static let stageSeconds: Double = 3.5

    /// Nil when they have no top emoji.
    init?(userID: String, favorites: PersonalRecap.Favorites?) {
        guard let favorites, let label = favorites.emoji, !label.isEmpty, favorites.emojiCount > 0 else { return nil }
        self.userID = userID
        self.label = label
        custom = favorites.customEmoji
    }

    /// One bubble per person on a board row that has one: one for a lone winner, one each for a pair. None for
    /// server-wide rows (channels, emoji).
    static func bubbles(for entry: Leaderboard.Entry, favorites: [String: PersonalRecap.Favorites]) -> [EmojiBubble] {
        var seen = Set<String>()
        return entry.people.filter { seen.insert($0).inserted }.compactMap { EmojiBubble(userID: $0, favorites: favorites[$0]) }
    }

    /// Whether the bubble shows: always in a posted image (which has no time to pop it), else while it's popped up.
    static func isShown(isSnapshot: Bool, isPoppedUp: Bool) -> Bool {
        isSnapshot || isPoppedUp
    }
}

nonisolated extension PersonalRecap {
    /// The bubble beside their avatar on the slide. Nil when they have no top emoji.
    var emojiBubble: EmojiBubble? { EmojiBubble(userID: userID, favorites: favorites) }
}
