import Foundation
import Testing
@testable import DiscordRecapBot

/// The Settings pane's suggested configuration: a dry run of the show, whether it's lopsided, and the smallest fix.
struct ShowBalanceTests {

    /// A dry run's people as (name, big wins, roles).
    func balance(_ people: [(String, Int, Int)], awards: Int = 42) -> ShowBalance {
        ShowBalance(awards: awards, people: people.map { ShowBalance.Person(id: $0.0.lowercased(), name: $0.0, bigWins: $0.1, roles: $0.2) })
    }

    // MARK: The dry run

    @Test func aDryRunCountsBigSpotsAndRoles() {
        // Spotlight 3: Alice keeps Yapper, Early Bird (a sweep), and Weekend; Bob has the big spot on Night Owl;
        // Dana wins Weekend per message, a role but not a big spot.
        let balance = ShowBalance(show: SpotlightTests().show(spotlight: 3))
        #expect(balance.awards == 4)
        #expect(balance.people == [
            ShowBalance.Person(id: "alice", name: "Alice", bigWins: 3, roles: 4),
            ShowBalance.Person(id: "bob", name: "Bob", bigWins: 1, roles: 1),
            ShowBalance.Person(id: "dana", name: "Dana", bigWins: 0, roles: 1),
        ])
        #expect(balance.bigSpotPeople == 2)
    }

    // MARK: The trigger

    @Test func theThresholdIsATenthOfTheAwardsButAtLeastThree() {
        #expect(ShowBalance.threshold(awards: 42) == 4)
        #expect(ShowBalance.threshold(awards: 10) == 3)
        #expect(ShowBalance.threshold(awards: 65) == 7)
    }

    @Test func itFiresWhenOnePersonHasMoreThanTheThreshold() {
        #expect(balance([("Mochi", 5, 5), ("Bean", 1, 1)]).isLopsided)
        #expect(!balance([("Mochi", 4, 9), ("Bean", 4, 4)]).isLopsided, "roles alone don't fire it")
    }

    @Test func itFiresWhenTheTopTwoHaveMoreThanAThird() {
        #expect(balance([("Mochi", 3, 3), ("Bean", 3, 3)], awards: 12).isLopsided)
        #expect(!balance([("Mochi", 3, 3), ("Bean", 1, 1)], awards: 12).isLopsided)
    }

    // MARK: The suggestion

    /// Mochi would win 14 of 42 in Totals. In Both, spotlight N leaves Mochi N + 1 big spots (one can't swap) and
    /// the rest spread out; Mochi keeps all 14 roles unless there's a max.
    func dryRun(_ scoring: ScoringSettings, _ max: Int?) -> ShowBalance {
        let big = scoring.activeSpotlight.map { $0 + 1 } ?? 14
        let roles = Swift.min(14, max ?? 14)
        let spread = 14 - big
        return balance([("Mochi", Swift.min(big, roles), roles), ("Bean", 2, 2)] + (0..<spread).map { ("P\($0)", 1, 1) })
    }

    @Test func noSuggestionWhenTheShowIsAlreadyBalanced() {
        let fair: (ScoringSettings, Int?) -> ShowBalance = { _, _ in self.balance([("Mochi", 3, 3), ("Bean", 2, 2)]) }
        #expect(ShowBalance.suggestion(scoring: ScoringSettings(), maxAwards: nil, dryRun: fair) == nil)
    }

    @Test func itSuggestsBothWithTheLargestSpotlightThatClearsItAndAMaxForRoles() throws {
        let suggestion = try #require(ShowBalance.suggestion(scoring: ScoringSettings(minMessages: 250), maxAwards: nil, dryRun: dryRun))
        // Spotlight 3 leaves Mochi 4 big spots (≤ 4), and Max 4 brings Mochi's 14 roles to 4.
        #expect(suggestion.scoring == ScoringSettings(mode: .both, minMessages: 250, spotlight: 3))
        #expect(suggestion.maxAwards == 4)
        #expect(suggestion.clears)
        #expect(suggestion.headline == "Mochi would win 14 of 42 awards.")
        #expect(suggestion.summary == "Suggested: Both · Spotlight 3 · Max 4 → 12 people get a big spot (was 2)")
    }

    @Test func itLeavesMaxAloneWhenRolesAreAlreadyFine() throws {
        let suggestion = try #require(ShowBalance.suggestion(scoring: ScoringSettings(), maxAwards: 4, dryRun: { scoring, max in
            // With a max of 4, Mochi's roles are fine, but big spots need the spotlight.
            let big = scoring.activeSpotlight.map { $0 + 1 } ?? 6
            return self.balance([("Mochi", big, 4), ("Bean", 1, 1)])
        }))
        #expect(suggestion.scoring.spotlight == 3)
        #expect(suggestion.maxAwards == 4)
        #expect(suggestion.summary == "Suggested: Both · Spotlight 3 → 2 people get a big spot (was 2)")
    }

    @Test func whenNothingClearsItSuggestsTheBestFoundAndSaysSo() throws {
        let stuck: (ScoringSettings, Int?) -> ShowBalance = { scoring, _ in
            self.balance([("Mochi", 10 + (scoring.activeSpotlight ?? 5), 3), ("Bean", 0, 1)])
        }
        let suggestion = try #require(ShowBalance.suggestion(scoring: ScoringSettings(), maxAwards: nil, dryRun: stuck))
        #expect(suggestion.scoring.spotlight == 1)
        #expect(!suggestion.clears)
        #expect(suggestion.summary.hasSuffix("(still lopsided: Mochi would win 11)"))
    }
}

extension ShowBalanceTests {
    @Test func whenTheTopTwoTripItTheLineNamesBoth() {
        let balance = balance([("Mochi", 3, 3), ("Bean", 2, 2)], awards: 12)
        #expect(balance.lopsidedLine == "Mochi and Bean would win 5 of 12 awards.")
    }
}
