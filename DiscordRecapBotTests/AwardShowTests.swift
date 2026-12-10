import Foundation
import Testing
@testable import DiscordRecapBot

/// The awards show prediction game: grid, votes, reveal, scoring.
struct AwardShowTests {

    let start = Date(timeIntervalSince1970: 1_700_000_000)

    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func board(_ id: String, _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .activity,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) })
    }

    func pairBoard(_ id: String, _ values: [([String], Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .pairs,
                    entries: values.map {
                        Leaderboard.Entry(id: $0.0.joined(separator: "+"), label: $0.0.map(\.capitalized).joined(separator: " & "),
                                          value: $0.1, people: $0.0)
                    })
    }

    var users: [String: ArchivedUser] {
        var users: [String: ArchivedUser] = [:]
        for name in ["alice", "bob", "carl", "dana", "eve", "fred", "gina", "host"] {
            users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false)
        }
        users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        return users
    }

    /// Yapper goes to Alice, Weekend is a tie between Bob and Carl, Duo goes to Alice & Bob.
    func show(hidden: Set<String> = [], afterHours: [Leaderboard] = []) -> AwardShow {
        AwardShow(boards: [
            board("messages", [("alice", 50), ("bob", 30), ("robo", 10)]),
            board("weekend", [("bob", 7), ("carl", 7), ("alice", 2)]),
            board("averageLength", [("alice", 40), ("bob", 3), ("carl", 3), ("dana", 0)]),
            pairBoard("duos", [(["alice", "bob"], 12), (["carl", "dana"], 4)]),
        ], afterHoursBoards: afterHours, users: users, hidden: hidden, hostID: "host")
    }

    func tile(_ id: String, in show: AwardShow) -> AwardShow.Tile? {
        show.tiles.flatMap(\.tiles).first { $0.id == id }
    }

    // MARK: Columns

    @Test func everyAwardHasExactlyOneColumn() {
        for award in Award.all + Award.afterHours {
            let columns = Award.Column.allCases.filter { $0.awardIDs.contains(award.id) }
            #expect(columns.count == 1, "\(award.id) is in \(columns.count) columns")
        }
        let known = Set((Award.all + Award.afterHours).map(\.id))
        for column in Award.Column.allCases {
            for id in column.awardIDs { #expect(known.contains(id), "\(column) lists unknown award \(id)") }
        }
    }

    @Test func columnsHaveTitlesInShowOrder() {
        #expect(Award.Column.allCases.map(\.title) == [
            "Volume & Timing", "Crowd Favorites", "Style", "Accidental", "Pairs", "The Least Of Us", "House Rules", "🔞 After Hours",
        ])
        #expect(Award.all.first { $0.id == "jinx" }?.column == .pairs)
        #expect(Award.afterHours.first?.column == .afterHours)
    }

    // MARK: Grid

    @Test func awardsWithNoWinnerAreLeftOffTheGrid() {
        let grid = show().tiles
        #expect(grid.map(\.column) == [.volumeAndTiming, .pairs, .leastOfUs])
        #expect(grid[0].tiles.map(\.id) == ["yapper", "novelist", "weekend"])
        #expect(grid.flatMap(\.tiles).allSatisfy { $0.state == .notRun })
    }

    @Test func awardsTheHostHidesAreLeftOff() {
        var game = show()
        game.awardSettings.overrides = ["yapper": .hide, "duo": .hide]
        #expect(game.tiles.map(\.column) == [.volumeAndTiming, .leastOfUs])
        #expect(game.tiles[0].tiles.map(\.id) == ["novelist", "weekend"])
        do { let counted = game.open("yapper"); #expect(counted == false) }
    }

    @Test func awardsWithTooFewPeopleAreLeftOffUnlessForcedOn() {
        var game = show()
        game.awardSettings.minimumPeople = 3
        #expect(tile("duo", in: game) == nil) // only 2 pairs
        #expect(tile("yapper", in: game) != nil)

        game.awardSettings.overrides = ["duo": .show]
        #expect(tile("duo", in: game) != nil)
    }

    @Test func afterHoursTilesShowOnlyWhenTurnedOn() {
        var game = show(afterHours: [board("nsfwMessages", [("eve", 9)])])
        #expect(!game.tiles.map(\.column).contains(.afterHours))
        game.includesAfterHours = true
        #expect(game.tiles.last?.column == .afterHours)
        #expect(game.tiles.last?.tiles.map(\.id) == ["thirstiest"])
    }

    @Test func tiedWinnersShareTheTile() {
        let game = show()
        #expect(tile("weekend", in: game)?.winners.map(\.label) == ["Bob", "Carl"])
        // "Least" ties: the lowest value above zero.
        #expect(tile("few_words", in: game)?.winners.map(\.label) == ["Bob", "Carl"])
        #expect(tile("yapper", in: game)?.winners.map(\.label) == ["Alice"])
    }

    // MARK: Running a tile

    @Test func onlyOneTileCanBePredictingAtATime() {
        var game = show()
        do { let counted = game.open("yapper"); #expect(counted) }
        #expect(game.predicting == "yapper")
        #expect(tile("yapper", in: game)?.state == .predicting)
        do { let counted = game.open("weekend"); #expect(counted == false) }
        do { let counted = game.open("nope"); #expect(counted == false) }
        game.reveal()
        #expect(game.predicting == nil)
        #expect(tile("yapper", in: game)?.state == .revealed)
        do { let counted = game.open("yapper"); #expect(counted == false, "a revealed tile has to be run again first") }
        do { let counted = game.open("weekend"); #expect(counted) }
    }

    @Test func votesOnlyCountWhileATileIsPredicting() {
        var game = show()
        do { let counted = game.receive(authorID: "bob", content: "alice", at: at(0)); #expect(counted == false) }
        game.open("yapper")
        do { let counted = game.receive(authorID: "bob", content: "alice", at: at(1)); #expect(counted) }
        game.reveal()
        do { let counted = game.receive(authorID: "carl", content: "alice", at: at(2)); #expect(counted == false) }
        #expect(tile("yapper", in: game)?.correctGuessers == ["Bob"])
    }

    // MARK: Votes

    @Test func mentionsAreVotes() {
        var game = show()
        game.open("yapper")
        do { let counted = game.receive(authorID: "bob", content: "def <@alice> lol", at: at(0)); #expect(counted) }
        do { let counted = game.receive(authorID: "carl", content: "<@!alice>", at: at(1)); #expect(counted) }
        #expect(game.votes == ["bob": "alice", "carl": "alice"])
    }

    @Test func typedNamesMatchLoosely() {
        var game = show()
        game.open("yapper")
        do { let counted = game.receive(authorID: "bob", content: "  ALICE ", at: at(0)); #expect(counted) }
        do { let counted = game.receive(authorID: "carl", content: "@alice", at: at(1)); #expect(counted) }
        do { let counted = game.receive(authorID: "dana", content: "@ Alice!", at: at(2)); #expect(counted) }
        do { let counted = game.receive(authorID: "eve", content: "I think it's alice", at: at(3)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "fred", content: "zzz", at: at(4)); #expect(counted == false) }
        #expect(game.votes == ["bob": "alice", "carl": "alice", "dana": "alice"])
    }

    @Test func candidatesCanBeMatchedByAnyOfTheirNames() {
        let candidate = AwardShow.Candidate(id: "alice", names: ["Alice", "ally_cat", "Queen A"])
        #expect(candidate.matches("ALLY_CAT"))
        #expect(candidate.matches("@queen a"))
        #expect(!candidate.matches("ally"))
    }

    @Test func theLastVoteCounts() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "bob", content: "carl", at: at(5))
        game.receive(authorID: "bob", content: "alice", at: at(9))
        // Arrives late but was sent earlier: doesn't replace the newer vote.
        game.receive(authorID: "bob", content: "dana", at: at(7))
        #expect(game.votes == ["bob": "alice"])
    }

    @Test func botsAndTheHostCannotVote() {
        var game = show()
        game.open("yapper")
        do { let counted = game.receive(authorID: "robo", content: "alice", at: at(0)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "host", content: "alice", at: at(1)); #expect(counted == false) }
        #expect(game.votes.isEmpty)
    }

    @Test func votesForBotsAndHiddenPeopleAreIgnored() {
        var game = show(hidden: ["dana"])
        game.open("yapper")
        do { let counted = game.receive(authorID: "bob", content: "robo", at: at(0)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "bob", content: "<@dana>", at: at(1)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "bob", content: "dana", at: at(2)); #expect(counted == false) }
        #expect(game.votes.isEmpty)
    }

    @Test func hiddenPeopleCannotVote() {
        var game = show(hidden: ["dana"])
        game.open("yapper")
        let counted = game.receive(authorID: "dana", content: "alice", at: at(0))
        #expect(counted == false)
        #expect(game.votes.isEmpty)
    }

    @Test func votersNotInTheArchiveUseTheNameTheyCameWith() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "newbie", authorName: "Newbie", content: "alice", at: at(0))
        game.reveal()
        #expect(game.scoreboard.map(\.name) == ["Newbie"])
    }

    @Test func votesInListsEveryoneWhoseVoteLandedNewestLast() {
        var game = show()
        #expect(game.votesIn.isEmpty)
        game.open("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(3))
        game.receive(authorID: "dana", content: "bob", at: at(2))
        game.receive(authorID: "carl", content: "alice", at: at(1))
        game.receive(authorID: "eve", content: "nobody we know", at: at(5))
        game.receive(authorID: "bob", content: "carl", at: at(4)) // a changed vote moves to the end

        #expect(game.votesIn == ["Carl", "Dana", "Bob"])

        game.reveal()
        #expect(game.votesIn.isEmpty)
    }

    @Test func votesInKeepsTheNewestNamesWhenThereAreTooMany() {
        let names = (1...12).map { "P\($0)" }

        let capped = AwardShow.newestVotesIn(names, limit: 5)
        #expect(capped.shown == ["P8", "P9", "P10", "P11", "P12"])
        #expect(capped.earlier == 7)

        let all = AwardShow.newestVotesIn(Array(names.prefix(3)), limit: 5)
        #expect(all.shown == ["P1", "P2", "P3"])
        #expect(all.earlier == 0)
    }

    // MARK: Tally and reveal

    @Test func tallyShowsTheMostPredictedPicksWithTiesShared() {
        var game = show()
        #expect(game.tally == nil)
        game.open("yapper")
        #expect(game.tally == nil)
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.receive(authorID: "carl", content: "dana", at: at(1))
        game.receive(authorID: "dana", content: "alice", at: at(2))
        game.receive(authorID: "eve", content: "dana", at: at(3))
        game.receive(authorID: "fred", content: "bob", at: at(4))
        #expect(game.tally == AwardShow.Tally(leaders: ["Alice", "Dana"], votes: 2, total: 5))
    }

    @Test func aVoteForAnyTiedWinnerIsCorrect() {
        var game = show()
        game.open("weekend")
        game.receive(authorID: "alice", content: "bob", at: at(0))
        game.receive(authorID: "dana", content: "carl", at: at(1))
        game.receive(authorID: "eve", content: "alice", at: at(2))
        game.reveal()
        #expect(tile("weekend", in: game)?.correctGuessers == ["Alice", "Dana"])
    }

    @Test func aVoteForEitherHalfOfTheWinningPairIsCorrect() {
        var game = show()
        game.open("duo")
        game.receive(authorID: "carl", content: "alice", at: at(0))
        game.receive(authorID: "dana", content: "<@bob>", at: at(1))
        game.receive(authorID: "eve", content: "carl", at: at(2))
        game.reveal()
        #expect(tile("duo", in: game)?.correctGuessers == ["Carl", "Dana"])
    }

    // MARK: Guessers line

    @Test func guessersLineShowsUpToThreeNames() {
        #expect(AwardShow.guessersLine([]) == "Nobody saw it coming")
        #expect(AwardShow.guessersLine(["Sam"]) == "✅ Sam")
        #expect(AwardShow.guessersLine(["Sam", "Jo", "Al"]) == "✅ Sam, Jo, Al")
        #expect(AwardShow.guessersLine(["Sam", "Jo", "Al", "Bo"]) == "✅ Sam, Jo, +2 more")
        #expect(AwardShow.guessersLine(["A", "B", "C", "D", "E", "F"]) == "✅ A, B, +4 more")
    }

    @Test func revealedTileHasItsGuessersLine() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "bob", content: "carl", at: at(0))
        game.reveal()
        #expect(tile("yapper", in: game)?.guessersLine == "Nobody saw it coming")
    }

    // MARK: Run again

    @Test func runAgainResetsTheTileAndTakesBackItsPoints() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.reveal()
        #expect(game.scoreboard.map(\.points) == [1])
        game.runAgain("yapper")
        #expect(tile("yapper", in: game)?.state == .notRun)
        #expect(tile("yapper", in: game)?.correctGuessers == [])
        #expect(game.scoreboard.isEmpty)
        do { let counted = game.open("yapper"); #expect(counted) }
        #expect(game.votes.isEmpty, "old votes don't carry over")
    }

    @Test func runAgainOnAPredictingTileCancelsIt() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.runAgain("yapper")
        #expect(game.predicting == nil)
        #expect(tile("yapper", in: game)?.state == .notRun)
        #expect(game.votes.isEmpty)
    }

    // MARK: Scoreboard

    @Test func scoreboardRanksPredictorsWithTiesSharingARank() {
        var game = show()
        game.open("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.receive(authorID: "carl", content: "alice", at: at(1))
        game.receive(authorID: "dana", content: "alice", at: at(2))
        game.receive(authorID: "eve", content: "bob", at: at(3))
        game.reveal()
        game.open("weekend")
        game.receive(authorID: "carl", content: "bob", at: at(4))
        game.receive(authorID: "bob", content: "carl", at: at(5))
        game.receive(authorID: "dana", content: "alice", at: at(6))
        game.reveal()

        let board = game.scoreboard
        #expect(board.map(\.name) == ["Bob", "Carl", "Dana", "Eve"])
        #expect(board.map(\.points) == [2, 2, 1, 0])
        #expect(board.map(\.rank) == [1, 1, 3, 4])
        #expect(board.first?.id == "bob")
    }
}
