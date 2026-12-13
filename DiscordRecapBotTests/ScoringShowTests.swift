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

    // MARK: Winners in the show

    /// Night owls at 100+ messages: Bob 40%, Alice 20%, Dana 0%; Carl (50 messages) doesn't qualify.
    /// Most overall: Alice 100, Bob 80, Carl 40.
    func show(_ mode: ScoringSettings.Mode, minMessages: Int = 100, countsTowardCap: Bool = true, limit: Int? = nil,
              nightOwl: [(String, Double)] = [("alice", 100), ("bob", 80), ("carl", 40)]) -> AwardShow {
        let boards = [
            game.board("messages", [("alice", 500), ("bob", 200), ("dana", 100), ("carl", 50)]),
            game.board("nightOwl", nightOwl),
        ]
        return AwardShow(boards: boards, afterHoursBoards: [], users: game.users, hidden: [], hostID: "host",
                         maxAwardsPerPerson: limit, shares: ShareOfTotal(boards: boards),
                         scoring: ScoringSettings(mode: mode, minMessages: minMessages, perMessageWinsCountTowardCap: countsTowardCap))
    }

    @Test func totalsLeavesEveryAwardAsACount() throws {
        let tile = try #require(show(.totals).tile("night_owl"))
        #expect(tile.scoring == .totals)
        #expect(tile.winners.map(\.id) == ["alice"])
        #expect(tile.rateWinners.isEmpty)
        #expect(show(.totals).rateRunnersUp(for: "night_owl").isEmpty)
    }

    @Test func perMessageGivesRateableAwardsToTheBestRate() throws {
        let show = show(.perMessage)
        let tile = try #require(show.tile("night_owl"))
        #expect(tile.scoring == .perMessage)
        #expect(tile.winners.isEmpty)
        #expect(tile.rateWinners.map(\.id) == ["bob"])
        #expect(tile.rateWinners.first?.valueText == "40%")
        #expect(tile.rateWinners.first?.captionText == "of their messages")
        #expect(tile.rateWinners.first?.detailText == "80 of 200")
        #expect(tile.everyWinner.map(\.id) == ["bob"])
        #expect(show.rateRunnersUp(for: "night_owl").map(\.id) == ["alice"], "nobody at 0%, nobody under the minimum")
        #expect(show.runnersUp(for: "night_owl").isEmpty)
        // Yapper isn't rate-able, so it stays a count.
        #expect(show.tile("yapper")?.scoring == .totals)
        #expect(show.tile("yapper")?.winners.map(\.id) == ["alice"])
    }

    @Test func bothGivesRateableAwardsTwoWinnersWithTheirOwnRunnersUp() throws {
        let show = show(.both)
        let tile = try #require(show.tile("night_owl"))
        #expect(tile.scoring == .both)
        #expect(tile.winners.map(\.id) == ["alice"])
        #expect(tile.rateWinners.map(\.id) == ["bob"])
        #expect(!tile.isSweep)
        #expect(tile.everyWinner.map(\.id) == ["alice", "bob"])
        #expect(show.runnersUp(for: "night_owl").map(\.id) == ["bob", "carl"])
        #expect(show.rateRunnersUp(for: "night_owl").map(\.id) == ["alice"])
    }

    @Test func theSamePersonCanSweepBoth() throws {
        let tile = try #require(show(.both, nightOwl: [("alice", 300), ("bob", 80)]).tile("night_owl"))
        #expect(tile.winners.map(\.id) == ["alice"])
        #expect(tile.rateWinners.map(\.id) == ["alice"])
        #expect(tile.isSweep)
        #expect(tile.everyWinner.map(\.id) == ["alice"])
    }

    @Test func aTieOnEitherSideSharesThatSide() throws {
        // Bob and Dana both at 50%.
        let tile = try #require(show(.both, nightOwl: [("alice", 100), ("bob", 100), ("dana", 50)]).tile("night_owl"))
        #expect(tile.winners.map(\.id) == ["alice", "bob"])
        #expect(tile.rateWinners.map(\.id) == ["bob", "dana"])
        #expect(!tile.isSweep)
    }

    @Test func inBothASideWithNobodyQualifyingLeavesTheOtherSide() throws {
        let tile = try #require(show(.both, minMessages: 1000).tile("night_owl"))
        #expect(tile.winners.map(\.id) == ["alice"])
        #expect(tile.rateWinners.isEmpty)
    }

    @Test func inPerMessageAnAwardNobodyQualifiesForIsCut() {
        #expect(show(.perMessage, minMessages: 1000).tile("night_owl") == nil)
        #expect(show(.perMessage, minMessages: 1000).tile("yapper") != nil)
    }

    @Test func onlyCountWinnersHaveAShareOfTheTotal() throws {
        let both = show(.both)
        let tile = try #require(both.tile("night_owl"))
        #expect(both.share(for: tile.winners[0], on: tile)?.percentText == "45% of all late-night messages")
        let perMessage = show(.perMessage)
        let rateTile = try #require(perMessage.tile("night_owl"))
        #expect(perMessage.share(for: rateTile.rateWinners[0].entry, on: rateTile) == nil)
    }

    // MARK: The reveal on stage

    @Test func eachTileKnowsHowItsRevealIsLaidOut() throws {
        #expect(try #require(show(.totals).tile("night_owl")).revealLayout == .counts)
        #expect(try #require(show(.perMessage).tile("night_owl")).revealLayout == .rates)
        #expect(try #require(show(.both).tile("night_owl")).revealLayout == .split)
        #expect(try #require(show(.both, nightOwl: [("alice", 300), ("bob", 80)]).tile("night_owl")).revealLayout == .sweep)
        #expect(try #require(show(.both, minMessages: 1000).tile("night_owl")).revealLayout == .counts)
        #expect(try #require(show(.both).tile("yapper")).revealLayout == .counts)
    }

    @Test func theStageLabelsHowARateableAwardIsScored() throws {
        func label(_ show: AwardShow, _ awardID: String = "night_owl") throws -> String? {
            show.scoringLabel(for: try #require(show.tile(awardID)))
        }
        #expect(try label(show(.totals)) == nil)
        #expect(try label(show(.perMessage)) == "Per message · 100+ messages")
        #expect(try label(show(.perMessage, minMessages: 50)) == "Per message · 50+ messages")
        #expect(try label(show(.both)) == "Two ways to win")
        #expect(try label(show(.both, nightOwl: [("alice", 300), ("bob", 80)])) == "Two ways to win")
        #expect(try label(show(.both, minMessages: 1000)) == nil, "only the count side is left")
        #expect(try label(show(.both), "yapper") == nil)
    }

    @Test func theStageCalledItLineSaysWhoEachCallerPickedOnlyWithTwoWinners() throws {
        func line(_ show: AwardShow, votes: [(String, String)]) throws -> String {
            var show = show
            show.openWithVoting("night_owl")
            for (voter, pick) in votes { show.receive(authorID: voter, content: pick, at: .now) }
            show.reveal()
            return try #require(show.tile("night_owl")).stageGuessersLine
        }
        #expect(try line(show(.both), votes: [("eve", "bob"), ("dana", "alice")]) == "✅ Dana (Alice), Eve (Bob)")
        #expect(try line(show(.both, nightOwl: [("alice", 300), ("bob", 80)]), votes: [("eve", "alice")]) == "✅ Eve")
        #expect(try line(show(.perMessage), votes: [("eve", "bob")]) == "✅ Eve")
        #expect(try line(show(.both), votes: []) == "Nobody saw it coming")
    }

    @Test func runnersUpReadTheirRateShort() throws {
        let percent = try #require(show(.perMessage).rateRunnersUp(for: "night_owl").first)
        #expect(percent.runnerUpText == "20% · 100 of 500")
        let replies = RateBoard.Row(id: "a", label: "A", people: ["a"], rate: 1.24, numerator: 124, denominator: 100,
                                    display: .perMessage, unit: RateBoard.Unit(one: "reply", many: "replies"))
        #expect(replies.runnerUpText == "1.2 per message")
    }

    @Test func aCountRunnerUpsShareReadsAsJustThePercent() {
        #expect(ShareOfTotal.Share(value: 412, total: 3870, phrase: "of all messages").percentOnlyText == "11%")
        #expect(ShareOfTotal.Share(value: 1, total: 3870, phrase: "of all messages").percentOnlyText == "<1%")
    }

    // MARK: The cap in the show

    @Test func aSweepIsOneAwardTowardTheShowsCap() {
        // Alice sweeps Night Owl (73% lead overall) and wins Yapper (60% lead): two awards, so she keeps Night Owl.
        let show = show(.both, limit: 1, nightOwl: [("alice", 300), ("bob", 80)])
        #expect(show.cappedPeople == ["Alice: kept 1 of 2"])
        #expect(show.tile("night_owl")?.winners.map(\.id) == ["alice"])
        #expect(show.tile("night_owl")?.rateWinners.map(\.id) == ["alice"])
        #expect(show.tile("yapper")?.winners.map(\.id) == ["bob"])
    }

    @Test func perMessageWinsCountTowardTheShowsCapUnlessTheHostSaysNot() {
        // Alice wins Yapper (60% lead) and Night Owl per message (60% vs 40%: 33% lead).
        let counted = show(.perMessage, limit: 1, nightOwl: [("alice", 300), ("bob", 80)])
        #expect(counted.cappedPeople == ["Alice: kept 1 of 2"])
        #expect(counted.tile("night_owl")?.rateWinners.map(\.id) == ["bob"])
        let uncounted = show(.perMessage, countsTowardCap: false, limit: 1, nightOwl: [("alice", 300), ("bob", 80)])
        #expect(uncounted.cappedPeople.isEmpty, "Yapper is her only counted win")
        #expect(uncounted.tile("night_owl")?.rateWinners.map(\.id) == ["alice"])
    }

    // MARK: The game

    @Test func inBothAGuessForEitherWinnerScores() throws {
        var show = show(.both)
        show.openWithVoting("night_owl")
        show.receive(authorID: "dana", content: "alice", at: .now)
        show.receive(authorID: "eve", content: "bob", at: .now)
        show.receive(authorID: "fred", content: "carl", at: .now)
        show.reveal()
        let tile = try #require(show.tile("night_owl"))
        #expect(tile.correctGuessers.map(\.id) == ["dana", "eve"])
        #expect(tile.correctCalls.map(\.guesser.id) == ["dana", "eve"])
        #expect(tile.correctCalls.map(\.pick.id) == ["alice", "bob"])
        #expect(tile.callLabels == ["Dana (Alice)", "Eve (Bob)"])
        #expect(show.scoreboard.first { $0.id == "eve" }?.points == 1)
        #expect(show.scoreboard.first { $0.id == "fred" }?.points == 0)
    }

    @Test func inPerMessageOnlyTheRateWinnerScores() throws {
        var show = show(.perMessage)
        show.openWithVoting("night_owl")
        show.receive(authorID: "dana", content: "alice", at: .now)
        show.receive(authorID: "eve", content: "bob", at: .now)
        show.reveal()
        #expect(show.tile("night_owl")?.correctGuessers.map(\.id) == ["eve"])
    }

    // MARK: Roles

    @Test func bothWinnersGetTheRole() throws {
        let both = show(.both)
        let tile = try #require(both.tile("night_owl"))
        #expect(both.roleWinners(of: tile) == ["alice", "bob"])
        let perMessage = show(.perMessage)
        #expect(perMessage.roleWinners(of: try #require(perMessage.tile("night_owl"))) == ["bob"])
    }

    // MARK: From the server's results

    @Test func aShowFromServerResultsUsesTheScoringMode() throws {
        let stats = RecapStatsTests()
        let server = stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "alice"), stats.message("3", by: "bob")])
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        #expect(results.makeShow(hostID: "").scoring == ScoringSettings())
        let both = ScoringSettings(mode: .both, minMessages: 1)
        #expect(results.makeShow(hostID: "", scoring: both).scoring == both)
    }

    // MARK: !recap ranks

    /// Same night owls as the show: Bob 40%, Alice 20%; Carl has too few messages.
    var recapBoards: [Leaderboard] {
        [game.board("messages", [("alice", 500), ("bob", 200), ("dana", 100), ("carl", 50)]),
         game.board("nightOwl", [("alice", 100), ("bob", 80), ("carl", 40)])]
    }

    func nightOwlRank(_ userID: String, _ mode: ScoringSettings.Mode) -> PersonalRecap.Rank? {
        PersonalRecap.bestRanks(for: userID, boards: recapBoards, awards: Award.all, scoring: ScoringSettings(mode: mode), limit: 100)
            .first { $0.boardID == "nightOwl" }
    }

    @Test func totalsRanksAreCounts() throws {
        let bob = try #require(nightOwlRank("bob", .totals))
        #expect(bob.rank == 2)
        #expect(bob.rate == nil)
        #expect(bob.value == "80")
    }

    @Test func perMessageRanksAreRatesWithTheirText() throws {
        let bob = try #require(nightOwlRank("bob", .perMessage))
        #expect(bob.rank == 1)
        #expect(bob.entrants == 2, "Alice and Bob qualify above 0%")
        #expect(bob.rate?.valueText == "40%")
        #expect(bob.value == "40% of their messages")
        #expect(bob.share == nil)
        #expect(nightOwlRank("alice", .perMessage)?.rank == 2)
        // Yapper isn't rate-able.
        #expect(PersonalRecap.bestRanks(for: "bob", boards: recapBoards, awards: Award.all,
                                        scoring: ScoringSettings(mode: .perMessage)).first { $0.boardID == "messages" }?.rate == nil)
    }

    @Test func someoneBelowTheMinimumKeepsTheirCountRank() throws {
        let carl = try #require(nightOwlRank("carl", .perMessage))
        #expect(carl.rank == 3)
        #expect(carl.rate == nil)
    }

    @Test func bothKeepsWhicheverRankIsBetter() throws {
        let bob = try #require(nightOwlRank("bob", .both))
        #expect(bob.rank == 1)
        #expect(bob.rate != nil)
        let alice = try #require(nightOwlRank("alice", .both))
        #expect(alice.rank == 1)
        #expect(alice.rate == nil)
    }

    @Test func recapAwardsFollowTheScoringMode() {
        let names = ["alice": "Alice", "bob": "Bob"]
        func won(_ userID: String, _ mode: ScoringSettings.Mode) -> Bool {
            PersonalRecap.awardsWon(by: userID, awards: Award.all, boards: recapBoards, names: names,
                                    scoring: ScoringSettings(mode: mode)).contains { $0.id == "night_owl" }
        }
        #expect(won("alice", .totals) && !won("bob", .totals))
        #expect(!won("alice", .perMessage) && won("bob", .perMessage))
        #expect(won("alice", .both) && won("bob", .both))
    }

    // MARK: CSV

    @Test func theCSVAddsAPerMessageBoardAfterEachRateableAwardsCountBoard() {
        let boards = recapBoards + [game.board("repliesReceived", [("bob", 280), ("alice", 50)])]
        let csv = CSVExport.csv(for: boards, awards: Award.all, minMessages: 100)
        #expect(csv == """
            Leaderboard,Rank,Name,Value,Detail
            messages,1,Alice,500,
            messages,2,Bob,200,
            messages,3,Dana,100,
            messages,4,Carl,50,
            nightOwl,1,Alice,100,
            nightOwl,2,Bob,80,
            nightOwl,3,Carl,40,
            Night Owl per message,1,Bob,0.4,80 of 200
            Night Owl per message,2,Alice,0.2,100 of 500
            Night Owl per message,3,Dana,0,0 of 100
            repliesReceived,1,Bob,280,
            repliesReceived,2,Alice,50,
            Conversation Starter per message,1,Bob,1.4,280 replies on 200 messages
            Conversation Starter per message,2,Alice,0.1,50 replies on 500 messages
            Conversation Starter per message,3,Dana,0,0 replies on 100 messages

            """)
    }

    @Test func theCSVWithoutAwardsHasNoPerMessageBoards() {
        #expect(!CSVExport.csv(for: recapBoards).contains("per message"))
    }

    // MARK: Posted slide text

    func revealedPost(_ show: AwardShow, _ awardID: String, votes: [(String, String)] = []) -> SlidePost {
        var session = ShowSession(show: show, haikus: [])
        session.selectAndOpenVoting(awardID)
        for (voter, pick) in votes { session.enterPrediction(voterID: voter, text: pick) }
        session.reveal()
        return SlidePost(id: 0, slide: .awardRevealed(awardID), session: session, channelID: "c1", channelName: "general")
    }

    @Test func aPerMessagePostSaysTheRate() {
        #expect(revealedPost(show(.perMessage), "night_owl", votes: [("eve", "bob")]).content == """
            🦉 **Night Owl** goes to **Bob** — 40% of their messages!
            ✅ Eve
            """)
    }

    @Test func aBothPostNamesBothWinnersAndWhoEachCallerPicked() {
        #expect(revealedPost(show(.both), "night_owl", votes: [("eve", "bob"), ("dana", "alice")]).content == """
            🦉 **Night Owl** — most overall: **Alice** (100), per message: **Bob** (40% of their messages)!
            ✅ Dana (Alice), Eve (Bob)
            """)
    }

    @Test func aSweepPostNamesTheWinnerOnce() {
        #expect(revealedPost(show(.both, nightOwl: [("alice", 300), ("bob", 80)]), "night_owl", votes: [("eve", "alice")]).content == """
            🦉 **Night Owl** goes to **Alice** — most overall (300) and per message (60% of their messages)!
            ✅ Eve
            """)
    }

    @Test func aBothPostWithOneSideReadsLikeThatSide() {
        #expect(revealedPost(show(.both, minMessages: 1000), "night_owl").content == """
            🦉 **Night Owl** goes to **Alice**!
            Nobody saw it coming
            """)
    }

    @Test func thePerMessageGIFAwardLinksAndPrefetchesTheRateWinnersGIFs() {
        let alice = GIFRef(key: "tenor:1", label: "a", link: "https://tenor.com/view/a-gif-1", sources: [])
        let bob = GIFRef(key: "tenor:2", label: "b", link: "https://tenor.com/view/b-gif-2", sources: [])
        let show = AwardShow(boards: [game.board("messages", [("alice", 500), ("bob", 200)]),
                                      game.board("gifs", [("alice", 100), ("bob", 80)])],
                             afterHoursBoards: [], users: game.users, hidden: [], hostID: "host",
                             gifs: ShowGIFs(byPerson: ["alice": alice, "bob": bob]), scoring: ScoringSettings(mode: .perMessage))
        #expect(show.gifsToPrefetch.map(\.key) == ["tenor:2", "tenor:1"])
        #expect(revealedPost(show, "gif").content == """
            📼 **Reaction GIF Dispenser** goes to **Bob** — 40% of their messages!
            Nobody saw it coming
            Bob’s go-to GIF: https://tenor.com/view/b-gif-2
            Alice: https://tenor.com/view/a-gif-1
            """)
    }
}
