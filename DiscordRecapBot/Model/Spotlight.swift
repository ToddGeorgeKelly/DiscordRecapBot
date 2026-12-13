import Foundation

/// Both mode's spotlight threshold (`ScoringSettings.spotlight`). Pure: fed the show's awards after the max-awards cap,
/// returns the awards whose per-message winner takes the big spot on stage.
///
/// The rule:
/// - Each person's big wins are the awards they win most overall (a shared win counts for each tied person).
/// - Someone with more than N keeps the big spot only on N. Awards that can't swap come out of the N first; the rest
///   of the N go to their most deserved: the biggest lead over #2, scored (theirs + 2) ÷ (#2's + 2) so a tiny count
///   with nobody behind doesn't beat a big clear lead. Equal leads go to the bigger share of the server total, then grid order.
/// - On their other awards the per-message winner becomes the main winner and they show second, as "Most overall".
/// - An award swaps only when they're its only count winner and its per-message winner is someone else. With nobody
///   qualifying per message, a sweep, or a shared count win, nothing swaps.
/// - Both winners still get the winner role and count for the prediction game; only the stage order changes.
nonisolated enum Spotlight {
    /// One award on the grid, in grid order.
    struct Contest: Sendable {
        var awardID: String
        /// Everyone tied for most overall.
        var countWinners: [Leaderboard.Entry]
        /// The next count below the winners, or nil when nobody's behind them.
        var runnerUp: Double?
        /// The count winner's share of the server-wide total (0–1), 0 when the award isn't a slice of a total.
        var share: Double
        /// The people tied for best per message. Empty when nobody qualifies.
        var perMessageWinners: Set<String>
    }

    /// The awards whose per-message winner takes the big spot. Nil or zero is Off.
    static func swapped(_ contests: [Contest], limit: Int?) -> Set<String> {
        guard let limit, limit > 0 else { return [] }
        var bigWins: [String: [Int]] = [:]
        for (index, contest) in contests.enumerated() {
            for person in Set(contest.countWinners.flatMap(\.people)) { bigWins[person, default: []].append(index) }
        }
        var swapped: Set<String> = []
        for (person, wins) in bigWins where wins.count > limit {
            let movable = wins.filter { canSwap(contests[$0], from: person) }
            let slots = max(0, limit - (wins.count - movable.count))
            let ranked = movable.sorted { a, b in
                let (first, second) = (contests[a], contests[b])
                let (lead1, lead2) = (lead(first), lead(second))
                if lead1 != lead2 { return lead1 > lead2 }
                if first.share != second.share { return first.share > second.share }
                return a < b
            }
            for index in ranked.dropFirst(slots) { swapped.insert(contests[index].awardID) }
        }
        return swapped
    }

    /// Their lead over #2, smoothed: (theirs + 2) ÷ (#2's + 2).
    static func lead(_ contest: Contest) -> Double {
        ((contest.countWinners.first?.value ?? 0) + 2) / ((contest.runnerUp ?? 0) + 2)
    }

    private static func canSwap(_ contest: Contest, from person: String) -> Bool {
        contest.countWinners.count == 1 && contest.countWinners[0].people == [person]
            && !contest.perMessageWinners.isEmpty && !contest.perMessageWinners.contains(person)
    }
}
