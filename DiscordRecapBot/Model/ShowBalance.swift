import Foundation

/// How evenly a show would hand out its awards, from a dry run of `AwardShow` under some settings, and the smallest
/// settings change that spreads a lopsided one out. Pure; the Settings pane shows it as a suggestion banner.
///
/// The rules:
/// - A person's big wins are the awards where they have the big spot on stage (`AwardShow.Tile.mainWinners`); their
///   roles are every award they win, per message included. Server Mosts tiles aren't awards.
/// - With A awards and T = max(3, round(A × 10%)), the show is lopsided when anyone has more than T big wins or the
///   top two together have more than A ÷ 3.
/// - The suggestion: switch to Both, then the largest spotlight from T − 1 down to 1 that clears it (Both with the
///   spotlight Off first, as the smallest change). Then, only if someone's roles still pass T, the largest max awards
///   per person ≤ T that brings everyone's roles to T or under. If nothing clears it, the best spotlight found.
nonisolated struct ShowBalance: Hashable, Sendable {
    struct Person: Hashable, Sendable {
        var id: String
        var name: String
        /// Awards where they have the big spot.
        var bigWins: Int
        /// Every award they win, either way.
        var roles: Int
    }

    /// Awards on the grid, Server Mosts left out.
    var awards: Int
    /// Most big wins first, then most roles, then by name.
    var people: [Person]

    init(awards: Int, people: [Person]) {
        self.awards = awards
        self.people = people.sorted { ($1.bigWins, $1.roles, $0.name) < ($0.bigWins, $0.roles, $1.name) }
    }

    /// The dry run: who'd have the big spot and who'd get a role on each award in this show.
    init(show: AwardShow) {
        let tiles = show.tiles.flatMap(\.tiles).filter { !$0.isMosts }
        var big: [String: Int] = [:]
        var roles: [String: Int] = [:]
        for tile in tiles {
            for person in Set(tile.mainWinners.flatMap(\.people)) { big[person, default: 0] += 1 }
            for person in show.roleWinners(of: tile) { roles[person, default: 0] += 1 }
        }
        self.init(awards: tiles.count, people: Set(big.keys).union(roles.keys).map { id in
            Person(id: id, name: show.name(of: id), bigWins: big[id] ?? 0, roles: roles[id] ?? 0)
        })
    }

    static func threshold(awards: Int) -> Int { max(3, Int((Double(awards) * 0.1).rounded())) }

    var threshold: Int { Self.threshold(awards: awards) }

    var isLopsided: Bool {
        let top = people.prefix(2).map(\.bigWins)
        return (top.first ?? 0) > threshold || Double(top.reduce(0, +)) > Double(awards) / 3
    }

    /// How many people have at least one big spot.
    var bigSpotPeople: Int { people.filter { $0.bigWins > 0 }.count }

    var mostRoles: Int { people.map(\.roles).max() ?? 0 }

    /// "Mochi would win 14 of 42 awards.", or both names when it's the top two together.
    var lopsidedLine: String { people.isEmpty ? "" : "\(whoWouldWin) of \(awards) awards." }

    /// "Mochi would win 14", or "Mochi and Bean would win 20" when it's the top two together.
    private var whoWouldWin: String {
        guard let top = people.first else { return "" }
        if top.bigWins <= threshold, people.count > 1 {
            let second = people[1]
            return "\(top.name) and \(second.name) would win \(top.bigWins + second.bigWins)"
        }
        return "\(top.name) would win \(top.bigWins)"
    }

    // MARK: The suggestion

    struct Suggestion: Hashable, Sendable {
        var scoring: ScoringSettings
        var maxAwards: Int?
        /// The current settings' dry run.
        var before: ShowBalance
        /// The suggested settings' dry run.
        var after: ShowBalance
        /// Whether `after` is no longer lopsided.
        var clears: Bool
        /// Whether the max awards is part of the suggestion (it changes it).
        var suggestsMax: Bool

        var headline: String { before.lopsidedLine }

        /// "Suggested: Both · Spotlight 3 · Max 5 → 27 people get a big spot (was 15)".
        var summary: String {
            var parts = ["Both"]
            if let spotlight = scoring.spotlight { parts.append("Spotlight \(spotlight)") }
            if suggestsMax, let maxAwards { parts.append("Max \(maxAwards)") }
            let count = after.bigSpotPeople
            var text = "Suggested: \(parts.joined(separator: " · ")) → \(count) \(count == 1 ? "person gets" : "people get") a big spot"
                + " (was \(before.bigSpotPeople))"
            if !clears { text += " (still lopsided: \(after.whoWouldWin))" }
            return text
        }
    }

    /// The smallest change that spreads out a lopsided show, or nil when the current settings are fine.
    /// `dryRun` builds the show under some scoring and max awards per person and returns its balance.
    static func suggestion(scoring: ScoringSettings, maxAwards: Int?,
                           dryRun: (ScoringSettings, Int?) -> ShowBalance) -> Suggestion? {
        let before = dryRun(scoring, maxAwards)
        guard before.isLopsided else { return nil }
        let threshold = before.threshold
        var both = scoring
        both.mode = .both
        var best: (scoring: ScoringSettings, balance: ShowBalance)?
        for spotlight in [nil] + Array(stride(from: threshold - 1, through: 1, by: -1)) {
            var candidate = both
            candidate.spotlight = spotlight
            let balance = dryRun(candidate, maxAwards)
            if !balance.isLopsided {
                best = (candidate, balance)
                break
            }
            if best.map({ isBetter(balance, than: $0.balance) }) ?? true { best = (candidate, balance) }
        }
        guard var (chosen, after) = best else { return nil }
        var max = maxAwards
        if after.mostRoles > threshold {
            for limit in stride(from: threshold, through: 1, by: -1) {
                let capped = dryRun(chosen, limit)
                if capped.mostRoles <= threshold {
                    max = limit
                    after = capped
                    break
                }
            }
        }
        return Suggestion(scoring: chosen, maxAwards: max, before: before, after: after, clears: !after.isLopsided,
                          suggestsMax: max != maxAwards)
    }

    /// Fewer big wins at the top, then more people with a big spot.
    private static func isBetter(_ a: ShowBalance, than b: ShowBalance) -> Bool {
        let (topA, topB) = (a.people.first?.bigWins ?? 0, b.people.first?.bigWins ?? 0)
        return topA != topB ? topA < topB : a.bigSpotPeople > b.bigSpotPeople
    }
}

extension ServerResults {
    /// The dry run: this server's show under these settings, built by the same `makeShow` that starts the real one.
    func balance(scoring: ScoringSettings, maxAwards: Int?) -> ShowBalance {
        ShowBalance(show: makeShow(hostID: "", maxAwardsPerPerson: maxAwards, scoring: scoring))
    }

    /// The suggested settings for a lopsided show, or nil when these settings already spread it out. About 15 dry
    /// runs (under 0.1 s on a 42-award server), so run it off the main actor.
    @concurrent static func suggestion(for results: ServerResults, scoring: ScoringSettings,
                                       maxAwards: Int?) async -> ShowBalance.Suggestion? {
        ShowBalance.suggestion(scoring: scoring, maxAwards: maxAwards) { results.balance(scoring: $0, maxAwards: $1) }
    }
}
