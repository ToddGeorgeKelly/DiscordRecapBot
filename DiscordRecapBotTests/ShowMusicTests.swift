import Foundation
import Testing
@testable import DiscordRecapBot

/// Which song plays for each show state, how quickly songs switch, and how loud they play.
struct ShowMusicTests {

    let sessions = ShowSessionTests()

    // MARK: Which section plays

    /// Before the show starts, the stage says "Starting soon": a waiting screen, so it plays the Stand by song.
    @Test func startingSoonPlaysTheStandBySong() {
        #expect(ShowMusic.section(for: nil, standingBy: false) == .standBy)
        #expect(ShowMusic.section(for: nil, standingBy: true) == .standBy)
    }

    @Test func theGridPlaysTheSelectionBoardSong() {
        #expect(ShowMusic.section(for: sessions.session(), standingBy: false) == .grid)
    }

    @Test func anAwardBeforeVotingOpensKeepsTheGridSong() {
        var session = sessions.session()
        session.select("yapper")
        #expect(ShowMusic.section(for: session, standingBy: false) == .grid)
    }

    @Test func openVotingPlaysTheVotingSong() {
        var session = sessions.session()
        session.selectAndOpenVoting("yapper")
        #expect(ShowMusic.section(for: session, standingBy: false) == .voting)
    }

    @Test func theRevealSongPlaysFromTheRevealThroughTheWinnerAndTheChart() {
        var session = sessions.session()
        session.selectAndOpenVoting("yapper")
        session.reveal()
        #expect(ShowMusic.section(for: session, standingBy: false) == .reveal)
        session.showChart()
        #expect(ShowMusic.section(for: session, standingBy: false) == .reveal)
        session.backToGrid()
        #expect(ShowMusic.section(for: session, standingBy: false) == .grid)
    }

    @Test func aServerMostsTileIsRevealedSoItPlaysTheRevealSong() {
        var session = sessions.mostsSession()
        session.select("mosts-busiestDay")
        #expect(ShowMusic.section(for: session, standingBy: false) == .reveal)
    }

    @Test func theFinalePlaysItsOwnSongThroughTheHaikusAndTheScoreboard() {
        var session = sessions.votedSession(haikus: [sessions.haiku("h1")])
        session.toggleHaiku("h1")
        session.startFinale()
        #expect(session.screen == .haiku(0))
        #expect(ShowMusic.section(for: session, standingBy: false) == .finale)
        session.advance()
        #expect(session.screen == .scoreboard)
        #expect(ShowMusic.section(for: session, standingBy: false) == .finale)
    }

    @Test func theWrapScreenPlaysTheFinaleSong() {
        var session = sessions.session()
        session.startFinale()
        #expect(session.isWrapScreen)
        #expect(ShowMusic.section(for: session, standingBy: false) == .finale)
    }

    @Test func standingByOverridesWhateverIsOnStage() {
        var session = sessions.session()
        session.selectAndOpenVoting("yapper")
        #expect(ShowMusic.section(for: session, standingBy: true) == .standBy)
    }

    // MARK: Crossfades

    @Test func songsCrossfadeQuicklyAndTheRevealEvenQuicker() {
        #expect(ShowMusic.crossfade(from: .grid, to: .voting) == 1.5)
        #expect(ShowMusic.crossfade(from: .reveal, to: .grid) == 1.5)
        #expect(ShowMusic.crossfade(from: nil, to: .standBy) == 1.5)
        #expect(ShowMusic.crossfade(from: .grid, to: nil) == 1.5)
        #expect(ShowMusic.crossfade(from: .voting, to: .reveal) == 0.3)
        #expect(ShowMusic.crossfade(from: .grid, to: .reveal) == 0.3)
    }

    // MARK: Volume

    @Test func volumeIsMasterTimesSectionAndZeroWhenMuted() {
        #expect(ShowMusic.volume(master: 0.5, section: 0.8, muted: false) == 0.4)
        #expect(ShowMusic.volume(master: 1, section: 1, muted: true) == 0)
        #expect(ShowMusic.volume(master: 2, section: 1, muted: false) == 1)
        #expect(ShowMusic.volume(master: -1, section: 1, muted: false) == 0)
    }

    @Test func everySectionHasAHostFacingTitle() {
        #expect(ShowMusic.Section.allCases.map(\.title) == ["Selection board", "Voting", "Award reveal", "Finale", "Stand by"])
    }
}
