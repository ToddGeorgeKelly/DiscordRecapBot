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
    }

    struct Entry: Identifiable, Hashable, Sendable {
        /// User ID, channel ID, emoji, etc. Unique within a leaderboard.
        var id: String
        var label: String
        var value: Double
        var detail: String?
    }

    var id: String
    var title: String
    var blurb: String
    var category: Category
    var entries: [Entry]
}
