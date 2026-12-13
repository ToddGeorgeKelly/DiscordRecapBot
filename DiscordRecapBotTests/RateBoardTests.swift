import Foundation
import Testing
@testable import DiscordRecapBot

/// Per-message rates for the Per message and Both scoring modes: "53% of their messages", "1.4 replies per message".
struct RateBoardTests {

    let stats = RecapStatsTests()

    // MARK: Messages with at least one

    @Test func countsMessagesWithAtLeastOneImageEmojiOrMention() {
        let png = ArchivedAttachment(filename: "a.png", contentType: "image/png")
        let boards = RecapStats.leaderboards(for: stats.archive([
            stats.message("1", by: "alice", "two pics 😂😂 <:pog:123>", mentions: ["bob", "carl"], files: [png, png]),
            stats.message("2", by: "alice", "one more", mentions: ["alice"], files: [png]),
            stats.message("3", by: "alice", "nothing here"),
            stats.message("4", by: "bob", "hey 👋", mentions: ["alice", "alice"]),
        ]), timeZone: stats.utc)
        #expect(stats.value("Alice", in: stats.board("images", boards)) == 3)
        #expect(stats.value("Alice", in: stats.board("imageMessages", boards)) == 2)
        #expect(stats.value("Alice", in: stats.board("emojis", boards)) == 3)
        #expect(stats.value("Alice", in: stats.board("emojiMessages", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("emojiMessages", boards)) == 1)
        // Mentions follow Ping Machine's rule: distinct humans, never yourself.
        #expect(stats.value("Alice", in: stats.board("mentionMessages", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("mentionMessages", boards)) == 1)
        #expect(stats.value("Carl", in: stats.board("mentionMessages", boards)) == 0)
    }

    @Test func theMessagesWithAtLeastOneBoardsNeverRankOnTheRecapSlide() {
        let png = ArchivedAttachment(filename: "a.png", contentType: "image/png")
        let boards = RecapStats.leaderboards(for: stats.archive([
            stats.message("1", by: "alice", "pic 😂", mentions: ["bob"], files: [png]),
        ]), timeZone: stats.utc)
        let ranked = Set(PersonalRecap.bestRanks(for: "alice", boards: boards, awards: [], limit: 100).map(\.boardID))
        #expect(ranked.contains("images"))
        #expect(ranked.isDisjoint(with: ["imageMessages", "emojiMessages", "mentionMessages"]))
    }

    // MARK: Which awards

