import Foundation
import Testing
@testable import DiscordRecapBot

/// Server results are built in the background, one load per server at a time, newest wins.
struct ResultsLoadingTests {

    let stats = RecapStatsTests()

    @Test func aSecondLoadOfTheSameServerIsSkippedWhileTheFirstRuns() {
        var loads = LoadTracker()
        let first = loads.start("g1")
        let again = loads.start("g1")
        let other = loads.start("g2")

        #expect(first != nil)
        #expect(again == nil)
        #expect(other != nil) // other servers load alongside
        #expect(loads.isLoading("g1"))
        #expect(!loads.isLoading("g3"))
    }

    @Test func aReplacedLoadFinishesStaleAndTheNewerOneWins() {
        var loads = LoadTracker()
        let older = loads.start("g1") ?? -1
        let newer = loads.start("g1", replacing: true) ?? -1

        let olderKept = loads.finish(older, guildID: "g1")
        #expect(olderKept == false)
        #expect(loads.isLoading("g1")) // still waiting on the newer one
        let newerKept = loads.finish(newer, guildID: "g1")
        #expect(newerKept)
        #expect(!loads.isLoading("g1"))
    }

    @Test func cancellingMakesTheRunningLoadStale() {
        var loads = LoadTracker()
        let ticket = loads.start("g1") ?? -1

        loads.cancel("g1")

        #expect(!loads.isLoading("g1"))
        let kept = loads.finish(ticket, guildID: "g1")
        #expect(kept == false)
        let restarted = loads.start("g1")
        #expect(restarted != nil)
    }

    @Test func loadsASavedServerWithItsSettings() async throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "bob")]))
        try store.saveOmitted(["alice"], guildID: "g")

        let results = try #require(try await ServerResults.load(guildID: "g", from: store))

        #expect(results.omitted == ["alice"])
        #expect(stats.board("messages", results.boards).entries.filter { $0.value > 0 }.map(\.id) == ["bob"])
        #expect(try await ServerResults.load(guildID: "nope", from: store) == nil)
    }

    @Test func settingsSavedWhileALoadRanAreCaughtUpOnArrival() async throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let built = await ServerResults.build(stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "bob")]),
                                              store: store)
        try store.saveOmitted(["bob"], guildID: "g")
        try store.saveNSFWOverride(["general"], guildID: "g")

        let results = built.catchingUp(with: store)

        #expect(results.omitted == ["bob"])
        #expect(stats.board("messages", results.boards).entries.filter { $0.value > 0 }.map(\.id) == ["alice"])
        #expect(results.nsfwChannelIDs == ["general"])
    }
}
