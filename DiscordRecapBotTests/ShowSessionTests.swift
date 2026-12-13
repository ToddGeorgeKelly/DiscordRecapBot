import Foundation
import Testing
@testable import DiscordRecapBot

/// Running the show on stage: which screen is up, the host's buttons, the finale, and what the stage draws.
struct ShowSessionTests {

    let game = AwardShowTests()

    func haiku(_ id: String) -> Haiku.Found {
        Haiku.Found(messageID: id, lines: ["a", "b", "c"], author: "Alice", authorID: "alice", channel: "#general", date: .now)
    }

    func session(haikus: [Haiku.Found] = []) -> ShowSession {
        ShowSession(show: game.show(), haikus: haikus)
    }

    /// A show where Bob predicted the Yapper award and it was revealed, so the scoreboard has someone on it.
    func votedSession(haikus: [Haiku.Found] = []) -> ShowSession {
        var session = session(haikus: haikus)
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        session.backToGrid()
        return session
    }

    // MARK: Award show additions

    @Test func votersAreEveryoneButBotsHiddenPeopleAndTheHostSortedByName() {
        let show = game.show(hidden: ["dana"])
        #expect(show.voters.map(\.id) == ["alice", "bob", "carl", "eve", "fred", "gina"])
        #expect(show.voters.first?.names == ["Alice"])
    }

    @Test func runnersUpAreTheNextFourAfterTheWinners() {
        let show = AwardShow(boards: [
            game.board("messages", [("alice", 9), ("bob", 8), ("carl", 7), ("dana", 6), ("eve", 5), ("fred", 4), ("gina", 0)]),
            game.board("weekend", [("bob", 7), ("carl", 7), ("alice", 2), ("dana", 0)]),
            game.board("averageLength", [("alice", 40), ("bob", 9), ("carl", 3), ("dana", 3), ("eve", 0)]),
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host")
        #expect(show.runnersUp(for: "yapper").map(\.id) == ["bob", "carl", "dana", "eve"])
        // Tied winners aren't runners-up, and nobody with zero is.
        #expect(show.runnersUp(for: "weekend").map(\.id) == ["alice"])
        // "Least" awards count up from the bottom, skipping zeros.
        #expect(show.runnersUp(for: "few_words").map(\.id) == ["bob", "alice"])
        #expect(show.runnersUp(for: "nope").isEmpty)
    }

    @Test func progressCountsRevealedTilesOnTheGrid() {
        var session = session()
        let ids = session.show.tiles.flatMap(\.tiles).map(\.id)
        #expect(ids.count == 5)
        #expect(session.show.progress == "5 awards tonight")
        session.selectAndOpenVoting("yapper")
        #expect(session.show.progress == "5 awards tonight", "a predicting tile isn't revealed yet")
        session.reveal()
        #expect(session.show.progress == "1 of 5 awards revealed")
        for id in ids {
            session.selectAndOpenVoting(id)
            session.reveal()
            session.backToGrid()
        }
        #expect(session.show.progress == "All 5 awards revealed")
    }

    @Test func progressWithOneAwardIsSingular() {
        let show = AwardShow(boards: [game.board("weekend", [("bob", 7), ("alice", 2)])], afterHoursBoards: [],
                             users: game.users, hidden: [], hostID: "host")
        var session = ShowSession(show: show, haikus: [])
        #expect(session.show.progress == "1 award tonight")
        session.selectAndOpenVoting("weekend")
        session.reveal()
        #expect(session.show.progress == "The award is revealed")
    }

    @Test func aTileCanBeLookedUpAndNamesResolved() {
        let show = game.show()
        #expect(show.tile("yapper")?.award.name == "Certified Yapper")
        #expect(show.tile("nope") == nil)
        #expect(show.name(of: "bob") == "Bob")
        #expect(show.name(of: "stranger") == "stranger")
    }

    // MARK: Screens

    @Test func pickingAnUnrunTileOpensVotesAndZoomsIn() {
        var session = session()
        #expect(session.screen == .grid)
        do { let result = session.selectAndOpenVoting("yapper"); #expect(result) }
        #expect(session.screen == .award("yapper"))
        #expect(session.show.predicting == "yapper")
        #expect(session.currentTile?.state == .predicting)
    }

    @Test func leavingAnUnrevealedAwardClosesItsVotesSoOtherTilesCanOpen() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.backToGrid()
        #expect(session.screen == .grid)
        #expect(session.show.predicting == nil, "going back closes the votes")
        #expect(session.show.tile("yapper")?.state == .notRun)
        do { let result = session.selectAndOpenVoting("weekend"); #expect(result) }
        #expect(session.screen == .award("weekend"))
        #expect(session.show.votes.isEmpty, "another award starts with no guesses")
    }

    @Test func reopeningALeftAwardBringsBackItsGuesses() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.backToGrid()
        session.selectAndOpenVoting("weekend")
        session.backToGrid()
        session.selectAndOpenVoting("yapper")
        #expect(session.show.predicting == "yapper")
        #expect(session.show.votes == ["bob": "alice"])
    }

    @Test func runAgainForgetsTheSavedGuessesOfALeftAward() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.backToGrid()
        session.runAgain("yapper")
        session.selectAndOpenVoting("yapper")
        #expect(session.show.votes.isEmpty)
    }

    @Test func startingTheFinaleClosesOpenVotes() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.startFinale()
        #expect(session.show.predicting == nil)
        #expect(session.show.tile("yapper")?.state == .notRun)
    }

