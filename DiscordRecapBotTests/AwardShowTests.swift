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
    /// `mosts` are Server Mosts boards for the Server Mosts column.
    func show(hidden: Set<String> = [], afterHours: [Leaderboard] = [], mosts: [Leaderboard] = []) -> AwardShow {
        AwardShow(boards: [
            board("messages", [("alice", 50), ("bob", 30), ("robo", 10)]),
            board("weekend", [("bob", 7), ("carl", 7), ("alice", 2)]),
            board("averageLength", [("alice", 40), ("bob", 3), ("carl", 3), ("dana", 0)]),
            pairBoard("duos", [(["alice", "bob"], 12), (["carl", "dana"], 4)]),
        ], afterHoursBoards: afterHours, users: users, hidden: hidden, hostID: "host", serverMosts: mosts)
    }

    /// A Server Mosts board, top pick first.
    func mostsBoard(_ stat: ServerMosts.Stat, _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: stat.rawValue, title: stat.title, blurb: stat.blurb, category: .mosts,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0, value: $0.1) })
    }

    var twoMosts: [Leaderboard] {
        [mostsBoard(.busiestDay, [("2026-03-03", 900), ("2026-07-04", 800)]), mostsBoard(.topWords, [("pizza", 50)])]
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
        #expect(grid.map(\.column) == [.award(.volumeAndTiming), .other])
        #expect(grid[0].tiles.map(\.id) == ["yapper", "novelist", "weekend"])
        #expect(grid.flatMap(\.tiles).allSatisfy { $0.state == .notRun })
    }

    @Test func awardsTheHostHidesAreLeftOff() {
        var game = show()
        game.awardSettings.overrides = ["yapper": .hide, "duo": .hide]
        // Two tiles left in Volume & Timing, so it folds into Other with Few Words Needed.
        #expect(game.tiles.map(\.column) == [.other])
        #expect(game.tiles[0].tiles.map(\.id) == ["novelist", "weekend", "few_words"])
        do { let counted = game.openWithVoting("yapper"); #expect(counted == false) }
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
        #expect(!game.tiles.map(\.column).contains(.award(.afterHours)))
        game.includesAfterHours = true
        #expect(game.tiles.last?.column == .award(.afterHours))
        #expect(game.tiles.last?.tiles.map(\.id) == ["thirstiest"])
    }

    // MARK: Other column

    @Test func columnsWithOneOrTwoTilesFoldIntoOtherInShowOrder() {
        // Pairs has only Duo and The Least Of Us only Few Words Needed tonight.
        let grid = show().tiles
        #expect(grid.map(\.column) == [.award(.volumeAndTiming), .other])
        #expect(grid[1].tiles.map(\.id) == ["duo", "few_words"])
        #expect(AwardShow.GridColumn.other.title == "Other")
    }

    @Test func aSingleSmallColumnStillFoldsIntoOther() {
        var game = show()
        game.awardSettings.overrides = ["duo": .hide]
        #expect(game.tiles.map(\.column) == [.award(.volumeAndTiming), .other])
        #expect(game.tiles[1].tiles.map(\.id) == ["few_words"])
    }

    @Test func columnsWithThreeTilesStayPut() {
        var boards = [
            board("messages", [("alice", 50)]),
            board("averageLength", [("alice", 40), ("bob", 3)]),
            board("reactionsPerMessage", [("alice", 4), ("bob", 1)]),
            board("messagesTenPlus", [("alice", 40), ("carl", 12)]),
        ]
        var game = AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: "host")
        #expect(game.tiles.map(\.column) == [.award(.leastOfUs), .other])
        #expect(game.tiles[0].tiles.map(\.id) == ["few_words", "tough_crowd", "ghost"])
        // Other keeps the source columns' order: Volume & Timing, then Crowd Favorites' Hit Rate.
        #expect(game.tiles[1].tiles.map(\.id) == ["yapper", "novelist", "hit_rate"])
        boards.removeLast()
        game = AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: "host")
        #expect(game.tiles.map(\.column) == [.other])
        #expect(game.tiles[0].tiles.map(\.id) == ["yapper", "novelist", "hit_rate", "few_words", "tough_crowd"])
    }

    @Test func afterHoursNeverFoldsAndComesAfterOther() {
        var game = show(afterHours: [board("nsfwMessages", [("eve", 9)])])
        game.includesAfterHours = true
        #expect(game.tiles.map(\.column) == [.award(.volumeAndTiming), .other, .award(.afterHours)])
        #expect(game.tiles[2].tiles.map(\.id) == ["thirstiest"])
    }

    @Test func foldedTilesStillPlay() {
        var game = show()
        #expect(game.tile("duo")?.winners.map(\.label) == ["Alice & Bob"])
        do { let result = game.openWithVoting("duo"); #expect(result) }
        game.reveal()
        #expect(game.tile("duo")?.state == .revealed)
        #expect(game.progress == "1 of 5 awards revealed")
    }

    // MARK: Server Mosts column

    @Test func serverMostsColumnSitsBeforeOtherAndNeverFolds() {
        let game = show(mosts: twoMosts)
        #expect(game.tiles.map(\.column) == [.award(.volumeAndTiming), .serverMosts, .other])
        #expect(game.tiles[1].tiles.map(\.id) == ["mosts-busiestDay", "mosts-topWords"])
        #expect(AwardShow.GridColumn.serverMosts.title == "Server Mosts")
        let day = game.tile("mosts-busiestDay")
        #expect(day?.award.name == "Busiest day")
        #expect(day?.award.goesTo == ServerMosts.Stat.busiestDay.blurb)
        #expect(day?.award.emoji == ServerMosts.Stat.busiestDay.emoji)
        #expect(day?.mosts?.top.id == "2026-03-03")
        #expect(day?.mosts?.runnersUp.map(\.id) == ["2026-07-04"])
        #expect(day?.isMosts == true)
        #expect(game.tile("yapper")?.isMosts == false)
        #expect(day?.winners.isEmpty == true)
    }

    @Test func everyStatHasAnEmoji() {
        for stat in ServerMosts.Stat.allCases { #expect(!stat.emoji.isEmpty) }
    }

    @Test func openingAServerMostsTileRevealsItWithNoVotes() {
        var game = show(mosts: twoMosts)
        do { let result = game.openWithVoting("mosts-busiestDay"); #expect(result) }
        #expect(game.predicting == nil)
        #expect(game.tile("mosts-busiestDay")?.state == .revealed)
        do { let result = game.receive(authorID: "bob", content: "alice", at: at(1)); #expect(!result) }
        #expect(game.tally == nil)
        #expect(game.votesIn.isEmpty)
        #expect(game.progress == "1 of 7 awards revealed")
        // Another tile can open right after.
        do { let result = game.openWithVoting("yapper"); #expect(result) }
    }

    @Test func aServerMostsTileWaitsWhileAnotherTakesPredictions() {
        var game = show(mosts: twoMosts)
        game.openWithVoting("yapper")
        do { let result = game.openWithVoting("mosts-busiestDay"); #expect(!result) }
        #expect(game.tile("mosts-busiestDay")?.state == .notRun)
        #expect(game.predicting == "yapper")
    }

    @Test func serverMostsTilesCanRunAgain() {
        var game = show(mosts: twoMosts)
        game.openWithVoting("mosts-topWords")
        game.runAgain("mosts-topWords")
        #expect(game.tile("mosts-topWords")?.state == .notRun)
        do { let result = game.openWithVoting("mosts-topWords"); #expect(result) }
        #expect(game.tile("mosts-topWords")?.state == .revealed)
    }

    @Test func theScoreboardIgnoresServerMostsTiles() {
        var game = show(mosts: twoMosts)
        game.openWithVoting("mosts-busiestDay")
        #expect(game.scoreboard.isEmpty)
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(1))
        game.reveal()
        #expect(game.scoreboard.map(\.id) == ["bob"])
        #expect(game.scoreboard.first?.points == 1)
    }

    @Test func theHostCanLeaveTheServerMostsColumnOut() {
        var game = show(mosts: twoMosts)
        #expect(game.includesServerMosts)
        game.includesServerMosts = false
        #expect(game.tiles.map(\.column) == [.award(.volumeAndTiming), .other])
        do { let result = game.openWithVoting("mosts-busiestDay"); #expect(!result) }
        #expect(game.progress == "5 awards tonight")
    }

    @Test func theAwardLimitDoesntTouchServerMosts() {
        var game = show(mosts: twoMosts)
        game.maxAwardsPerPerson = 1
        #expect(game.tiles.first { $0.column == .serverMosts }?.tiles.count == 2)
        #expect(game.runnersUp(for: "mosts-busiestDay").isEmpty, "a Mosts tile's runners-up live on its card")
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
        do { let counted = game.openWithVoting("yapper"); #expect(counted) }
        #expect(game.predicting == "yapper")
        #expect(tile("yapper", in: game)?.state == .predicting)
        do { let counted = game.openWithVoting("weekend"); #expect(counted == false) }
        do { let counted = game.openWithVoting("nope"); #expect(counted == false) }
        game.reveal()
        #expect(game.predicting == nil)
        #expect(tile("yapper", in: game)?.state == .revealed)
        do { let counted = game.openWithVoting("yapper"); #expect(counted == false, "a revealed tile has to be run again first") }
        do { let counted = game.openWithVoting("weekend"); #expect(counted) }
    }

    @Test func votesOnlyCountWhileATileIsPredicting() {
        var game = show()
        do { let counted = game.receive(authorID: "bob", content: "alice", at: at(0)); #expect(counted == false) }
        game.openWithVoting("yapper")
        do { let counted = game.receive(authorID: "bob", content: "alice", at: at(1)); #expect(counted) }
        game.reveal()
        do { let counted = game.receive(authorID: "carl", content: "alice", at: at(2)); #expect(counted == false) }
        #expect(tile("yapper", in: game)?.correctGuessers == [.init(id: "bob", name: "Bob")])
    }

    // MARK: Votes

    @Test func mentionsAreVotes() {
        var game = show()
        game.openWithVoting("yapper")
        do { let counted = game.receive(authorID: "bob", content: "def <@alice> lol", at: at(0)); #expect(counted) }
        do { let counted = game.receive(authorID: "carl", content: "<@!alice>", at: at(1)); #expect(counted) }
        #expect(game.votes == ["bob": "alice", "carl": "alice"])
    }

    @Test func typedNamesMatchLoosely() {
        var game = show()
        game.openWithVoting("yapper")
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
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "carl", at: at(5))
        game.receive(authorID: "bob", content: "alice", at: at(9))
        // Arrives late but was sent earlier: doesn't replace the newer vote.
        game.receive(authorID: "bob", content: "dana", at: at(7))
        #expect(game.votes == ["bob": "alice"])
    }

    @Test func botsAndTheHostCannotVote() {
        var game = show()
        game.openWithVoting("yapper")
        do { let counted = game.receive(authorID: "robo", content: "alice", at: at(0)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "host", content: "alice", at: at(1)); #expect(counted == false) }
        #expect(game.votes.isEmpty)
    }

    @Test func votesForBotsAndHiddenPeopleAreIgnored() {
        var game = show(hidden: ["dana"])
        game.openWithVoting("yapper")
        do { let counted = game.receive(authorID: "bob", content: "robo", at: at(0)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "bob", content: "<@dana>", at: at(1)); #expect(counted == false) }
        do { let counted = game.receive(authorID: "bob", content: "dana", at: at(2)); #expect(counted == false) }
        #expect(game.votes.isEmpty)
    }

    @Test func hiddenPeopleCannotVote() {
        var game = show(hidden: ["dana"])
        game.openWithVoting("yapper")
        let counted = game.receive(authorID: "dana", content: "alice", at: at(0))
        #expect(counted == false)
        #expect(game.votes.isEmpty)
    }

    @Test func votersNotInTheArchiveUseTheNameTheyCameWith() {
        var game = show()
        game.openWithVoting("yapper")
        game.receive(authorID: "newbie", authorName: "Newbie", content: "alice", at: at(0))
        game.reveal()
        #expect(game.scoreboard.map(\.name) == ["Newbie"])
    }

    @Test func votesInListsEveryoneWhoseVoteLandedNewestLast() {
        var game = show()
        #expect(game.votesIn.isEmpty)
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(3))
        game.receive(authorID: "dana", content: "bob", at: at(2))
        game.receive(authorID: "carl", content: "alice", at: at(1))
        game.receive(authorID: "eve", content: "nobody we know", at: at(5))
        game.receive(authorID: "bob", content: "carl", at: at(4)) // a changed vote moves to the end

        #expect(game.votesIn == [.init(id: "carl", name: "Carl"), .init(id: "dana", name: "Dana"), .init(id: "bob", name: "Bob")])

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
        game.openWithVoting("yapper")
        #expect(game.tally == nil)
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.receive(authorID: "carl", content: "dana", at: at(1))
        game.receive(authorID: "dana", content: "alice", at: at(2))
        game.receive(authorID: "eve", content: "dana", at: at(3))
        game.receive(authorID: "fred", content: "bob", at: at(4))
        #expect(game.tally == AwardShow.Tally(leaders: [.init(id: "alice", name: "Alice"), .init(id: "dana", name: "Dana")], votes: 2, total: 5))
    }

    @Test func aVoteForAnyTiedWinnerIsCorrect() {
        var game = show()
        game.openWithVoting("weekend")
        game.receive(authorID: "alice", content: "bob", at: at(0))
        game.receive(authorID: "dana", content: "carl", at: at(1))
        game.receive(authorID: "eve", content: "alice", at: at(2))
        game.reveal()
        #expect(tile("weekend", in: game)?.correctGuessers == [.init(id: "alice", name: "Alice"), .init(id: "dana", name: "Dana")])
    }

    @Test func aVoteForEitherHalfOfTheWinningPairIsCorrect() {
        var game = show()
        game.openWithVoting("duo")
        game.receive(authorID: "carl", content: "alice", at: at(0))
        game.receive(authorID: "dana", content: "<@bob>", at: at(1))
        game.receive(authorID: "eve", content: "carl", at: at(2))
        game.reveal()
        #expect(tile("duo", in: game)?.correctGuessers == [.init(id: "carl", name: "Carl"), .init(id: "dana", name: "Dana")])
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
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "carl", at: at(0))
        game.reveal()
        #expect(tile("yapper", in: game)?.guessersLine == "Nobody saw it coming")
    }

    // MARK: Run again

    @Test func runAgainResetsTheTileAndTakesBackItsPoints() {
        var game = show()
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.reveal()
        #expect(game.scoreboard.map(\.points) == [1])
        game.runAgain("yapper")
        #expect(tile("yapper", in: game)?.state == .notRun)
        #expect(tile("yapper", in: game)?.correctGuessers.isEmpty == true)
        #expect(game.scoreboard.isEmpty)
        do { let counted = game.openWithVoting("yapper"); #expect(counted) }
        #expect(game.votes.isEmpty, "old votes don't carry over")
    }

    @Test func runAgainOnAPredictingTileCancelsIt() {
        var game = show()
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.runAgain("yapper")
        #expect(game.predicting == nil)
        #expect(tile("yapper", in: game)?.state == .notRun)
        #expect(game.votes.isEmpty)
    }

    // MARK: Scoreboard

    @Test func scoreboardRanksPredictorsWithTiesSharingARank() {
        var game = show()
        game.openWithVoting("yapper")
        game.receive(authorID: "bob", content: "alice", at: at(0))
        game.receive(authorID: "carl", content: "alice", at: at(1))
        game.receive(authorID: "dana", content: "alice", at: at(2))
        game.receive(authorID: "eve", content: "bob", at: at(3))
        game.reveal()
        game.openWithVoting("weekend")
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
