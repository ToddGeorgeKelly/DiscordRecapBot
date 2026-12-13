import Foundation
import Testing
@testable import DiscordRecapBot

/// The scoring mode in the show: per-message winners, two winners in Both, the cap, the game, roles, and shares.
struct ScoringShowTests {

    let game = AwardShowTests()

    // MARK: The cap with per-message slots

    func contest(_ awardID: String, _ slot: AwardCap.Slot, counts: Bool = true,
                 _ values: [(String, Double)]) -> AwardCap.Contest {
        AwardCap.Contest(awardID: awardID, slot: slot, pick: .most, entries: game.board(awardID, values).entries, countsTowardCap: counts)
    }

    func contest(_ awardID: String, _ values: [(String, Double)]) -> AwardCap.Contest {
        contest(awardID, .count, values)
    }

    @Test func aSweepOfBothSlotsCountsAsOneAward() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10), ("bob", 5)]),
            contest("a", .perMessage, [("alice", 0.5), ("bob", 0.2)]),
            contest("b", [("alice", 10), ("bob", 5)]),
        ], limit: 2)
        #expect(outcome.capped.isEmpty)
        #expect(outcome.winners(of: "a", .count).map(\.id) == ["alice"])
        #expect(outcome.winners(of: "a", .perMessage).map(\.id) == ["alice"])
    }

    @Test func perMessageWinsCountTowardTheCap() {
        let outcome = AwardCap.apply(to: [
            contest("a", .perMessage, [("alice", 0.5), ("bob", 0.1)]), // 80% lead
            contest("b", [("alice", 10), ("bob", 9)]), // 10% lead
            contest("c", [("alice", 10), ("carl", 1)]), // 90% lead
        ], limit: 2)
        #expect(outcome.winners(of: "a", .perMessage).map(\.id) == ["alice"])
        #expect(outcome.winners(of: "b", .count).map(\.id) == ["bob"])
        #expect(outcome.capped == [AwardCap.Capped(id: "alice", kept: 2, wouldWin: 3)])
    }

    @Test func perMessageWinsCanBeLeftOutOfTheCap() {
        let outcome = AwardCap.apply(to: [
            contest("a", .perMessage, counts: false, [("alice", 0.5), ("bob", 0.1)]),
            contest("b", [("alice", 10), ("bob", 9)]),
            contest("c", [("alice", 10), ("carl", 1)]),
        ], limit: 2)
        #expect(outcome.capped.isEmpty)
        #expect(outcome.winners(of: "a", .perMessage).map(\.id) == ["alice"])
        #expect(outcome.winners(of: "b", .count).map(\.id) == ["alice"])
    }

    @Test func aCappedPersonKeepsBothSlotsOfTheAwardTheyKeep() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10), ("bob", 9)]), // 10% lead
            contest("a", .perMessage, [("alice", 0.9), ("bob", 0.1)]), // 89% lead
            contest("b", [("alice", 10), ("bob", 5)]), // 50% lead
        ], limit: 1)
        #expect(outcome.winners(of: "a", .count).map(\.id) == ["alice"])
        #expect(outcome.winners(of: "a", .perMessage).map(\.id) == ["alice"])
        #expect(outcome.winners(of: "b", .count).map(\.id) == ["bob"])
        #expect(outcome.capped == [AwardCap.Capped(id: "alice", kept: 1, wouldWin: 2)])
    }
}
