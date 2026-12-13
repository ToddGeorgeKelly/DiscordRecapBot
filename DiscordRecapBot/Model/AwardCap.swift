import Foundation

/// The host's "max awards per person" for the show. Pure: fed the show's awards, returns who wins each one.
///
/// The rule:
/// - Only awards in the show count (cut and hidden awards aren't passed in). Custom awards count like any other.
/// - A shared win counts toward each tied person. A pair win counts toward both people in the pair.
/// - Someone who would win more than the limit keeps the awards they lead most clearly. The lead is relative to the next
///   eligible person: (winner − next) / winner for "most" awards, (next − winner) / next for "least" awards.
///   A tie is no lead at all; an outright win with nobody behind is the biggest lead. Equal leads go to the award earlier in the grid.
///   A pair award their partner already kept comes before any lead, so capping one person doesn't take it from the other.
/// - Their other awards pass to the next eligible person, as if the capped person weren't on that board, so they're not
///   the winner or a runner-up there. That can push the next person over the limit too, so the rule repeats until nobody
///   is over: each round caps one person (whoever wins the most, then whoever's first win comes earliest in the grid, then by ID)
///   and recomputes every award.
/// - An award where everyone with data is capped out has no winner and is cut from the show.
/// - Scoring mode Both gives a rate-able award two slots, most overall and per message, each its own contest. Winning
///   both slots of one award (a sweep) is one award toward the limit, and a capped person who keeps an award keeps
///   both its slots. Per-message slots can be left out of the limit (`countsTowardCap` false): they never count toward
///   anyone's total and nobody is capped out of them.
nonisolated enum AwardCap {
    /// Which of an award's winners a contest picks: most overall (every award has this one in Totals), or best per
    /// message (rate-able awards in the Per message and Both modes).
    enum Slot: Hashable, Sendable {
        case count, perMessage
    }

    /// The outcome key for an award's slot: the award ID for the count slot, "<awardID>.perMessage" for the rate slot.
    static func key(_ awardID: String, _ slot: Slot) -> String {
        slot == .count ? awardID : awardID + ".perMessage"
    }

    /// One award slot in the show, in grid order.
    struct Contest: Sendable {
        var awardID: String
        var slot = Slot.count
        var pick: Award.Pick
        /// The slot's board, highest first: the count board, or a rate board's leaderboard.
        var entries: [Leaderboard.Entry]
        /// Whether a win here counts toward the limit. Only per-message slots can be left out.
        var countsTowardCap = true

        init(awardID: String, slot: Slot = .count, pick: Award.Pick, entries: [Leaderboard.Entry], countsTowardCap: Bool = true) {
            self.awardID = awardID
            self.slot = slot
            self.pick = pick
            self.entries = entries
            self.countsTowardCap = countsTowardCap
        }

        var key: String { AwardCap.key(awardID, slot) }
    }

    /// Someone the limit kicked in for: kept `kept` of the `wouldWin` awards they were winning when capped.
    struct Capped: Hashable, Sendable {
        var id: String
        var kept: Int
        var wouldWin: Int
    }

    struct Outcome: Sendable {
        /// Slot key (see `AwardCap.key`) → everyone tied for it. Slots nobody can win are missing.
        var winners: [String: [Leaderboard.Entry]] = [:]
        /// Slot key → capped people left out of it. Only slots someone was left out of.
        var leftOut: [String: Set<String>] = [:]
        /// In the order they were capped.
        var capped: [Capped] = []

        func winners(of awardID: String, _ slot: Slot) -> [Leaderboard.Entry] { winners[AwardCap.key(awardID, slot)] ?? [] }
        func leftOut(of awardID: String, _ slot: Slot) -> Set<String> { leftOut[AwardCap.key(awardID, slot)] ?? [] }
    }

    /// Who wins each award with at most `limit` awards per person. Nil or zero means no limit.
    static func apply(to contests: [Contest], limit: Int?) -> Outcome {
        // Capped person → the award IDs they keep. They're left out of every other award's counted slots.
        var keeps: [String: Set<String>] = [:]
        /// Capped people in order, with how many awards they were winning when capped.
        var capped: [(id: String, wouldWin: Int)] = []
        while true {
            let results = contests.map { result(of: $0, keeps: keeps) }
            guard let limit, limit > 0,
                  let person = overTheLimit(results, limit: limit, alreadyCapped: Set(keeps.keys)) else {
                return outcome(results, capped: capped)
            }
            /// A pair award a partner capped earlier chose to keep. Dropping it would take it away from them too.
            func partnerKept(_ result: Result) -> Bool {
                result.winners.contains { entry in
                    entry.people.contains(person) && entry.people.contains { $0 != person && keeps[$0]?.contains(result.awardID) == true }
                }
            }
            // The awards they win in counted slots, in grid order, each with its best slot's standing.
            var won: [(awardID: String, partnerKept: Bool, lead: Double)] = []
            for result in results where result.counts && result.winners.contains(where: { $0.people.contains(person) }) {
                if let index = won.firstIndex(where: { $0.awardID == result.awardID }) {
                    won[index].partnerKept = won[index].partnerKept || partnerKept(result)
                    won[index].lead = max(won[index].lead, result.lead)
                } else {
                    won.append((result.awardID, partnerKept(result), result.lead))
                }
            }
            // Partners' kept pairs first, then biggest lead; equal leads keep grid order (the sort is stable).
            let kept = won.sorted { ($0.partnerKept ? 1 : 0, $0.lead) > ($1.partnerKept ? 1 : 0, $1.lead) }.prefix(limit)
            keeps[person] = Set(kept.map(\.awardID))
            capped.append((person, won.count))
        }
    }

    // MARK: Helpers

    private struct Result {
        var awardID: String
        var key: String
        /// Whether a win here counts toward the limit.
        var counts: Bool
        var winners: [Leaderboard.Entry]
        var lead: Double
        var leftOut: Set<String>
    }

    /// The slot's winners among people not capped out of it, and how clearly they lead.
    private static func result(of contest: Contest, keeps: [String: Set<String>]) -> Result {
        let out = contest.countsTowardCap ? Set(keeps.filter { !$0.value.contains(contest.awardID) }.keys) : []
        let leftOut = Set(contest.entries.flatMap(\.people)).intersection(out)
        let eligible = contest.entries.filter { out.isDisjoint(with: $0.people) }
        // Best first, as Award.winner picks: "least" counts up from the bottom, skipping zeros unless zero can win.
        let ordered: [Leaderboard.Entry] = switch contest.pick {
        case .most: eligible.filter { $0.value > 0 }
        case .least: eligible.reversed().filter { $0.value > 0 }
        case .leastAllowingZero: eligible.reversed()
        }
        guard let top = ordered.first else {
            return Result(awardID: contest.awardID, key: contest.key, counts: contest.countsTowardCap, winners: [], lead: 0, leftOut: leftOut)
        }
        // In board order, as the sidebar lists a tie.
        let winners = eligible.filter { $0.value == top.value }
        let lead: Double
        if winners.count > 1 {
            lead = 0
        } else if let next = ordered.dropFirst().first {
            let (best, behind) = contest.pick == .most ? (top.value, next.value) : (next.value, top.value)
            lead = best == 0 ? 0 : (best - behind) / best
        } else {
            lead = .infinity
        }
        return Result(awardID: contest.awardID, key: contest.key, counts: contest.countsTowardCap, winners: Array(winners), lead: lead,
                      leftOut: leftOut)
    }

    /// The next person to cap: whoever's over the limit with the most wins, then the earliest first win, then by ID.
    /// Wins are awards, not slots: a sweep is one.
    private static func overTheLimit(_ results: [Result], limit: Int, alreadyCapped: Set<String>) -> String? {
        var wins: [String: (awards: Set<String>, first: Int)] = [:]
        for (index, result) in results.enumerated() where result.counts {
            for person in Set(result.winners.flatMap(\.people)) where !alreadyCapped.contains(person) {
                wins[person, default: ([], index)].awards.insert(result.awardID)
            }
        }
        return wins.mapValues { (count: $0.awards.count, first: $0.first) }.filter { $0.value.count > limit }
            .min { ($1.value.count, $0.value.first, $0.key) < ($0.value.count, $1.value.first, $1.key) }?.key
    }

    /// `kept` counts what each capped person really ends up with: a pair award can still be lost when their partner
    /// had more kept pairs than the limit allows.
    private static func outcome(_ results: [Result], capped: [(id: String, wouldWin: Int)]) -> Outcome {
        var outcome = Outcome()
        outcome.capped = capped.map { person in
            let kept = Set(results.filter { $0.counts && $0.winners.contains { $0.people.contains(person.id) } }.map(\.awardID))
            return Capped(id: person.id, kept: kept.count, wouldWin: person.wouldWin)
        }
        for result in results {
            if !result.winners.isEmpty { outcome.winners[result.key] = result.winners }
            if !result.leftOut.isEmpty { outcome.leftOut[result.key] = result.leftOut }
        }
        return outcome
    }
}
