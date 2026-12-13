import Foundation
import Testing
@testable import DiscordRecapBot

/// The host's max awards per person in the show: capped people keep the awards they lead most clearly.
struct AwardCapTests {

    let game = AwardShowTests()

    func contest(_ awardID: String, _ pick: Award.Pick, _ values: [(String, Double)]) -> AwardCap.Contest {
        AwardCap.Contest(awardID: awardID, pick: pick, entries: game.board(awardID, values).entries)
    }

    func contest(_ awardID: String, _ values: [(String, Double)]) -> AwardCap.Contest {
        contest(awardID, .most, values)
    }

    func pairContest(_ awardID: String, _ values: [([String], Double)]) -> AwardCap.Contest {
        AwardCap.Contest(awardID: awardID, pick: .most, entries: game.pairBoard(awardID, values).entries)
    }

    func winners(_ outcome: AwardCap.Outcome) -> [String: [String]] {
        outcome.winners.mapValues { $0.map(\.id) }
    }

    // MARK: The pure rule

    @Test func noLimitKeepsTheTrueWinners() {
        let contests = [contest("a", [("alice", 10), ("bob", 5)]), contest("b", [("alice", 3), ("bob", 1)])]
        for limit in [nil, 0] {
            let outcome = AwardCap.apply(to: contests, limit: limit)
            #expect(winners(outcome) == ["a": ["alice"], "b": ["alice"]])
            #expect(outcome.capped.isEmpty)
            #expect(outcome.leftOut.isEmpty)
        }
    }

