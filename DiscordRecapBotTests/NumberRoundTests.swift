import Foundation
import Testing
@testable import DiscordRecapBot

/// Number rounds: guessing the main winner's number, read loosely from chat, scored 3/2/1 for the closest.
struct NumberRoundTests {

    let game = AwardShowTests()

    // MARK: Reading a guess

    @Test(arguments: [
        ("1500", 1500.0), ("1,500", 1500), ("1.5k", 1500), ("~2k msgs", 2000), ("42%", 42), ("i think 300 or 400", 300),
        ("12.5", 12.5), ("1,234,567", 1_234_567), ("2K", 2000), ("1.2m", 1_200_000), ("-40", 40), (".5", 0.5),
        ("<@123456> 77", 77), ("<:pog:998877> 5", 5), ("5 messages", 5), ("1,5", 1), ("it's 2kids", 2),
    ])
    func readsTheFirstNumber(_ text: String, _ expected: Double) {
        #expect(AwardShow.numberGuess(in: text) == expected, "\(text)")
    }

    @Test(arguments: ["alice", "", "no idea!", "<@123456>", "k", "%"])
    func ignoresMessagesWithoutANumber(_ text: String) {
        #expect(AwardShow.numberGuess(in: text) == nil, "\(text)")
    }

    // MARK: Scoring

    @Test func closestThreeGet321() {
        let points = AwardShow.numberPoints(["a": 48, "b": 60, "c": 30, "d": 50, "e": 100], target: 50)
        #expect(points == ["d": 3, "a": 2, "b": 1])
    }

    @Test func tiesShareAPlaceAndTheNextDistanceTakesTheNextPlace() {
        // 45 and 55 are both 5 away: 3 each. 40 is next (2), 70 after (1), 0 gets nothing.
        let points = AwardShow.numberPoints(["a": 45, "b": 55, "c": 40, "d": 70, "e": 0], target: 50)
        #expect(points == ["a": 3, "b": 3, "c": 2, "d": 1])
    }

    @Test func sameGuessesShareToo() {
        let points = AwardShow.numberPoints(["a": 10, "b": 10, "c": 10, "d": 30], target: 12)
        #expect(points == ["a": 3, "b": 3, "c": 3, "d": 2])
    }

    @Test func noGuessesNoPoints() {
        #expect(AwardShow.numberPoints([:], target: 5).isEmpty)
    }

    // MARK: A number round

    func numberSession() -> ShowSession {
        var session = ShowSession(show: game.show(), haikus: [])
        session.selectAndOpenVoting("yapper", mode: .number)
        return session
    }

