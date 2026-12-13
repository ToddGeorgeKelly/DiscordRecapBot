import Foundation
import Testing
@testable import DiscordRecapBot

/// Opening a tile with votes closed, picking Winner or Number, and Open Voting.
struct VotingRoundTests {

    let game = AwardShowTests()

    func session() -> ShowSession { ShowSession(show: game.show(), haikus: []) }

    @Test func openingATileShowsItWithVotesClosed() {
        var session = session()
        do { let result = session.select("yapper"); #expect(result) }
        #expect(session.currentTile?.state == .predicting)
        #expect(session.show.predicting == "yapper")
        #expect(!session.show.isVotingOpen)
        #expect(session.show.votingAward == nil)
        #expect(session.show.guessMode == .winner)
        // Nothing counts until voting opens, typed in or from chat.
        do { let result = session.enterPrediction(voterID: "bob", text: "alice"); #expect(result == nil) }
        let message = ChatMessage(id: "1", authorID: "carl", authorName: "Carl", content: "alice", date: game.at(1))
        do { let result = session.receive([message], for: "yapper"); #expect(result == 0) }
        #expect(session.show.votes.isEmpty)
    }

    @Test func openVotingStartsTakingVotes() {
        var session = session()
        session.select("yapper")
        do { let result = session.openVoting(); #expect(result) }
        #expect(session.show.isVotingOpen)
        #expect(session.show.votingAward == "yapper")
        do { let result = session.enterPrediction(voterID: "bob", text: "alice"); #expect(result == "Alice") }
        do { let result = session.openVoting(); #expect(!result, "already open") }
    }

    @Test func openVotingNeedsAnAwardInPlay() {
        var session = session()
        do { let result = session.openVoting(); #expect(!result) }
        session.select("yapper")
        session.reveal()
        do { let result = session.openVoting(); #expect(!result, "revealed") }
    }

    @Test func theModeCanChangeUntilVotingOpens() {
        var session = session()
        session.select("yapper")
        #expect(session.show.canChangeGuessMode)
        do { let result = session.setGuessMode(.number); #expect(result) }
        #expect(session.show.guessMode == .number)
        #expect(session.currentTile?.guessMode == .number)
        session.openVoting()
        #expect(!session.show.canChangeGuessMode)
        do { let result = session.setGuessMode(.winner); #expect(!result) }
        #expect(session.show.guessMode == .number)
    }

    @Test func theModeCantChangeWithoutAnAwardInPlay() {
        var session = session()
        do { let result = session.setGuessMode(.number); #expect(!result) }
        #expect(session.show.guessMode == .winner)
    }

    @Test func revealClosesVotingAndWorksWithoutEverOpening() {
        var session = session()
        session.select("yapper")
        session.reveal()
        #expect(session.currentTile?.state == .revealed)
        #expect(!session.show.isVotingOpen)
        #expect(session.show.predicting == nil)

        session.select("weekend")
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "bob")
        session.reveal()
        #expect(!session.show.isVotingOpen)
        #expect(session.currentTile?.correctGuessers.map(\.id) == ["bob"])
    }

    @Test func backToGridKeepsGuessesAndModeAndReopensClosed() {
        var session = session()
        session.select("yapper")
        session.setGuessMode(.number)
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "45")
        session.backToGrid()
        #expect(session.show.tile("yapper")?.state == .notRun)
        #expect(session.show.tile("yapper")?.guessMode == .number, "the kept guesses are numbers")

        session.select("yapper")
        #expect(!session.show.isVotingOpen, "back with votes closed")
        #expect(session.show.guessMode == .number)
        #expect(session.show.numberGuesses == ["bob": 45])
        #expect(!session.show.canChangeGuessMode, "its guesses are numbers")
        session.openVoting()
        session.reveal()
        #expect(session.currentTile?.numberScores.map(\.guesser.id) == ["bob"])
    }

    @Test func aRoundLeftWithNoGuessesCanSwitchMode() {
        var session = session()
        session.select("yapper")
        session.setGuessMode(.number)
        session.openVoting()
        session.backToGrid()
        session.select("yapper")
        #expect(session.show.canChangeGuessMode)
        do { let result = session.setGuessMode(.winner); #expect(result) }
    }

    @Test func runAgainForgetsTheGuessesAndTheModeAndStartsClosed() {
        var session = session()
        session.select("yapper")
        session.setGuessMode(.number)
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "50")
        session.reveal()
        #expect(session.show.scoreboard.map(\.points) == [3])
        session.runAgain("yapper")
        #expect(session.currentTile?.state == .predicting)
        #expect(!session.show.isVotingOpen)
        #expect(session.show.guessMode == .winner)
        #expect(session.show.numberGuesses.isEmpty)
        #expect(session.show.scoreboard.isEmpty, "points taken back")
    }

    @Test func statusSaysWhetherVotingIsOpen() {
        var session = session()
        session.select("yapper")
        #expect(session.status == "🗣️ Certified Yapper: voting not open yet")
        session.openVoting()
        #expect(session.status == "🗣️ Certified Yapper: taking predictions (0 votes)")
        session.backToGrid()
        session.select("yapper")
        session.setGuessMode(.number)
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "12")
        #expect(session.status == "🗣️ Certified Yapper: taking number guesses (1 guess)")
    }

    @Test func theAnnouncementSlideComesUpWhenVotingOpens() {
        var session = session()
        var before = session
        session.select("yapper")
        #expect(Slide.changes(from: before, to: session) == [])
        before = session
        session.openVoting()
        #expect(Slide.changes(from: before, to: session) == [.awardOpened("yapper")])
    }

    @Test func spaceStillRevealsWithVotesClosed() {
        var session = session()
        session.select("yapper")
        session.advance()
        #expect(session.currentTile?.state == .revealed)
    }
}

/// Opening a tile and its voting in one go, for tests about what happens once votes are in.
extension ShowSession {
    @discardableResult
    mutating func selectAndOpenVoting(_ awardID: String, mode: AwardShow.GuessMode = .winner) -> Bool {
        guard select(awardID) else { return false }
        setGuessMode(mode)
        openVoting()
        return true
    }
}

extension AwardShow {
    @discardableResult
    mutating func openWithVoting(_ awardID: String, mode: GuessMode = .winner) -> Bool {
        guard open(awardID) else { return false }
        setGuessMode(mode)
        openVoting()
        return true
    }
}