    @Test func aCappedPersonKeepsTheAwardsTheyLeadMostClearly() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 100), ("bob", 50)]), // leads by 50%
            contest("b", [("alice", 100), ("bob", 90)]), // leads by 10%
            contest("c", [("alice", 10), ("carl", 1)]), // leads by 90%
        ], limit: 2)
        #expect(winners(outcome) == ["a": ["alice"], "b": ["bob"], "c": ["alice"]])
        #expect(outcome.leftOut == ["b": ["alice"]])
        #expect(outcome.capped == [AwardCap.Capped(id: "alice", kept: 2, wouldWin: 3)])
    }

    @Test func anOutrightWinIsTheBiggestLead() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10), ("bob", 1)]),
            contest("b", [("alice", 2)]),
        ], limit: 1)
        #expect(winners(outcome) == ["a": ["bob"], "b": ["alice"]])
    }

    @Test func leastAwardsMeasureTheLeadFromTheBottom() {
        let outcome = AwardCap.apply(to: [
            contest("most", [("alice", 100), ("bob", 50)]), // 50% lead
            contest("least", .least, [("bob", 10), ("alice", 2), ("carl", 0)]), // 2 vs 10: 80% lead, zero skipped
        ], limit: 1)
        #expect(winners(outcome) == ["most": ["bob"], "least": ["alice"]])
    }

    @Test func aPassedLeastAwardSkipsZerosUnlessZeroCanWin() {
        let contests = [
            contest("keep", [("alice", 10)]),
            contest("least", .least, [("bob", 5), ("alice", 1), ("carl", 0)]),
            contest("zero", .leastAllowingZero, [("bob", 5), ("alice", 1), ("carl", 0)]),
        ]
        let outcome = AwardCap.apply(to: contests, limit: 1)
        #expect(winners(outcome)["least"] == ["bob"])
        #expect(winners(outcome)["zero"] == ["carl"])
    }

    @Test func aPassedAwardCanPushTheNextPersonOverTheCapToo() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10), ("bob", 9), ("carl", 5)]),
            contest("b", [("alice", 10), ("dana", 1)]),
            contest("c", [("bob", 4)]),
        ], limit: 1)
        // Alice keeps b (90% lead), a passes to Bob, who keeps c (outright), so a passes on to Carl.
        #expect(winners(outcome) == ["a": ["carl"], "b": ["alice"], "c": ["bob"]])
        #expect(outcome.leftOut == ["a": ["alice", "bob"]])
        #expect(Set(outcome.capped) == [AwardCap.Capped(id: "alice", kept: 1, wouldWin: 2),
                                        AwardCap.Capped(id: "bob", kept: 1, wouldWin: 2)])
    }

    @Test func equalLeadsBreakOnGridOrder() {
        let outcome = AwardCap.apply(to: [
            contest("first", [("alice", 10), ("bob", 5)]),
            contest("second", [("alice", 10), ("carl", 5)]),
        ], limit: 1)
        #expect(winners(outcome) == ["first": ["alice"], "second": ["carl"]])
    }

    @Test func aSharedWinCountsForEachTiedPersonAndHasNoLead() {
        let outcome = AwardCap.apply(to: [
            contest("tie", [("alice", 10), ("bob", 10), ("carl", 1)]),
            contest("solo", [("alice", 5), ("dana", 1)]),
        ], limit: 1)
        // Alice is at 2 with the tie; the tie is no lead at all, so it goes and Bob holds it alone.
        #expect(winners(outcome) == ["tie": ["bob"], "solo": ["alice"]])
        #expect(outcome.capped == [AwardCap.Capped(id: "alice", kept: 1, wouldWin: 2)])
    }

    @Test func aPairWinCountsTowardBothPeople() {
        let outcome = AwardCap.apply(to: [
            pairContest("duo", [(["alice", "bob"], 12), (["carl", "dana"], 4)]),
            contest("a", [("alice", 10), ("eve", 5)]),
            contest("b", [("bob", 10), ("fred", 9)]),
        ], limit: 1)
        #expect(winners(outcome) == ["duo": ["alice+bob"], "a": ["eve"], "b": ["fred"]])
    }

    @Test func aPairWithACappedPersonPassesToTheNextPair() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10)]),
            pairContest("duo", [(["alice", "bob"], 12), (["carl", "dana"], 4)]),
        ], limit: 1)
        #expect(winners(outcome) == ["a": ["alice"], "duo": ["carl+dana"]])
        #expect(outcome.leftOut == ["duo": ["alice"]])
    }

    @Test func aPairAwardOnePartnerKeptIsKeptByTheOtherToo() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 3), ("bob", 2), ("carl", 1)]), // Alice leads by 33%
            contest("b", [("bob", 4), ("eve", 1)]), // Bob leads by 75%
            pairContest("jinx", [(["alice", "bob"], 2), (["carl", "dana"], 1)]), // the pair leads by 50%
        ], limit: 1)
        // Alice keeps jinx. Bob leads b more clearly, but keeps jinx rather than taking it away from her.
        #expect(winners(outcome) == ["a": ["carl"], "b": ["eve"], "jinx": ["alice+bob"]])
        #expect(outcome.capped.first { $0.id == "alice" }?.kept == 1)
        #expect(outcome.capped.first { $0.id == "bob" }?.kept == 1)
    }

    @Test func anAwardWhereEveryoneWithDataIsCappedIsCut() {
        let outcome = AwardCap.apply(to: [
            contest("a", [("alice", 10)]),
            contest("b", [("alice", 5), ("carl", 0)]),
        ], limit: 1)
        #expect(winners(outcome) == ["a": ["alice"]])
        #expect(outcome.capped == [AwardCap.Capped(id: "alice", kept: 1, wouldWin: 2)])
    }

    // MARK: In the show

    func cappedShow(limit: Int?, settings: AwardSettings = AwardSettings()) -> AwardShow {
        AwardShow(boards: [
            game.board("messages", [("alice", 50), ("bob", 40), ("carl", 10)]), // yapper: 20% lead
            game.board("averageLength", [("alice", 40), ("bob", 4), ("carl", 2)]), // novelist: 90% lead
            game.board("weekend", [("alice", 9), ("carl", 3)]), // weekend: 67% lead
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host", awardSettings: settings, maxAwardsPerPerson: limit)
    }

    @Test func theShowPassesAwardsOnAndLeavesTheCappedPersonOut() {
        let show = cappedShow(limit: 2)
        #expect(show.tile("novelist")?.winners.map(\.id) == ["alice"])
        #expect(show.tile("weekend")?.winners.map(\.id) == ["alice"])
        #expect(show.tile("yapper")?.winners.map(\.id) == ["bob"])
        #expect(show.runnersUp(for: "yapper").map(\.id) == ["carl"], "the capped person isn't a runner-up")
        #expect(show.cappedPeople == ["Alice: kept 2 of 3"])
    }

    @Test func aPredictionForTheCappedPersonIsWrong() {
        var show = cappedShow(limit: 1)
        show.openWithVoting("yapper")
        show.receive(authorID: "dana", content: "alice", at: .now)
        show.receive(authorID: "eve", content: "bob", at: .now)
        show.reveal()
        #expect(show.tile("yapper")?.correctGuessers == [.init(id: "eve", name: "Eve")])
    }

    @Test func cutAndHiddenAwardsDontUseUpASlot() {
        let show = cappedShow(limit: 2, settings: AwardSettings(overrides: ["yapper": .hide]))
        #expect(show.cappedPeople.isEmpty)
        #expect(show.tile("weekend")?.winners.map(\.id) == ["alice"])
    }

    @Test func noLimitLeavesTheShowAlone() {
        let show = cappedShow(limit: nil)
        #expect(show.tile("yapper")?.winners.map(\.id) == ["alice"])
        #expect(show.cappedPeople.isEmpty)
    }

    @Test func aShowFromServerResultsUsesTheLimit() {
        let stats = RecapStatsTests()
        let server = stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "alice"), stats.message("3", by: "bob")])
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        let uncapped = results.makeShow(hostID: "")
        let capped = results.makeShow(hostID: "", maxAwardsPerPerson: 1)
        #expect(uncapped.cappedPeople.isEmpty)
        #expect(capped.tiles.flatMap(\.tiles).count { $0.winners.contains { $0.people.contains("alice") } } == 1)
        #expect(capped.cappedPeople.contains { $0.hasPrefix("Alice: kept 1 of ") })
    }

    // MARK: Saving

    @Test func theLimitIsSavedPerServerAndBlankOrZeroMeansNoLimit() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.maxAwardsPerPerson(guildID: "g1") == nil)
        try store.saveMaxAwardsPerPerson(3, guildID: "g1")
        #expect(store.maxAwardsPerPerson(guildID: "g1") == 3)
        #expect(store.maxAwardsPerPerson(guildID: "g2") == nil)
        try store.saveMaxAwardsPerPerson(0, guildID: "g1")
        #expect(store.maxAwardsPerPerson(guildID: "g1") == nil)
        try store.saveMaxAwardsPerPerson(2, guildID: "g1")
        try store.saveMaxAwardsPerPerson(nil, guildID: "g1")
        #expect(store.maxAwardsPerPerson(guildID: "g1") == nil)
    }
}