    @Test func guessesCountOnlyWithANumberAndTheLastOneWins() {
        var session = numberSession()
        do { let result = session.enterPrediction(voterID: "bob", text: "maybe 40?"); #expect(result == "40") }
        do { let result = session.enterPrediction(voterID: "bob", text: "alice"); #expect(result == nil, "no number") }
        do { let result = session.enterPrediction(voterID: "carl", text: "1.5k"); #expect(result == "1,500") }
        do { let result = session.enterPrediction(voterID: "bob", text: "52"); #expect(result == "52") }
        #expect(session.show.numberGuesses == ["bob": 52, "carl": 1500])
        #expect(session.show.votes.isEmpty, "no winner picks in a number round")
        #expect(session.show.votesIn.map(\.id) == ["carl", "bob"])
        #expect(session.show.tally == nil)
    }

    @Test func theSameVotersAreLeftOut() {
        var show = game.show(hidden: ["eve"])
        show.openWithVoting("yapper", mode: .number)
        do { let result = show.receive(authorID: "host", content: "50", at: game.at(1)); #expect(!result) }
        do { let result = show.receive(authorID: "robo", content: "50", at: game.at(1)); #expect(!result) }
        do { let result = show.receive(authorID: "eve", content: "50", at: game.at(1)); #expect(!result) }
        do { let result = show.receive(authorID: "dana", content: "50", at: game.at(1)); #expect(result) }
        // An older message read late doesn't replace a newer guess.
        do { let result = show.receive(authorID: "dana", content: "10", at: game.at(0)); #expect(!result) }
        #expect(show.numberGuesses == ["dana": 50])
    }

    @Test func revealScoresTheGuessesAndTheTileShowsThem() {
        var session = numberSession()
        // Alice sent 50.
        session.enterPrediction(voterID: "bob", text: "45")
        session.enterPrediction(voterID: "carl", text: "55")
        session.enterPrediction(voterID: "dana", text: "40")
        session.enterPrediction(voterID: "eve", text: "70")
        session.enterPrediction(voterID: "fred", text: "1000")
        session.reveal()
        let tile = session.currentTile
        #expect(tile?.guessMode == .number)
        #expect(tile?.numberAnswer?.value == 50)
        #expect(tile?.numberAnswer?.text == "50")
        #expect(tile?.numberScores.map(\.guesser.name) == ["Bob", "Carl", "Dana", "Eve"])
        #expect(tile?.numberScores.map(\.points) == [3, 3, 2, 1])
        #expect(tile?.numberScores.first?.guess == 45)
        #expect(tile?.correctGuessers.map(\.name) == ["Bob", "Carl", "Dana", "Eve"])
        #expect(tile?.guessersLine == "🎯 Bob 3 · Carl 3 · +2 more")
        #expect(tile?.stageGuessersLine == "🎯 Bob 3 · Carl 3 · +2 more")
        #expect(session.show.scoreboard.map(\.name) == ["Bob", "Carl", "Dana", "Eve", "Fred"])
        #expect(session.show.scoreboard.map(\.points) == [3, 3, 2, 1, 0])
        #expect(session.show.scoreboard.map(\.rank) == [1, 1, 3, 4, 5])
    }

    @Test func tileLineWithThreeOrFewerScorers() {
        var session = numberSession()
        session.enterPrediction(voterID: "bob", text: "50")
        session.enterPrediction(voterID: "carl", text: "40")
        session.enterPrediction(voterID: "dana", text: "10")
        session.reveal()
        #expect(session.currentTile?.guessersLine == "🎯 Bob 3 · Carl 2 · Dana 1")
    }

    @Test func nobodyGuessingSaysSo() {
        var session = numberSession()
        session.reveal()
        #expect(session.currentTile?.guessersLine == "Nobody guessed")
        #expect(!session.hasScoreboard)
    }

    @Test func theScoreboardSumsWinnerAndNumberRounds() {
        var session = ShowSession(show: game.show(), haikus: [])
        session.selectAndOpenVoting("yapper", mode: .number)
        session.enterPrediction(voterID: "bob", text: "50") // 3
        session.enterPrediction(voterID: "carl", text: "20") // 2
        session.reveal()
        session.backToGrid()
        session.selectAndOpenVoting("weekend")
        session.enterPrediction(voterID: "carl", text: "carl") // +1
        session.enterPrediction(voterID: "bob", text: "alice") // 0
        session.reveal()
        #expect(session.show.scoreboard.map(\.name) == ["Bob", "Carl"])
        #expect(session.show.scoreboard.map(\.points) == [3, 3])
    }

    // MARK: The number to guess

    @Test func theNumberIsTheMainWinnersCount() {
        let show = game.show()
        let tile = show.tile("weekend")
        #expect(tile?.numberAnswer?.value == 7)
        #expect(tile?.numberAnswer?.question == "How many messages did the winner send on Saturdays and Sundays?")
        #expect(show.tile("yapper")?.numberAnswer?.question == "How many messages did the winner send?")
    }

    @Test func otherAwardsGetAGenericQuestion() {
        let tile = game.show().tile("duo")
        #expect(tile?.numberAnswer?.value == 12)
        #expect(tile?.numberAnswer?.question == "What's the winner's number? The pair who reply to and ping each other most")
    }

    /// Night Owl in Both mode: Alice has the most late messages (80 of 400), Bob the best rate (60 of 100).
    func bothShow(spotlight: Bool) -> AwardShow {
        let scoring = ScoringSettings(mode: .both, minMessages: 100, spotlight: spotlight ? 1 : nil)
        return AwardShow(boards: [
            game.board("messages", [("alice", 400), ("bob", 100)]),
            game.board("nightOwl", [("alice", 80), ("bob", 60)]),
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host", scoring: scoring)
    }

    @Test func inBothModeTheBigSpotsNumberIsGuessed() {
        let counted = bothShow(spotlight: false).tile("night_owl")
        #expect(counted?.isSplit == true)
        #expect(counted?.numberAnswer?.value == 80)
        #expect(counted?.numberAnswer?.text == "80")
    }

    @Test func aPercentIsGuessedAsAPercent() {
        let rated = bothShow(spotlight: true).tile("night_owl")
        #expect(rated?.perMessageLeads == true)
        #expect(rated?.numberAnswer?.value == 60)
        #expect(rated?.numberAnswer?.text == "60%")
        #expect(rated?.numberAnswer?.question == "What percent of the winner's messages? Most messages between midnight and 5 AM")
    }

    @Test func aPerMessageRateIsGuessedAsIs() {
        let scoring = ScoringSettings(mode: .perMessage, minMessages: 10)
        let show = AwardShow(boards: [
            game.board("messages", [("alice", 20), ("bob", 10)]),
            game.board("repliesReceived", [("alice", 30), ("bob", 5)]),
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host", scoring: scoring)
        let tile = show.tile("starter")
        #expect(tile?.numberAnswer?.value == 1.5)
        #expect(tile?.numberAnswer?.text == "1.5")
        #expect(tile?.numberAnswer?.question == "How many replies per message did the winner get?")
    }
}
