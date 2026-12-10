import Foundation
import Testing
@testable import DiscordRecapBot

/// Awards with too little data are cut; the host can force each one shown or hidden.
struct AwardFilterTests {

    let stats = RecapStatsTests()
    let yapper = Award.all.first { $0.id == "yapper" }!
    let duo = Award.all.first { $0.id == "duo" }!

    func board(_ id: String, _ values: [Double], category: Leaderboard.Category = .activity) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: category,
                    entries: values.enumerated().map { Leaderboard.Entry(id: "p\($0.offset)", label: "P\($0.offset)", value: $0.element) })
    }

    func visibility(_ award: Award, _ boards: [Leaderboard], minimum: Int = 1,
                    _ overrides: [String: AwardSettings.Override] = [:]) -> AwardFilter.Visibility {
        AwardFilter.visibility(for: award, boards: boards, settings: AwardSettings(minimumPeople: minimum, overrides: overrides))
    }

    @Test func byDefaultOnlyAwardsWithNobodyAreCut() {
        #expect(visibility(yapper, [board("messages", [5])]) == .shown)
        #expect(visibility(yapper, [board("messages", [0, 0])]) == .cutNoData) // zeros don't count
        #expect(visibility(yapper, []) == .cutNoData) // no board at all
    }

    @Test func awardsBelowTheMinimumAreCutWithTheirCount() {
        let boards = [board("messages", [9, 4, 0])]
        #expect(visibility(yapper, boards, minimum: 3) == .cutTooFewPeople(2))
        #expect(visibility(yapper, boards, minimum: 2) == .shown)
    }

    @Test func pairAwardsCountPairs() {
        let boards = [board("duos", [12, 4, 1], category: .pairs)]
        #expect(AwardFilter.peopleCount(for: duo, in: boards) == 3)
        #expect(visibility(duo, boards, minimum: 4) == .cutTooFewPeople(3))
    }

    @Test func alwaysShowBypassesTheMinimumButNotAnEmptyBoard() {
        #expect(visibility(yapper, [board("messages", [9])], minimum: 5, ["yapper": .show]) == .shown)
        #expect(visibility(yapper, [board("messages", [0])], minimum: 1, ["yapper": .show]) == .cutNoData)
    }

    @Test func alwaysHideWinsRegardless() {
        #expect(visibility(yapper, [board("messages", [9, 8, 7])], ["yapper": .hide]) == .hiddenByHost)
        #expect(visibility(yapper, [], ["yapper": .hide]) == .hiddenByHost)
    }

    @Test func statusTextNamesTheReason() {
        #expect(AwardFilter.status(.shown, for: yapper) == "Shown")
        #expect(AwardFilter.status(.cutTooFewPeople(2), for: yapper) == "Cut: only 2 people")
        #expect(AwardFilter.status(.cutTooFewPeople(1), for: yapper) == "Cut: only 1 person")
        #expect(AwardFilter.status(.cutTooFewPeople(2), for: duo) == "Cut: only 2 pairs")
        #expect(AwardFilter.status(.cutNoData, for: yapper) == "Cut: no data")
        #expect(AwardFilter.status(.hiddenByHost, for: yapper) == "Hidden by you")
    }

    @Test func countsPeopleAfterOmittingAndCoversAfterHours() {
        var server = stats.archive([
            stats.message("1", by: "alice"), stats.message("2", by: "bob"),
            stats.message("3", by: "carl", channel: "nsfw"),
        ])
        server.channels.append(ArchivedChannel(id: "nsfw", name: "nsfw", status: .complete))
        let results = ServerResults(archive: server, omitted: ["alice"], nsfwOverride: ["nsfw"],
                                    awardSettings: AwardSettings(minimumPeople: 2))
        let thirstiest = Award.afterHours.first { $0.id == "thirstiest" }!

        #expect(results.visibility(of: yapper) == .shown) // bob and carl
        #expect(results.visibility(of: thirstiest) == .cutTooFewPeople(1))

        var stricter = results
        stricter.setAwardSettings(AwardSettings(minimumPeople: 3))
        #expect(stricter.visibility(of: yapper) == .cutTooFewPeople(2))
        #expect(stricter.shownAwards(Award.all).isEmpty)
    }

    @Test func savesEachServersAwardSettingsWithoutListingThemAsAServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))
        #expect(store.awardSettings(guildID: "g1") == AwardSettings())

        let settings = AwardSettings(minimumPeople: 3, overrides: ["yapper": .hide, "duo": .show])
        try store.saveAwardSettings(settings, guildID: "g1")

        #expect(store.awardSettings(guildID: "g1") == settings)
        #expect(store.awardSettings(guildID: "g2") == AwardSettings())
        #expect(store.savedServers().map(\.guildID) == ["g1"])
        let json = try String(contentsOf: store.directory.appending(path: "g1-awards.json"), encoding: .utf8)
        #expect(json.contains(#""yapper":"hide""#))
    }

    @Test func columnsListTheirAwardsInOrder() {
        #expect(Award.Column.pairs.awards.map(\.id) == ["duo", "jinx"])
        #expect(Award.Column.afterHours.awards.count == Award.afterHours.count)
    }
}