    @Test func exactlyTheStyleAndTimingAwardsAreRateable() {
        #expect(RateBoard.rateableAwardIDs == [
            "night_owl", "early_bird", "hard_at_work", "weekend", "meme_lord", "gif", "links", "caps", "questions",
            "laughs", "emojis", "pinger", "most_wanted", "starter", "pins",
        ])
        // Every rateable award is a real built-in award.
        #expect(RateBoard.rateableAwardIDs.isSubset(of: Set(Award.all.map(\.id))))
    }

    @Test func volumeRareNSFWAndCustomAwardsAreNeverRateable() {
        let boards = [board("messages", [("alice", 500)]), board("reactionsReceived", [("alice", 40)]), board("haikus", [("alice", 2)])]
        for id in ["yapper", "crowd_pleaser", "accidental_poet", "nice", "thirstiest", "custom-123"] {
            #expect(!RateBoard.isRateable(id))
            #expect(RateBoard.board(awardID: id, boards: boards, minMessages: 1) == nil)
        }
    }

    // MARK: Boards

    func board(_ id: String, _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .activity,
                    entries: RecapStats.sorted(values.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) }))
    }

    @Test func aRateIsTheirCountOverTheirMessagesBestFirst() throws {
        let boards = [
            board("messages", [("alice", 777), ("bob", 2000), ("carl", 100)]),
            board("nightOwl", [("alice", 412), ("bob", 600), ("carl", 10)]),
        ]
        let rates = try #require(RateBoard.board(awardID: "night_owl", boards: boards, minMessages: 100))
        #expect(rates.display == .percentOfMessages)
        #expect(rates.rows.map(\.id) == ["alice", "bob", "carl"])
        let alice = rates.rows[0]
        #expect(alice.numerator == 412)
        #expect(alice.denominator == 777)
        #expect(alice.rate == 412.0 / 777.0)
        #expect(alice.people == ["alice"])
        #expect(alice.label == "Alice")
    }

    @Test func peopleUnderTheMinimumAreLeftOutAndTheMinimumIsInclusive() throws {
        let boards = [
            board("messages", [("alice", 100), ("bob", 99), ("carl", 0)]),
            board("weekend", [("alice", 10), ("bob", 99), ("carl", 0)]),
        ]
        let rates = try #require(RateBoard.board(awardID: "weekend", boards: boards, minMessages: 100))
        #expect(rates.rows.map(\.id) == ["alice"])
        #expect(rates.minMessages == 100)
    }

    @Test func someoneWhoNeverDidItStaysOnTheBoardAtZero() throws {
        let boards = [board("messages", [("alice", 200), ("bob", 150)]), board("allCaps", [("alice", 20)])]
        let rates = try #require(RateBoard.board(awardID: "caps", boards: boards, minMessages: 100))
        #expect(rates.rows.map(\.id) == ["alice", "bob"])
        #expect(rates.rows[1].rate == 0)
        #expect(rates.rows[1].numerator == 0)
    }

    @Test func imagesEmojiAndPingsCountMessagesWithAtLeastOneSoTheyStayUnderAHundredPercent() throws {
        let boards = [
            board("messages", [("alice", 100)]),
            board("images", [("alice", 300)]), board("imageMessages", [("alice", 40)]),
            board("emojis", [("alice", 900)]), board("emojiMessages", [("alice", 90)]),
            board("mentionsGiven", [("alice", 250)]), board("mentionMessages", [("alice", 25)]),
            board("gifs", [("alice", 7)]), board("links", [("alice", 3)]), board("pins", [("alice", 2)]),
        ]
        func numerator(_ awardID: String) throws -> Int {
            try #require(RateBoard.board(awardID: awardID, boards: boards, minMessages: 100)?.rows.first).numerator
        }
        #expect(try numerator("meme_lord") == 40)
        #expect(try numerator("emojis") == 90)
        #expect(try numerator("pinger") == 25)
        #expect(try numerator("gif") == 7)
        #expect(try numerator("links") == 3)
        #expect(try numerator("pins") == 2)
    }

    @Test func mentionsAndRepliesReceivedArePerMessageAndCanPassOne() throws {
        let boards = [
            board("messages", [("alice", 777), ("bob", 100)]),
            board("repliesReceived", [("alice", 1088), ("bob", 20)]),
            board("mentionsReceived", [("alice", 7), ("bob", 300)]),
        ]
        let starter = try #require(RateBoard.board(awardID: "starter", boards: boards, minMessages: 100))
        #expect(starter.display == .perMessage)
        #expect(starter.rows.first?.rate == 1088.0 / 777.0)
        let wanted = try #require(RateBoard.board(awardID: "most_wanted", boards: boards, minMessages: 100))
        #expect(wanted.display == .perMessage)
        #expect(wanted.rows.map(\.id) == ["bob", "alice"])
        #expect(wanted.rows.first?.rate == 3)
    }

    @Test func equalRatesTieAndListAlphabeticallyLikeCountBoards() throws {
        let boards = [
            board("messages", [("carl", 200), ("bob", 100), ("alice", 400)]),
            board("questions", [("carl", 100), ("bob", 50), ("alice", 100)]),
        ]
        let rates = try #require(RateBoard.board(awardID: "questions", boards: boards, minMessages: 100))
        #expect(rates.rows.map(\.id) == ["bob", "carl", "alice"])
        #expect(rates.rows[0].rate == rates.rows[1].rate)
    }

    @Test func omittedPeopleAreLeftOutLikeOnCountBoards() throws {
        let boards = [
            board("messages", [("alice", 200), ("bob", 100)]),
            board("laughs", [("alice", 10), ("bob", 90)]),
        ].map { $0.omitting(["bob"]) }
        let rates = try #require(RateBoard.board(awardID: "laughs", boards: boards, minMessages: 100))
        #expect(rates.rows.map(\.id) == ["alice"])
    }

    @Test func noBoardWithoutTheMessagesBoard() {
        #expect(RateBoard.board(awardID: "laughs", boards: [board("laughs", [("alice", 10)])], minMessages: 1) == nil)
    }

    @Test func theRateBoardAlsoReadsAsALeaderboardForWinnersAndTheCap() throws {
        let boards = [
            board("messages", [("alice", 777), ("bob", 100)]),
            board("workHours", [("alice", 412), ("bob", 90)]),
        ]
        let rates = try #require(RateBoard.board(awardID: "hard_at_work", boards: boards, minMessages: 100))
        let leaderboard = rates.leaderboard
        #expect(leaderboard.id == "workHours.perMessage")
        #expect(leaderboard.entries.map(\.id) == ["bob", "alice"])
        #expect(leaderboard.entries.map(\.value) == [0.9, 412.0 / 777.0])
        #expect(leaderboard.entries.map(\.people) == [["bob"], ["alice"]])
        #expect(leaderboard.entries.last?.detail == "412 of 777")
    }

    // MARK: Text

    func row(_ numerator: Int, of denominator: Int, awardID: String = "night_owl") throws -> RateBoard.Row {
        let boardID = try #require(RateBoard.numeratorBoardID(for: awardID))
        let boards = [board("messages", [("alice", Double(denominator))]), board(boardID, [("alice", Double(numerator))])]
        return try #require(RateBoard.board(awardID: awardID, boards: boards, minMessages: 1)?.rows.first)
    }

    @Test func aPercentRateReadsAsAWholePercentOfTheirMessages() throws {
        let alice = try row(412, of: 777)
        #expect(alice.valueText == "53%")
        #expect(alice.captionText == "of their messages")
        #expect(alice.detailText == "412 of 777")
        #expect(try row(1, of: 8).valueText == "13%") // 12.5% rounds up, like shares
        #expect(try row(1, of: 1000).valueText == "<1%")
        #expect(try row(0, of: 1000).valueText == "0%")
        #expect(try row(1234, of: 1234).detailText == "1,234 of 1,234")
    }

    @Test func aPerMessageRateReadsToOneDecimalWithItsUnit() throws {
        let replies = try row(1088, of: 777, awardID: "starter")
        #expect(replies.valueText == "1.4")
        #expect(replies.captionText == "replies per message")
        #expect(replies.detailText == "1,088 replies on 777 messages")
        let mentions = try row(3, of: 1, awardID: "most_wanted")
        #expect(mentions.valueText == "3.0")
        #expect(mentions.captionText == "@mentions per message")
        #expect(mentions.detailText == "3 @mentions on 1 message")
        #expect(try row(1, of: 2, awardID: "starter").detailText == "1 reply on 2 messages")
    }
}
