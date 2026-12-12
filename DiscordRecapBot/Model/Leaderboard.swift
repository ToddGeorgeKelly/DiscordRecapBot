import Foundation

/// One ranked list, e.g. "Most messages sent". Entries are sorted highest first.
nonisolated struct Leaderboard: Identifiable, Hashable, Sendable {
    enum Category: String, CaseIterable, Sendable {
        case activity = "Activity"
        case reactions = "Reactions"
        case style = "Style"
        case timing = "Timing"
        case pairs = "Pairs"
        case server = "Server-wide"
        /// Boards behind the host's custom awards.
        case houseRules = "House Rules"
        /// NSFW-channel boards behind the 🔞 After Hours awards. Kept out of Raw Stats.
        case afterHours = "After Hours"
        /// Server Mosts: the server's favorite emoji, games, chats, sites, and so on. Kept out of Raw Stats.
        case mosts = "Server Mosts"
    }

    struct Entry: Identifiable, Hashable, Sendable {
        /// User ID, channel ID, emoji, etc. Unique within a leaderboard.
        var id: String
        var label: String
        var value: Double
        var detail: String?
        /// User IDs this row is about (one person, a duo, or a message's author). Empty for server-wide rows.
        var people: [String] = []
    }

    var id: String
    var title: String
    var blurb: String
    var category: Category
    var entries: [Entry]

    enum Order: String, CaseIterable, Sendable {
        case most = "Most", least = "Least"
    }

    /// The board without rows about any of these people. Everyone else keeps their value; ranks close up.
    func omitting(_ userIDs: Set<String>) -> Leaderboard {
        var board = self
        board.entries.removeAll { !userIDs.isDisjoint(with: $0.people) }
        return board
    }

    /// Entries in display order with their rank on the full board.
    /// Hiding zeros drops those rows but leaves everyone else's rank as it was.
    func ranked(order: Order, hidingZeros: Bool) -> [(rank: Int, entry: Entry)] {
        let numbered = entries.enumerated()
            .map { (rank: $0.offset + 1, entry: $0.element) }
            .filter { !hidingZeros || $0.entry.value != 0 }
        return order == .most ? numbered : numbered.reversed()
    }
}