    @Test func aRevealedTileCanBeViewedAgainWithoutReopeningVotes() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.reveal()
        session.backToGrid()
        do { let result = session.selectAndOpenVoting("yapper"); #expect(result) }
        #expect(session.screen == .award("yapper"))
        #expect(session.currentTile?.state == .revealed)
        #expect(session.show.predicting == nil)
    }

    @Test func revealOnlyWorksOnThePredictingAwardScreen() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.backToGrid()
        session.reveal()
        #expect(session.show.tile("yapper")?.state == .notRun, "no reveal from the grid")
        session.selectAndOpenVoting("yapper")
        session.reveal()
        #expect(session.currentTile?.state == .revealed)
        #expect(session.screen == .award("yapper"))
    }

    @Test func runAgainFromTheGridResetsTheTile() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.reveal()
        session.backToGrid()
        session.runAgain("yapper")
        #expect(session.show.tile("yapper")?.state == .notRun)
        #expect(session.screen == .grid)
    }

    @Test func runAgainOnTheAwardScreenPutsItBackInPlayWithVotesClosed() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        session.runAgain("yapper")
        #expect(session.screen == .award("yapper"))
        #expect(session.currentTile?.state == .predicting)
        #expect(!session.show.isVotingOpen)
        #expect(session.show.votes.isEmpty)
    }

    @Test func spaceRevealsThenGoesBackToTheGrid() {
        var session = session()
        session.advance()
        #expect(session.screen == .grid, "nothing to do on the grid")
        session.selectAndOpenVoting("yapper")
        session.advance()
        #expect(session.currentTile?.state == .revealed)
        session.advance()
        #expect(session.screen == .grid)
    }

    // MARK: Predictions typed in by the host

    @Test func enteringAPredictionSaysWhoItMatched() {
        var session = session()
        do { let result = session.enterPrediction(voterID: "bob", text: "alice"); #expect(result == nil, "votes aren't open yet") }
        session.selectAndOpenVoting("yapper")
        do { let result = session.enterPrediction(voterID: "bob", text: "alice"); #expect(result == "Alice") }
        do { let result = session.enterPrediction(voterID: "carl", text: "<@dana>"); #expect(result == "Dana") }
        do { let result = session.enterPrediction(voterID: "dana", text: "who knows"); #expect(result == nil) }
        #expect(session.show.votes == ["bob": "alice", "carl": "dana"])
    }

    @Test func aLaterPredictionReplacesTheEarlierOne() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.enterPrediction(voterID: "bob", text: "carl")
        #expect(session.show.votes == ["bob": "carl"])
    }

    // MARK: Finale

    @Test func finaleHaikusPlayInTheOrderTheHostPickedThem() {
        var session = session(haikus: [haiku("1"), haiku("2"), haiku("3")])
        session.toggleHaiku("3")
        session.toggleHaiku("1")
        session.toggleHaiku("2")
        session.toggleHaiku("2") // unpicked
        #expect(session.finaleHaikus.map(\.id) == ["3", "1"])
        #expect(session.isPicked("1"))
        #expect(!session.isPicked("2"))
    }

    @Test func finaleShowsEachHaikuThenTheScoreboard() {
        var session = votedSession(haikus: [haiku("1"), haiku("2")])
        session.toggleHaiku("1")
        session.toggleHaiku("2")
        session.startFinale()
        #expect(session.screen == .haiku(0))
        #expect(session.currentHaiku?.id == "1")
        session.advance()
        #expect(session.screen == .haiku(1))
        session.previous()
        #expect(session.screen == .haiku(0))
        session.previous()
        #expect(session.screen == .haiku(0), "can't go back past the first")
        session.advance()
        session.advance()
        #expect(session.screen == .scoreboard)
        session.advance()
        #expect(session.screen == .scoreboard)
        session.previous()
        #expect(session.screen == .haiku(1))
    }

    @Test func finaleWithNoHaikusGoesStraightToTheScoreboard() {
        var session = votedSession()
        session.startFinale()
        #expect(session.screen == .scoreboard)
        #expect(!session.isWrapScreen)
        session.previous()
        #expect(session.screen == .scoreboard)
    }

    @Test func withNoVotesTheFinaleEndsOnTheLastHaiku() {
        var session = session(haikus: [haiku("1"), haiku("2")])
        session.toggleHaiku("1")
        session.toggleHaiku("2")
        #expect(!session.hasScoreboard)
        session.startFinale()
        session.advance()
        #expect(session.screen == .haiku(1))
        #expect(session.isLastSlide)
        session.advance()
        #expect(session.screen == .haiku(1), "no empty scoreboard after the last haiku")
    }

    @Test func votesOnAnAwardThatWasNeverRevealedDontMakeAScoreboard() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.backToGrid()
        #expect(!session.hasScoreboard)
    }

    @Test func withNoVotesAndNoHaikusTheFinaleEndsOnTheWrapScreen() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.startFinale()
        #expect(session.screen == .scoreboard, "nothing to score, so the stage says \"That's a wrap!\"")
        #expect(session.isWrapScreen)
        #expect(session.isLastSlide)
        #expect(session.show.predicting == nil)
        session.previous()
        #expect(session.screen == .scoreboard)
    }

    @Test func theFinaleButtonSaysWhatItWillPlay() {
        var session = session(haikus: [haiku("1"), haiku("2")])
        #expect(session.finalePlan == "Ends the show on a “That's a wrap!” screen. Pick haikus below, or get votes on a revealed award, to show more.")
        session.toggleHaiku("1")
        #expect(session.finalePlan == "Plays 1 haiku, then ends the show.")
        session.toggleHaiku("2")
        #expect(session.finalePlan == "Plays 2 haikus, then ends the show.")

        var voted = votedSession(haikus: [haiku("1")])
        #expect(voted.finalePlan == "Shows the prediction scoreboard.")
        voted.toggleHaiku("1")
        #expect(voted.finalePlan == "Plays 1 haiku, then the prediction scoreboard.")
    }

    @Test func theScoreboardAndLastHaikuAreTheLastSlides() {
        var session = votedSession(haikus: [haiku("1")])
        session.toggleHaiku("1")
        session.startFinale()
        #expect(!session.isLastSlide)
        session.advance()
        #expect(session.isLastSlide)
    }

    // MARK: Status

    @Test func statusDescribesWhatsOnStage() {
        var session = session(haikus: [haiku("1")])
        session.toggleHaiku("1")
        #expect(session.status == "The grid")
        session.selectAndOpenVoting("yapper")
        #expect(session.status == "🗣️ Certified Yapper: taking predictions (0 votes)")
        session.enterPrediction(voterID: "bob", text: "alice")
        #expect(session.status == "🗣️ Certified Yapper: taking predictions (1 vote)")
        session.reveal()
        #expect(session.status == "🗣️ Certified Yapper: revealed")
        session.startFinale()
        #expect(session.status == "Finale: haiku 1 of 1")
        session.advance()
        #expect(session.status == "Finale: scoreboard")
    }

    // MARK: Stage helpers

    @Test func initialsTakeTheFirstLetterOfUpToTwoWords() {
        #expect(AwardShow.initials("Alice Smith") == "AS")
        #expect(AwardShow.initials("bob") == "B")
        #expect(AwardShow.initials("ally_cat") == "AC")
        #expect(AwardShow.initials("Mary Jane Watson") == "MJ")
        #expect(AwardShow.initials("Alice & Bob") == "AB")
        #expect(AwardShow.initials("  ") == "?")
        #expect(AwardShow.initials("🦊 Fox") == "F")
        #expect(AwardShow.initials("🦊") == "🦊")
    }

    @Test func valuesShowWholeNumbersPlainAndOthersToOnePlace() {
        #expect(AwardShow.format(1234) == 1234.formatted())
        #expect(AwardShow.format(42.56) == 42.6.formatted(.number.precision(.fractionLength(1))))
    }

    // MARK: From server results

    @Test func serverResultsHideOmittedAndFormerMembers() {
        let stats = RecapStatsTests()
        var server = stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "bob")])
        server.memberIDs = ["alice", "carl"]
        var results = ServerResults(archive: server, omitted: ["carl"], nsfwOverride: nil)
        #expect(results.hidden == ["carl"])
        results.setOmitsFormerMembers(true)
        #expect(results.hidden == ["carl", "bob"])
    }

    @Test func aShowFromServerResultsUsesItsRenamesSettingsAndHiddenPeople() {
        let stats = RecapStatsTests()
        let server = stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "bob"), stats.message("3", by: "bob")])
        var custom = CustomAwardSettings()
        custom.renames["yapper"] = Award.Rename(name: "Chatterbox")
        let results = ServerResults(archive: server, omitted: ["carl"], nsfwOverride: nil,
                                    awardSettings: AwardSettings(overrides: ["weekend": .hide]), customAwards: custom)
        let show = results.makeShow(hostID: "")
        #expect(show.tile("yapper")?.award.name == "Chatterbox")
        #expect(show.tile("yapper")?.winners.map(\.id) == ["bob"])
        #expect(show.tile("weekend") == nil)
        #expect(!show.voters.map(\.id).contains("carl"))
        #expect(show.includesAfterHours == false, "no NSFW channels")
    }

    @Test func aShowIncludesAfterHoursWhenTheServerHasNSFWChannels() {
        let stats = RecapStatsTests()
        var server = stats.archive([stats.message("1", by: "alice", channel: "spicy")])
        server.channels.append(ArchivedChannel(id: "spicy", name: "spicy", status: .complete, isNSFW: true))
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        let show = results.makeShow(hostID: "")
        #expect(show.includesAfterHours)
        #expect(show.tiles.last?.column == .award(.afterHours))
    }

    // MARK: Server Mosts

    func mostsSession() -> ShowSession {
        ShowSession(show: game.show(mosts: game.twoMosts), haikus: [])
    }

    @Test func selectingAServerMostsTileGoesStraightToItsReveal() {
        var session = mostsSession()
        do { let result = session.selectAndOpenVoting("mosts-busiestDay"); #expect(result) }
        #expect(session.screen == .award("mosts-busiestDay"))
        #expect(session.currentTile?.state == .revealed)
        #expect(session.show.predicting == nil)
        #expect(session.status == "\(ServerMosts.Stat.busiestDay.emoji) Busiest day: revealed")
        session.advance()
        #expect(session.screen == .grid)
        #expect(session.show.progress == "1 of 7 awards revealed")
    }

    @Test func serverMostsRevealsAloneDontMakeAScoreboard() {
        var session = mostsSession()
        session.selectAndOpenVoting("mosts-busiestDay")
        session.backToGrid()
        #expect(!session.hasScoreboard)
    }

    @Test func runningAServerMostsTileAgainOnItsScreenShowsItAgain() {
        var session = mostsSession()
        session.selectAndOpenVoting("mosts-topWords")
        session.runAgain("mosts-topWords")
        #expect(session.currentTile?.state == .revealed)
        #expect(session.show.predicting == nil)
    }

    @Test func leavingServerMostsOutTakesTheStageBackToTheGrid() {
        var session = mostsSession()
        session.selectAndOpenVoting("mosts-topWords")
        session.setIncludesServerMosts(false)
        #expect(session.screen == .grid)
        #expect(session.show.tile("mosts-topWords") == nil)
        session.setIncludesServerMosts(true)
        #expect(session.show.tile("mosts-topWords")?.state == .revealed, "turning it back on keeps what was shown")
        // An ordinary award on screen stays put.
        session.selectAndOpenVoting("yapper")
        session.setIncludesServerMosts(false)
        #expect(session.screen == .award("yapper"))
        #expect(session.show.predicting == "yapper")
    }

    @Test func aShowGetsTheServersMostsColumn() {
        let stats = RecapStatsTests()
        let server = stats.archive([stats.message("1", by: "alice", "pizza pizza")])
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        let show = results.makeShow(hostID: "")
        let ids = show.tiles.first { $0.column == .serverMosts }?.tiles.map(\.id)
        #expect(ids == results.serverMosts.stats.map { "mosts-" + $0.id })
        #expect(ids?.isEmpty == false)
    }
}
