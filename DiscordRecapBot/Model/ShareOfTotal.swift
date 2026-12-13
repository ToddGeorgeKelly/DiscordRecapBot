import Foundation

/// A winner's slice of a server-wide total, e.g. "17% of all messages" over a faint "out of 12,519".
///
/// The rules:
/// - Only boards whose values add up to something meaningful have a share: counts of messages, reactions, images, and
///   so on. Averages, rates, streaks, pairs, single messages, and Server Mosts don't.
/// - Totals are summed from the boards before hidden people are taken out, so hidden people still count. Bots are
///   never on a person's board, so they never count.
/// - Whole percents, rounded; anything that rounds to 0 reads "<1%".
/// - The rare awards (haikus, pangrams and the like) follow the host's `RareRule`; everything else always shows.
nonisolated struct ShareOfTotal: Hashable, Sendable {

    /// When the rare awards show their share. Saved per server.
    struct RareRule: Hashable, Sendable {
        enum Mode: String, CaseIterable, Sendable {
            case always, atLeast, never

            var title: String {
                switch self {
                case .always: "Always"
                case .atLeast: "Only when the total is big enough"
                case .never: "Never"
                }
            }
        }

        static let defaultMinimum = 10

        var mode = Mode.always
        /// The smallest total that shows a share under `.atLeast`. Kept while another mode is picked.
        var minimum = RareRule.defaultMinimum

        func allows(total: Double) -> Bool {
            switch mode {
            case .always: true
            case .atLeast: total >= Double(minimum)
            case .never: false
            }
        }
    }

    struct Share: Hashable, Sendable {
        var value: Double
        var total: Double
        /// What the total is of, e.g. "of all messages".
        var phrase: String

        /// "17% of all messages", or "<1% of all messages" for a sliver.
        var percentText: String { percentOnlyText + " " + phrase }

        /// "17%", or "<1%" for a sliver, for a runner-up's short line.
        var percentOnlyText: String {
            let percent = Int((value / total * 100).rounded())
            return percent == 0 ? "<1%" : "\(percent)%"
        }

        /// "out of 12,519".
        var outOfText: String { "out of " + AwardShow.format(total) }
    }

    /// Boards whose totals are small by nature, so a share can look silly ("100% of all pangrams" for one pangram).
    static let rareBoardIDs: Set<String> = ["haikus", "pangrams", "palindromes", "keyboardSmashes", "nice", "wishes", "selfReplies"]

    /// What each built-in share board's total is of.
    private static let phrases: [String: String] = [
        "messages": "of all messages",
        "nightOwl": "of all late-night messages",
        "earlyBird": "of all early-morning messages",
        "workHours": "of all work-hours messages",
        "weekend": "of all weekend messages",
        "reactionsReceived": "of all reactions",
        "images": "of all images",
        "gifs": "of all GIFs",
        "links": "of all links",
        "allCaps": "of all all-caps messages",
        "questions": "of all questions",
        "laughs": "of all laughs",
        "emojis": "of all emoji typed",
        "pins": "of all pins",
        "repliesReceived": "of all replies",
        "mentionsGiven": "of all @mentions",
        "mentionsReceived": "of all @mentions",
        "chatKills": "of all dead chats",
        "chatRevivals": "of all chat revivals",
        "words": "of all words",
        "attachments": "of all files & images",
        "repliesSent": "of all replies sent",
        "stickers": "of all stickers",
        "exclamations": "of all exclamations",
        "oneWord": "of all one-word messages",
        "edits": "of all edits",
        "reactionsGiven": "of all reactions given",
        "selfReacts": "of all self-reactions",
        "haikus": "of all haikus",
        "pangrams": "of all pangrams",
        "palindromes": "of all palindromes",
        "keyboardSmashes": "of all keyboard smashes",
        "nice": "of all 69s and 420s",
        "wishes": "of all 11:11 wishes",
        "selfReplies": "of all self-replies",
        "nsfwMessages": "of all NSFW messages",
        "nsfwImages": "of all NSFW images & GIFs",
        "nsfwReactionsReceived": "of all NSFW reactions",
        "nsfwAfterDark": "of all after-dark NSFW posts",
        "nsfwReactionsGiven": "of all NSFW reactions given",
        "nsfwEggplant": "of all 🍆",
        "nsfwPeach": "of all 🍑",
        "nsfwSplash": "of all 💦",
    ]

    /// What a built-in board's total is of, or nil when the board has no share.
    static func phrase(for boardID: String) -> String? {
        phrases[boardID]
    }

    /// What a custom award's total is of, or nil for a rule that ranks by a percentage (least words).
    static func phrase(for award: CustomAward) -> String? {
        switch award.rule {
        case .mostWords:
            let words = award.wordList
            return words.count <= 2 ? "of all messages saying " + words.joined(separator: " or ") : "of all matching messages"
        case .emoji: return "of all " + award.ruleEmoji.trimmingCharacters(in: .whitespaces)
        case .channel: return "of all messages in #\(award.channelName)"
        case .leastWords: return nil
        }
    }

    var rareRule = RareRule()
    /// Board ID → its total and what it's of, for boards with a share and a total above zero.
    private var totals: [String: Total] = [:]

    private struct Total: Hashable, Sendable {
        var total: Double
        var phrase: String
    }

    /// `boards` should still have hidden people on them. `customAwards` supply the phrases for their boards.
    init(boards: [Leaderboard] = [], customAwards: [CustomAward] = [], rareRule: RareRule = RareRule()) {
        self.rareRule = rareRule
        let customPhrases = Dictionary(customAwards.compactMap { award in Self.phrase(for: award).map { (award.id, $0) } },
                                       uniquingKeysWith: { first, _ in first })
        for board in boards {
            guard let phrase = Self.phrase(for: board.id) ?? customPhrases[board.id] else { continue }
            let total = board.entries.reduce(0) { $0 + $1.value }
            if total > 0 { totals[board.id] = Total(total: total, phrase: phrase) }
        }
    }

    /// This value's share of its board's total, or nil when the board has no share, the value is zero, or the board is
    /// rare and the host's rule leaves it out.
    func share(value: Double, boardID: String) -> Share? {
        guard value > 0, let found = totals[boardID] else { return nil }
        if Self.rareBoardIDs.contains(boardID), !rareRule.allows(total: found.total) { return nil }
        return Share(value: value, total: found.total, phrase: found.phrase)
    }
}
