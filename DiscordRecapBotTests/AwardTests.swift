import Foundation
import Testing
@testable import DiscordRecapBot

struct AwardTests {

    func board(_ id: String, _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .activity,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0, value: $0.1) })
    }

    @Test func thereAreThirtyAwardsWithUniqueKeys() {
        #expect(Award.all.count == 30)
        #expect(Set(Award.all.map(\.id)).count == 30)
    }

    @Test func everyAwardPointsAtALeaderboardThatExists() {
        let archive = ServerArchive(guildID: "g", guildName: "Test", rangeStart: .now, rangeEnd: .now)
        let boardIDs = Set(RecapStats.leaderboards(for: archive, timeZone: .gmt).map(\.id))
        for award in Award.all {
            #expect(boardIDs.contains(award.boardID), "\(award.name) uses missing board \(award.boardID)")
        }
    }

    @Test func leastAwardsUseTheBottomOfTheirBoard() {
        let least = Award.all.filter { $0.pick == .least }.map(\.id)
        #expect(Set(least) == ["haiku", "tough_crowd", "ghost"])
    }

    @Test func mostWinnerIsTheTopEntryWithAPositiveValue() {
        let award = Award.all.first { $0.id == "yapper" }!
        #expect(award.winner(in: [board("messages", [("Alice", 9), ("Bob", 3)])])?.label == "Alice")
        #expect(award.winner(in: [board("messages", [("Alice", 0), ("Bob", 0)])]) == nil)
        #expect(award.winner(in: []) == nil)
    }

    @Test func leastWinnerIsTheBottomEntryEvenAtZero() {
        let award = Award.all.first { $0.id == "tough_crowd" }!
        let perMessage = board("reactionsPerMessage", [("Alice", 2), ("Bob", 0)])
        #expect(award.winner(in: [perMessage])?.label == "Bob")
        #expect(award.winner(in: [board("reactionsPerMessage", [])]) == nil)
    }
}
