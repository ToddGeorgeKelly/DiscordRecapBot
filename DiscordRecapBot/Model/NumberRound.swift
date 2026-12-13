import Foundation

/// Number rounds: chat guesses the main (big-spot) winner's number instead of who wins.
///
/// The rules:
/// - The number is the big spot's: the count winner's count, or the per-message winner's rate when that side has the
///   big spot (a rate-only award, or the spotlight). A percent rate is guessed as a percent (53, not 0.53).
/// - A guess is the first number in the message: "1500", "1,500", "1.5k", "~2k msgs", "42%". Mentions and custom
///   emoji don't count as numbers. No number, no guess. The newest guess per person counts.
/// - Scoring is dense 3/2/1 by distance: the closest distance gets 3, the next distinct distance 2, the next 1.
///   Tied distances share the place, and the next distance takes the very next place.
nonisolated extension AwardShow {

    /// The number a number round guesses, as shown on stage, and the question that asks for it.
    struct NumberAnswer: Hashable, Sendable {
        /// In the units people guess: a count, a percent (53 for 53%), or a per-message rate.
        var value: Double
        /// "1,234", "53%", or "1.4".
        var text: String
        /// "How many messages did the winner send?"
        var question: String
    }

    /// The first number in a chat message, read loosely. Nil when there's none.
    static func numberGuess(in text: String) -> Double? {
        // Mentions, channels, and custom emoji carry IDs that aren't guesses.
        let cleaned = text.replacing(/<[^>]*>/, with: " ")
        let pattern = /(\d{1,3}(?:,\d{3})+|\d+)?(?:\.(\d+))?([kKmM](?![a-zA-Z]))?/
        for match in cleaned.matches(of: pattern) {
            let whole = match.1.map { $0.replacing(",", with: "") }
            let fraction = match.2.map(String.init)
            guard whole != nil || fraction != nil else { continue }
            guard var value = Double("\(whole ?? "0").\(fraction ?? "0")") else { continue }
            switch match.3?.lowercased() {
            case "k": value *= 1_000
            case "m": value *= 1_000_000
            default: break
            }
            return value
        }
        return nil
    }

    /// Dense 3/2/1 points for the closest guesses to `target`, by voter. Voters further off than third place are missing.
    static func numberPoints(_ guesses: [String: Double], target: Double) -> [String: Int] {
        let distances = guesses.mapValues { abs($0 - target) }
        let places = Array(Set(distances.values).sorted().prefix(3))
        return distances.compactMapValues { distance in places.firstIndex(of: distance).map { 3 - $0 } }
    }

    /// "🎯 Sam 3 · Jo 2 · Al 1" for up to three scorers; past that, the first two and "+N more".
    static func numberScoresLine(_ scores: [NumberScore]) -> String {
        guard !scores.isEmpty else { return "Nobody guessed" }
        let shown = scores.count <= 3 ? scores.map { "\($0.guesser.name) \($0.points)" }
            : scores.prefix(2).map { "\($0.guesser.name) \($0.points)" } + ["+\(scores.count - 2) more"]
        return "🎯 " + shown.joined(separator: " · ")
    }

    /// The question for a count board, by board ID. Boards missing here get a generic one with the award's line.
    static let numberQuestions: [String: String] = [
        "messages": "How many messages did the winner send?",
        "messagesTenPlus": "How many messages did the winner send?",
        "nightOwl": "How many messages did the winner send between midnight and 5 AM?",
        "earlyBird": "How many messages did the winner send between 5 and 8 AM?",
        "workHours": "How many messages did the winner send Monday to Friday, 9 to 5?",
        "weekend": "How many messages did the winner send on Saturdays and Sundays?",
        "bestDay": "How many messages did the winner send on their biggest day?",
        "averageLength": "How many characters long is the winner's average message?",
        "reactionsReceived": "How many reactions did the winner get?",
        "images": "How many images did the winner post?",
        "gifs": "How many GIFs did the winner post?",
        "links": "How many links did the winner share?",
        "allCaps": "How many all-caps messages did the winner send?",
        "questions": "How many messages with a question mark did the winner send?",
        "laughs": "How many laughing messages did the winner send?",
        "emojis": "How many emoji did the winner type?",
        "editRate": "What percent of the winner's messages got edited?",
        "pins": "How many of the winner's messages got pinned?",
        "mentionsGiven": "How many @mentions did the winner make?",
        "mentionsReceived": "How many times was the winner @mentioned?",
        "repliesReceived": "How many replies did the winner get?",
        "monologues": "How many runs of 5+ messages in a row did the winner have?",
        "chatKills": "How many chats went quiet for 4+ hours right after the winner?",
        "chatRevivals": "How many dead chats did the winner revive?",
        "streak": "How many days long was the winner's posting streak?",
        "channelsPosted": "How many channels did the winner post in?",
        "haikus": "How many accidental haikus did the winner write?",
        "pangrams": "How many messages using every letter did the winner send?",
        "palindromes": "How many palindromes did the winner send?",
        "keyboardSmashes": "How many keyboard smashes did the winner send?",
        "nice": "How many messages with a 69 or 420 did the winner send?",
        "wishes": "How many messages did the winner send at exactly 11:11?",
        "selfReplies": "How many times did the winner reply to themselves?",
        "nsfwMessages": "How many NSFW messages did the winner send?",
    ]
}

nonisolated extension AwardShow.Tile {
    /// The number a number round on this tile guesses: the big spot's. Nil on a Server Mosts tile or with no winner.
    var numberAnswer: AwardShow.NumberAnswer? {
        guard !isMosts else { return nil }
        let rateLeads = revealLayout == .rates || (revealLayout == .split && perMessageLeads)
        if rateLeads, let row = rateWinners.first {
            switch row.display {
            case .percentOfMessages:
                return AwardShow.NumberAnswer(value: row.rate * 100, text: row.valueText,
                                              question: "What percent of the winner's messages? \(award.goesTo)")
            case .perMessage:
                return AwardShow.NumberAnswer(value: row.rate, text: row.valueText,
                                              question: "How many \(row.unit.many) per message did the winner get?")
            }
        }
        guard let entry = winners.first else { return nil }
        let question = award.isCustom ? nil : AwardShow.numberQuestions[award.boardID]
        return AwardShow.NumberAnswer(value: entry.value, text: AwardShow.format(entry.value),
                                      question: question ?? "What's the winner's number? \(award.goesTo)")
    }
}
