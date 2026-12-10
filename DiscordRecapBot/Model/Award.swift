import Foundation

/// A year-end award, decided by the top (or bottom) of one leaderboard.
nonisolated struct Award: Identifiable, Hashable, Sendable {
    enum Pick: Sendable {
        /// Goes to whoever is highest on the board.
        case most
        /// Goes to whoever is lowest on the board, not counting zeros.
        case least
    }

    var id: String
    var emoji: String
    var name: String
    /// What it's for, e.g. "Most messages sent".
    var goesTo: String
    var boardID: String
    var pick: Pick = .most
    /// A board of individual messages to show under the ranking, for awards that rank by an average.
    var singleMessageBoardID: String? = nil

    /// The winning entry, or nil when nobody qualifies.
    /// Both kinds skip zeros: "least" goes to the lowest person who did it at all.
    func winner(in boards: [Leaderboard]) -> Leaderboard.Entry? {
        guard let board = boards.first(where: { $0.id == boardID }) else { return nil }
        switch pick {
        case .most: return board.entries.first.flatMap { $0.value > 0 ? $0 : nil }
        case .least: return board.entries.last { $0.value > 0 }
        }
    }

    static let all: [Award] = [
        Award(id: "yapper", emoji: "🗣️", name: "Certified Yapper", goesTo: "Most messages sent", boardID: "messages"),
        Award(id: "novelist", emoji: "📜", name: "The Novelist", goesTo: "Longest average message", boardID: "averageLength",
              singleMessageBoardID: "longestMessages"),
        Award(id: "few_words", emoji: "🤐", name: "Few Words Needed", goesTo: "Shortest average message", boardID: "averageLength", pick: .least),
        Award(id: "night_owl", emoji: "🦉", name: "Night Owl", goesTo: "Most messages between midnight and 5 AM", boardID: "nightOwl"),
        Award(id: "early_bird", emoji: "🐦", name: "Early Bird", goesTo: "Most messages between 5 and 8 AM", boardID: "earlyBird"),
        Award(id: "hard_at_work", emoji: "💼", name: "Definitely Working Hard", goesTo: "Most messages Monday to Friday, 9 to 5", boardID: "workHours"),
        Award(id: "weekend", emoji: "🎉", name: "Weekend Warrior", goesTo: "Most Saturday and Sunday messages", boardID: "weekend"),
        Award(id: "crowd_pleaser", emoji: "⭐", name: "Crowd Pleaser", goesTo: "Most reactions received", boardID: "reactionsReceived"),
        Award(id: "hit_rate", emoji: "🎯", name: "All Killer No Filler", goesTo: "Most reactions per message", boardID: "reactionsPerMessage",
              singleMessageBoardID: "mostReactedMessages"),
        Award(id: "tough_crowd", emoji: "🦗", name: "crickets", goesTo: "Fewest reactions per message", boardID: "reactionsPerMessage", pick: .least),
        Award(id: "meme_lord", emoji: "🖼️", name: "Meme Lord", goesTo: "Most images posted", boardID: "images"),
        Award(id: "gif", emoji: "📼", name: "Reaction GIF Dispenser", goesTo: "Most GIFs posted", boardID: "gifs"),
        Award(id: "links", emoji: "🔗", name: "Link Dumper", goesTo: "Most links shared", boardID: "links"),
        Award(id: "caps", emoji: "📢", name: "INDOOR VOICE AWARD", goesTo: "Most all-caps messages", boardID: "allCaps"),
        Award(id: "questions", emoji: "❓", name: "Asks Too Many Questions", goesTo: "Most messages with a question mark", boardID: "questions"),
        Award(id: "laughs", emoji: "😂", name: "Easiest Audience", goesTo: "Most laughing messages", boardID: "laughs"),
        Award(id: "emojis", emoji: "🤩", name: "Emoji Enthusiast", goesTo: "Most emoji typed in messages", boardID: "emojis"),
        Award(id: "editor", emoji: "✏️", name: "Second Thoughts", goesTo: "Highest share of messages edited", boardID: "editRate"),
        Award(id: "pins", emoji: "📌", name: "Quotable", goesTo: "Most messages pinned", boardID: "pins"),
        Award(id: "pinger", emoji: "🔔", name: "Ping Machine", goesTo: "Most @mentions made", boardID: "mentionsGiven"),
        Award(id: "most_wanted", emoji: "💌", name: "Most Wanted", goesTo: "Most @mentioned", boardID: "mentionsReceived"),
        Award(id: "starter", emoji: "💬", name: "Conversation Starter", goesTo: "Most replies received", boardID: "repliesReceived"),
        Award(id: "monologue", emoji: "🎤", name: "TED Talk Speaker", goesTo: "Most runs of 5+ messages in a row", boardID: "monologues"),
        Award(id: "killer", emoji: "🔪", name: "Conversation Killer", goesTo: "Chat went quiet for 4+ hours right after them", boardID: "chatKills"),
        Award(id: "reviver", emoji: "⚡", name: "Defibrillator", goesTo: "Most dead chats revived", boardID: "chatRevivals"),
        Award(id: "streak", emoji: "🔥", name: "Touch Grass? Never Heard Of It", goesTo: "Longest daily posting streak", boardID: "streak"),
        Award(id: "tourist", emoji: "🧭", name: "Server Tourist", goesTo: "Posted in the most channels", boardID: "channelsPosted"),
        Award(id: "main_character", emoji: "🎬", name: "Main Character Day", goesTo: "Most messages in a single day", boardID: "bestDay"),
        Award(id: "ghost", emoji: "👻", name: "The Ghost", goesTo: "Fewest messages (10+ to qualify)", boardID: "messagesTenPlus", pick: .least),
        Award(id: "accidental_poet", emoji: "🌸", name: "Accidental Poet", goesTo: "Most messages that are secretly haikus", boardID: "haikus"),
        Award(id: "duo", emoji: "💞", name: "Server Couple of the Year", goesTo: "The pair who reply to and ping each other most", boardID: "duos"),
    ]
}
