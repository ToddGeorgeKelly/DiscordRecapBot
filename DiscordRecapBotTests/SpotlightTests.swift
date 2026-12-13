import Foundation
import Testing
@testable import DiscordRecapBot

/// The spotlight threshold in Both mode: someone who'd win more than N awards most overall keeps the big spot only on
/// their N most deserved; on the rest the per-message winner takes it.
struct SpotlightTests {

    let game = AwardShowTests()

    // MARK: The setting

    @Test func theSpotlightIsOffByDefault() {
        #expect(ScoringSettings().spotlight == nil)
    }

    @Test func theSpotlightOnlyAppliesInBoth() {
        #expect(ScoringSettings(mode: .both, spotlight: 3).activeSpotlight == 3)
        #expect(ScoringSettings(mode: .totals, spotlight: 3).activeSpotlight == nil)
        #expect(ScoringSettings(mode: .perMessage, spotlight: 3).activeSpotlight == nil)
        #expect(ScoringSettings(mode: .both).activeSpotlight == nil)
    }

    @Test func theSpotlightIsSavedAndLoaded() throws {
        let store = ScoringModeTests().store()
        let settings = ScoringSettings(mode: .both, minMessages: 150, perMessageWinsCountTowardCap: false, spotlight: 4)
        try store.saveScoringSettings(settings, guildID: "g1")
        #expect(store.scoringSettings(guildID: "g1") == settings)
        try store.saveScoringSettings(ScoringSettings(spotlight: 7), guildID: "g1")
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings(spotlight: 7), "kept while Totals is picked")
    }

    @Test func anOldFileWithoutASpotlightLoadsAsOff() throws {
        let store = ScoringModeTests().store()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try "both 100 cap".write(to: store.directory.appending(path: "g1-scoring.txt"), atomically: true, encoding: .utf8)
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings(mode: .both))
        try "both 100 cap 99".write(to: store.directory.appending(path: "g1-scoring.txt"), atomically: true, encoding: .utf8)
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings(mode: .both), "out of 1–20 is Off")
    }

    // MARK: Who keeps the big spot

    /// One award's count winner (with their lead over #2) and per-message winner.
    func contest(_ awardID: String, _ winner: String, _ value: Double, runnerUp: Double?, perMessage: String?,
                 share: Double = 0) -> Spotlight.Contest {
        Spotlight.Contest(awardID: awardID, countWinners: [Leaderboard.Entry(id: winner, label: winner, value: value, people: [winner])],
                          runnerUp: runnerUp, share: share, perMessageWinners: perMessage.map { [$0] } ?? [])
    }

    @Test func theMostDeservedAwardsAreTheBiggestSmoothedLeads() {
        // (5+2)/(0+2) = 3.5, (100+2)/(60+2) ≈ 1.6, (10+2)/(1+2) = 4. Without the +2, 5 to nothing would be the biggest lead.
        let contests = [
            contest("a", "alice", 5, runnerUp: nil, perMessage: "bob"),
            contest("b", "alice", 100, runnerUp: 60, perMessage: "bob"),
            contest("c", "alice", 10, runnerUp: 1, perMessage: "bob"),
        ]
        #expect(Spotlight.swapped(contests, limit: 1) == ["a", "b"])
        #expect(Spotlight.swapped(contests, limit: 2) == ["b"])
        #expect(Spotlight.swapped(contests, limit: 3).isEmpty)
        #expect(Spotlight.swapped(contests, limit: nil).isEmpty)
    }

    @Test func equalLeadsGoToTheBiggerShareOfTheTotal() {
        // (8+2)/(3+2) = 2 and (18+2)/(8+2) = 2.
        let contests = [
            contest("a", "alice", 8, runnerUp: 3, perMessage: "bob", share: 0.2),
            contest("b", "alice", 18, runnerUp: 8, perMessage: "bob", share: 0.5),
        ]
        #expect(Spotlight.swapped(contests, limit: 1) == ["a"])
    }

    @Test func nothingSwapsWithoutADifferentPerMessageWinner() {
        let contests = [
            contest("a", "alice", 10, runnerUp: 9, perMessage: nil),
            contest("b", "alice", 10, runnerUp: 9, perMessage: "alice"),
        ]
        #expect(Spotlight.swapped(contests, limit: 1).isEmpty)
    }

    @Test func awardsThatCantSwapUseUpTheSpotlightFirst() {
        // Yapper-style awards with no per-message winner always keep their big spot, so they come out of the N.
        let contests = [
            contest("yapper", "alice", 900, runnerUp: 100, perMessage: nil),
            contest("a", "alice", 50, runnerUp: 1, perMessage: "bob"),
            contest("b", "alice", 50, runnerUp: 40, perMessage: "carl"),
        ]
        #expect(Spotlight.swapped(contests, limit: 2) == ["b"])
        #expect(Spotlight.swapped(contests, limit: 1) == ["a", "b"])
    }

    @Test func aSharedCountWinNeverSwaps() {
        let tie = Spotlight.Contest(awardID: "a", countWinners: [
            Leaderboard.Entry(id: "alice", label: "alice", value: 10, people: ["alice"]),
            Leaderboard.Entry(id: "dana", label: "dana", value: 10, people: ["dana"]),
        ], runnerUp: 2, share: 0, perMessageWinners: ["bob"])
        let contests = [tie, contest("b", "alice", 10, runnerUp: 9, perMessage: "bob")]
        #expect(Spotlight.swapped(contests, limit: 1) == ["b"])
    }

    @Test func onlyPeopleOverTheThresholdLoseTheirBigSpot() {
        let contests = [
            contest("a", "alice", 10, runnerUp: 9, perMessage: "bob"),
            contest("b", "alice", 10, runnerUp: 1, perMessage: "bob"),
            contest("c", "carl", 10, runnerUp: 9, perMessage: "bob"),
        ]
        #expect(Spotlight.swapped(contests, limit: 1) == ["a"])
    }

    // MARK: In the show

    /// Alice wins Yapper, Night Owl, Early Bird, and Weekend Warrior most overall. Per message (100+ messages): Bob takes
    /// Night Owl (40%), Alice sweeps Early Bird, Dana takes Weekend (90%). Leads: Night Owl 102/82, Weekend 302/92.
    func show(_ mode: ScoringSettings.Mode = .both, spotlight: Int?, limit: Int? = nil) -> AwardShow {
        let boards = [
            game.board("messages", [("alice", 500), ("bob", 200), ("dana", 100)]),
            game.board("nightOwl", [("alice", 100), ("bob", 80)]),
            game.board("earlyBird", [("alice", 100), ("bob", 10)]),
            game.board("weekend", [("alice", 300), ("dana", 90)]),
        ]
        return AwardShow(boards: boards, afterHoursBoards: [], users: game.users, hidden: [], hostID: "host",
                         maxAwardsPerPerson: limit, shares: ShareOfTotal(boards: boards),
                         scoring: ScoringSettings(mode: mode, spotlight: spotlight))
    }

    func swapped(_ show: AwardShow) -> Set<String> {
        Set(show.tiles.flatMap(\.tiles).filter { $0.perMessageLeads }.map(\.id))
    }

    @Test func theSpotlightHandsTheLeastDeservedBigSpotsToThePerMessageWinner() throws {
        #expect(swapped(show(spotlight: 3)) == ["night_owl"], "Yapper and the Early Bird sweep can't swap, so they use 2 of the 3")
        #expect(swapped(show(spotlight: 2)) == ["night_owl", "weekend"])
        #expect(swapped(show(spotlight: 4)).isEmpty)
        #expect(swapped(show(spotlight: nil)).isEmpty)
    }

    @Test func theSpotlightDoesNothingOutsideBoth() {
        #expect(swapped(show(.totals, spotlight: 1)).isEmpty)
        #expect(swapped(show(.perMessage, spotlight: 1)).isEmpty)
    }

    @Test func aSwappedAwardKeepsBothWinnersAndTheirRoles() throws {
        let show = show(spotlight: 3)
        let tile = try #require(show.tile("night_owl"))
        #expect(tile.winners.map(\.id) == ["alice"])
        #expect(tile.rateWinners.map(\.id) == ["bob"])
        #expect(show.roleWinners(of: tile) == ["alice", "bob"])
    }

    @Test func theCapComesFirstThenTheSpotlight() {
        // Max 2: Alice keeps Early Bird (90% lead) and Weekend (70%); Bob takes Yapper and sweeps Night Owl.
        // Spotlight 1 then leaves Alice the Early Bird sweep, so Weekend goes to Dana's per-message win.
        let show = show(spotlight: 1, limit: 2)
        #expect(show.tile("yapper")?.winners.map(\.id) == ["bob"])
        #expect(swapped(show) == ["weekend"])
    }

    // MARK: Order on the tile, stage, and posts

    @Test func aSwappedTileShowsPerMessageFirst() throws {
        let show = show(spotlight: 3)
        let swappedTile = try #require(show.tile("night_owl"))
        let normal = try #require(show.tile("weekend"))
        #expect(swappedTile.sides == [.perMessage, .overall])
        #expect(normal.sides == [.overall, .perMessage])
        #expect(swappedTile.sideLines == [
            AwardShow.Tile.SideLine(side: .perMessage, winners: swappedTile.rateWinners.map(\.entry), stat: "40%"),
            AwardShow.Tile.SideLine(side: .overall, winners: swappedTile.winners, stat: "100"),
        ])
        #expect(normal.sideLines.map(\.side) == [.overall, .perMessage])
        #expect(swappedTile.everyWinner.map(\.id) == ["bob", "alice"])
        #expect(normal.everyWinner.map(\.id) == ["alice", "dana"])
    }

    @Test func theMainWinnersAreWhoeverHasTheBigSpot() throws {
        let both = show(spotlight: 3)
        #expect(try #require(both.tile("night_owl")).mainWinners.map(\.id) == ["bob"])
        #expect(try #require(both.tile("weekend")).mainWinners.map(\.id) == ["alice"])
        #expect(try #require(both.tile("early_bird")).mainWinners.map(\.id) == ["alice"])
        #expect(try #require(show(.perMessage, spotlight: nil).tile("weekend")).mainWinners.map(\.id) == ["dana"])
    }

    @Test func aSwappedRevealPostNamesThePerMessageWinnerFirst() throws {
        let show = show(spotlight: 3)
        #expect(SlidePost.winnersText(try #require(show.tile("night_owl")))
                == " — per message: **Bob** (40% of their messages), most overall: **Alice** (100)")
        #expect(SlidePost.winnersText(try #require(show.tile("weekend")))
                == " — most overall: **Alice** (300), per message: **Dana** (90% of their messages)")
    }
}
