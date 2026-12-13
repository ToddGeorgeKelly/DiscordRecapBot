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

    @Test func theModeCanChangeUntilVotingOpensAndLocksWhileItsOpen() {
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
        #expect(session.show.canChangeGuessMode, "votes are closed, so the mode can change")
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

    // MARK: Stop, change mode, restart

    @Test func stopVotingClosesWithoutRevealingAndKeepsTheGuesses() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(1))
        do { let result = session.stopVoting(); #expect(result) }
        #expect(session.currentTile?.state == .predicting, "not revealed")
        #expect(!session.show.isVotingOpen)
        #expect(session.show.isVotingStopped)
        #expect(session.show.votingAward == nil, "chat isn't read while stopped")
        #expect(session.show.votes == ["bob": "alice"])
        do { let result = session.enterPrediction(voterID: "carl", text: "alice", at: game.at(2)); #expect(result == nil, "closed") }
        #expect(session.status == "🗣️ Certified Yapper: voting stopped (1 vote kept)")
        #expect(ShowMusic.section(for: session, standingBy: false) == .grid)
        do { let result = session.stopVoting(); #expect(!result, "already stopped") }
    }

    @Test func stopVotingNeedsVotingOpen() {
        var session = session()
        do { let result = session.stopVoting(); #expect(!result) }
        session.select("yapper")
        do { let result = session.stopVoting(); #expect(!result) }
        #expect(!session.show.isVotingStopped, "never opened is 'opens soon', not stopped")
    }

    @Test func reopeningAfterAStopKeepsTheGuessesAndTakesMore() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(1))
        session.stopVoting()
        do { let result = session.openVoting(); #expect(result) }
        #expect(session.show.isVotingOpen)
        #expect(!session.show.isVotingStopped)
        session.enterPrediction(voterID: "carl", text: "alice", at: game.at(3))
        #expect(session.show.votes == ["bob": "alice", "carl": "alice"])
        session.reveal()
        #expect(session.currentTile?.correctGuessers.map(\.id) == ["bob", "carl"])
    }

    @Test func whileStoppedTheModeCanChangeAndGuessesOfTheOtherKindDontCount() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(1))
        session.stopVoting()
        #expect(session.show.canChangeGuessMode)
        do { let result = session.setGuessMode(.number); #expect(result) }
        #expect(session.show.votes.isEmpty, "Bob's pick isn't a number")
        #expect(session.show.votesIn.isEmpty)
        session.openVoting()
        session.enterPrediction(voterID: "carl", text: "~700", at: game.at(3))
        #expect(session.show.numberGuesses == ["carl": 700])
        session.reveal()
        #expect(session.currentTile?.numberScores.map(\.guesser.id) == ["carl"])
        #expect(session.show.scoreboard.map(\.id) == ["carl"], "Bob's winner pick didn't play")
    }

    @Test func switchingTheModeBackBringsTheHeldGuessesBack() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(1))
        session.stopVoting()
        session.setGuessMode(.number)
        session.setGuessMode(.winner)
        #expect(session.show.votes == ["bob": "alice"])
    }

    @Test func restartVotingWipesTheGuessesAndOpensAgain() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(1))
        do { let result = session.restartVoting(at: game.at(5)); #expect(result) }
        #expect(session.show.isVotingOpen)
        #expect(session.show.isVotingRestarted)
        #expect(session.show.votes.isEmpty)
        // A message sent before the restart but read after it doesn't count.
        do { let result = session.enterPrediction(voterID: "carl", text: "alice", at: game.at(4)); #expect(result == nil) }
        do { let result = session.enterPrediction(voterID: "dana", text: "alice", at: game.at(6)); #expect(result == "Alice") }
        #expect(session.show.votes == ["dana": "alice"])
    }

    @Test func restartVotingWorksWhileStoppedButNotBeforeVotingEverOpened() {
        var session = session()
        session.select("yapper")
        do { let result = session.restartVoting(at: game.at(1)); #expect(!result, "nothing to restart yet") }
        #expect(!session.show.isVotingOpen)
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "alice", at: game.at(2))
        session.stopVoting()
        session.setGuessMode(.number)
        do { let result = session.restartVoting(at: game.at(3)); #expect(result) }
        #expect(session.show.isVotingOpen)
        #expect(session.show.guessMode == .number)
        session.setGuessMode(.winner)
        #expect(session.show.guessMode == .number, "locked while open")
        session.stopVoting()
        session.setGuessMode(.winner)
        #expect(session.show.votes.isEmpty, "Bob's pick was wiped, not just hidden")
        #expect(!session.show.isVotingRestarted, "the restart note goes once voting stops")
    }

    @Test func stoppingAndReopeningDoesntRepostTheAnnouncement() {
        var session = session()
        var queue = SlideQueue()
        func step(_ change: (inout ShowSession) -> Void) {
            let before = session
            change(&session)
            for slide in Slide.changes(from: before, to: session) {
                queue.add(slide, session: session, channelID: "c1", channelName: "general", policy: .always)
            }
        }
        step { $0.selectAndOpenVoting("yapper") }
        #expect(queue.takeReady()?.slide == .awardOpened("yapper"))
        step { $0.stopVoting() }
        step { $0.openVoting() }
        #expect(queue.takeReady() == nil, "a plain reopen isn't reannounced")
    }

    @Test func restartingOrReopeningInANewModeRepostsTheAnnouncement() {
        var session = session()
        var queue = SlideQueue()
        func step(_ change: (inout ShowSession) -> Void) {
            let before = session
            change(&session)
            for slide in Slide.changes(from: before, to: session) {
                queue.add(slide, session: session, channelID: "c1", channelName: "general", policy: .ask)
            }
        }
        step { $0.selectAndOpenVoting("yapper") }
        #expect(queue.waiting.count == 1)
        step { _ = $0.restartVoting(at: game.at(1)) }
        #expect(queue.waiting.map(\.slide) == [.awardOpened("yapper")], "the stale announcement gives way to the fresh one")
        #expect(queue.waiting.first?.id == 1)
        step { $0.stopVoting() }
        step { $0.setGuessMode(.number) }
        step { $0.openVoting() }
        #expect(queue.waiting.map(\.slide) == [.awardOpened("yapper")])
        #expect(queue.waiting.first?.session.currentTile?.guessMode == .number, "announces the number round")
        step { $0.stopVoting() }
        step { $0.openVoting() }
        #expect(queue.waiting.count == 1, "same mode again: no repost")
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
