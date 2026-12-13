import Foundation

/// A rate-able award's per-message board, for the Per message and Both scoring modes (see `ScoringSettings`).
///
/// The rules:
/// - Only the awards in `specs` are rate-able: style and timing awards where a bigger count mostly means more messages.
///   Volume (Yapper, Crowd Pleaser), rare "accidental", After Hours, and custom awards are never rates.
/// - Rate = their count ÷ their messages (the Messages sent board, so the same messages Yapper counts).
/// - Counts that can pile up in one message (images, emoji, @mentions) use "messages with at least one", so the rate
///   is a true share of their messages and never passes 100%. Mentions and replies *received* can, so they read
///   "1.4 replies per message" instead of a percent.
/// - Only people with at least `minMessages` messages are on the board; someone who qualifies but never did it is on at 0.
/// - Ranked like count boards: highest first, equal rates alphabetical. Pass boards that already have hidden people
///   taken out, as count boards do, and they're left out here too.
nonisolated struct RateBoard: Hashable, Sendable {
    enum Display: Hashable, Sendable {
        /// "53%" of their messages.
        case percentOfMessages
        /// "1.4" received per message.
        case perMessage
    }

    struct Row: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var people: [String]
        var rate: Double
        var numerator: Int
        /// Their messages.
        var denominator: Int
        var display: Display
        /// What a per-message rate counts, e.g. ("reply", "replies"). Unused for percents.
        var unit: Unit

        /// The row as a plain leaderboard entry: value = the rate, detail = the raw line.
        var entry: Leaderboard.Entry {
            Leaderboard.Entry(id: id, label: label, value: rate, detail: detailText, people: people)
        }

        /// The big number: "53%" ("<1%" for a sliver), or "1.4".
        var valueText: String {
            switch display {
            case .percentOfMessages:
                let percent = Int((rate * 100).rounded())
                return percent == 0 && numerator > 0 ? "<1%" : "\(percent)%"
            case .perMessage:
                return rate.formatted(.number.precision(.fractionLength(1)))
            }
        }

        /// Under the big number: "of their messages" or "replies per message".
        var captionText: String {
            switch display {
            case .percentOfMessages: "of their messages"
            case .perMessage: "\(unit.many) per message"
            }
        }

        /// A runner-up's line: "41% · 230 of 561", or "1.2 per message".
        var runnerUpText: String {
            switch display {
            case .percentOfMessages: "\(valueText) · \(detailText)"
            case .perMessage: "\(valueText) per message"
            }
        }

        /// The faint raw line: "412 of 777" or "1,088 replies on 777 messages".
        var detailText: String {
            switch display {
            case .percentOfMessages:
                return "\(numerator.formatted()) of \(denominator.formatted())"
            case .perMessage:
                return "\(numerator.formatted()) \(numerator == 1 ? unit.one : unit.many) on "
                    + "\(denominator.formatted()) \(denominator == 1 ? "message" : "messages")"
            }
        }
    }

    struct Unit: Hashable, Sendable {
        var one: String
        var many: String
    }

    private struct Spec {
        /// The count board the rate's numerator comes from.
        var boardID: String
        var display = Display.percentOfMessages
        var unit = Unit(one: "message", many: "messages")
    }

    /// Every rate-able award by ID, with where its numerator comes from. The one list of rate-able awards.
    private static let specs: [String: Spec] = [
        "night_owl": Spec(boardID: "nightOwl"),
        "early_bird": Spec(boardID: "earlyBird"),
        "hard_at_work": Spec(boardID: "workHours"),
        "weekend": Spec(boardID: "weekend"),
        "meme_lord": Spec(boardID: "imageMessages"),
        "gif": Spec(boardID: "gifs"),
        "links": Spec(boardID: "links"),
        "caps": Spec(boardID: "allCaps"),
        "questions": Spec(boardID: "questions"),
        "laughs": Spec(boardID: "laughs"),
        "emojis": Spec(boardID: "emojiMessages"),
        "pinger": Spec(boardID: "mentionMessages"),
        "pins": Spec(boardID: "pins"),
        "most_wanted": Spec(boardID: "mentionsReceived", display: .perMessage, unit: Unit(one: "@mention", many: "@mentions")),
        "starter": Spec(boardID: "repliesReceived", display: .perMessage, unit: Unit(one: "reply", many: "replies")),
    ]

    static let rateableAwardIDs: Set<String> = Set(specs.keys)

    static func isRateable(_ awardID: String) -> Bool { specs[awardID] != nil }

    /// The count board a rate-able award's numerator comes from, or nil for an award that isn't rate-able.
    static func numeratorBoardID(for awardID: String) -> String? { specs[awardID]?.boardID }

    var awardID: String
    /// The count board the numerators come from.
    var boardID: String
    var display: Display
    var minMessages: Int
    /// Best rate first.
    var rows: [Row]

    /// The rate-able award's per-message board, or nil when the award isn't rate-able or there's no Messages sent board.
    static func board(awardID: String, boards: [Leaderboard], minMessages: Int) -> RateBoard? {
        guard let spec = specs[awardID], let messages = boards.first(where: { $0.id == "messages" }) else { return nil }
        let counts = boards.first { $0.id == spec.boardID }
        var rows: [Row] = []
        for entry in messages.entries where entry.value >= Double(max(minMessages, 1)) {
            let numerator = Int(counts?.entries.first { $0.id == entry.id }?.value ?? 0)
            let denominator = Int(entry.value)
            rows.append(Row(id: entry.id, label: entry.label, people: entry.people, rate: Double(numerator) / Double(denominator),
                            numerator: numerator, denominator: denominator, display: spec.display, unit: spec.unit))
        }
        rows.sort { $0.rate != $1.rate ? $0.rate > $1.rate : $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        return RateBoard(awardID: awardID, boardID: spec.boardID, display: spec.display, minMessages: minMessages, rows: rows)
    }

    /// The board as a plain leaderboard (value = the rate, detail = the raw line), for `Award.winner`-style picks and
    /// `AwardCap`. Its ID is the count board's plus ".perMessage".
    var leaderboard: Leaderboard {
        Leaderboard(id: boardID + ".perMessage", title: "Per message", blurb: "Min. \(minMessages) messages.",
                    category: .style,
                    entries: rows.map(\.entry))
    }
}
