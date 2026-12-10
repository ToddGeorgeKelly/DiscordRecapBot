import Foundation
import Testing
@testable import DiscordRecapBot

/// Trendsetter (phrases) and Started a Trend (custom emoji and GIFs).
struct TrendsetterTests {

    let stats = RecapStatsTests()
    let people = ["alice", "bob", "carl", "dana", "eve", "fred"]

    /// Noon UTC this many days after the test archive's range starts. Past day 14 is outside the "common early" window.
    func day(_ days: Int, plus minutes: Int = 0) -> Date {
        stats.wednesday(hour: 12).addingTimeInterval(Double(days) * 86400 + Double(minutes) * 60)
    }

    func say(_ id: String, _ author: String, _ content: String, on date: Date,
             reactions: [ArchivedReaction] = [], embeds: [ArchivedEmbed] = []) -> ArchivedMessage {
        stats.message(id, by: author, content, at: date, reactions: reactions, embeds: embeds)
    }

    func boards(_ messages: [ArchivedMessage]) -> [Leaderboard] {
        RecapStats.leaderboards(for: stats.archive(messages, users: people), timeZone: stats.utc)
    }

    func entries(_ key: String, _ messages: [ArchivedMessage]) -> [Leaderboard.Entry] {
        stats.board(key, boards(messages)).entries
    }

    // MARK: Phrases

    @Test func phrasesAreTwoToFourWordRunsOfCleanedUpText() {
        let phrases = Trendsetter.phrases(in: "Hard PASS, chief! <@123> https://example.com/x <:pog:456>")
        #expect(phrases == ["hard pass", "pass chief", "hard pass chief"])
        #expect(Trendsetter.phrases(in: "Don’t panic, folks") == ["dont panic", "panic folks", "dont panic folks"])
        #expect(!Trendsetter.phrases(in: "alpha beta gamma delta epsilon").contains("alpha beta gamma delta epsilon"))
        #expect(Trendsetter.phrases(in: "alpha beta gamma delta epsilon").contains("alpha beta gamma delta"))
        #expect(Trendsetter.phrases(in: "word").isEmpty)
    }

    @Test func phrasesMadeOnlyOfCommonWordsAreSkipped() {
        #expect(Trendsetter.phrases(in: "lol i think so").isEmpty)
        #expect(Trendsetter.phrases(in: "yeah that is so good").isEmpty)
        // One uncommon word is enough to keep a phrase.
        #expect(Trendsetter.phrases(in: "so bussin").contains("so bussin"))
    }

    @Test func trendsetterIsWhoeverFirstSaidThePhraseThreeOthersPickedUp() {
        let found = entries("trendsetters", [
            say("1", "alice", "hard pass, chief", on: day(20)),
            say("2", "bob", "lol hard pass chief", on: day(21)),
            say("3", "carl", "HARD PASS CHIEF!!", on: day(22)),
            say("4", "dana", "ok hard pass chief", on: day(23)),
        ])
        #expect(found.map(\.label) == ["Alice"])
        #expect(found.first?.value == 3)
        #expect(found.first?.people == ["alice"])
        #expect(found.first?.detail == "started “hard pass chief” — picked up by 3 people")
    }

    @Test func adoptersArePeopleNotUsesAndTheOriginatorDoesNotCount() {
        let found = entries("trendsetters", [
            say("1", "alice", "hard pass chief", on: day(20)),
            say("2", "alice", "hard pass chief", on: day(20, plus: 1)),
            say("3", "bob", "hard pass chief", on: day(21)),
            say("4", "bob", "hard pass chief hard pass chief", on: day(21, plus: 1)),
            say("5", "carl", "hard pass chief", on: day(22)),
        ])
        // Only bob and carl picked it up: fewer than 3, so nobody qualifies.
        #expect(found.isEmpty)
    }

    @Test func phrasesThreePeopleAlreadyUsedInTheFirstTwoWeeksWereNotStartedThisYear() {
        let early = [
            say("1", "alice", "hard pass chief", on: day(1)),
            say("2", "bob", "hard pass chief", on: day(2)),
            say("3", "carl", "hard pass chief", on: day(13)),
        ]
        let later = [say("4", "dana", "hard pass chief", on: day(30)), say("5", "eve", "hard pass chief", on: day(31))]
        #expect(entries("trendsetters", early + later).isEmpty)

        // Two early users isn't "common" yet; alice still started it.
        let found = entries("trendsetters", [
            say("1", "alice", "hard pass chief", on: day(1)), say("2", "bob", "hard pass chief", on: day(2)),
            say("3", "carl", "hard pass chief", on: day(15)),
        ] + later)
        #expect(found.map(\.label) == ["Alice"])
        #expect(found.first?.value == 4)
    }

    @Test func aPersonRanksByTheirSinglePhraseMostPeopleCopied() {
        let found = entries("trendsetters", [
            say("1", "alice", "hard pass chief", on: day(20)),
            say("2", "alice", "touch grass immediately", on: day(20, plus: 1)),
            say("3", "bob", "hard pass chief", on: day(21)),
            say("4", "carl", "hard pass chief", on: day(21)),
            say("5", "dana", "hard pass chief", on: day(21)),
            say("6", "eve", "hard pass chief", on: day(21)),
            say("7", "bob", "touch grass immediately", on: day(22)),
            say("8", "carl", "touch grass immediately", on: day(22)),
            say("9", "dana", "touch grass immediately", on: day(22)),
            say("10", "fred", "vibe check failed", on: day(23)),
            say("11", "alice", "vibe check failed", on: day(24)),
            say("12", "bob", "vibe check failed", on: day(24)),
            say("13", "carl", "vibe check failed", on: day(24)),
        ])
        #expect(found.map(\.label) == ["Alice", "Fred"])
        #expect(found.map(\.value) == [4, 3])
    }

    @Test func theLongestPhraseWinsWhenItsPiecesWereCopiedByTheSamePeople() {
        let found = entries("trendsetters", ["alice", "bob", "carl", "dana"].enumerated().map { index, person in
            say("\(index)", person, "big yikes energy tonight", on: day(20 + index))
        })
        #expect(found.first?.detail == "started “big yikes energy tonight” — picked up by 3 people")
    }

    @Test func aShorterPieceShowsWhenMorePeopleCopiedJustThatPart() {
        let found = entries("trendsetters", [
            say("1", "alice", "hard pass chief", on: day(20)),
            say("2", "bob", "hard pass chief", on: day(21)),
            say("3", "carl", "hard pass chief", on: day(22)),
            say("4", "dana", "hard pass chief", on: day(23)),
            say("5", "eve", "hard pass for me", on: day(24)),
        ])
        #expect(found.first?.value == 4)
        #expect(found.first?.detail == "started “hard pass” — picked up by 4 people")
    }

    @Test func omittingTheOriginatorPassesTheAwardToTheNextPerson() {
        let messages = [
            say("1", "alice", "hard pass chief", on: day(20)),
            say("2", "bob", "hard pass chief", on: day(21)),
            say("3", "carl", "hard pass chief", on: day(21)),
            say("4", "dana", "hard pass chief", on: day(21)),
            say("5", "eve", "hard pass chief", on: day(21)),
            say("6", "fred", "vibe check failed", on: day(23)),
            say("7", "bob", "vibe check failed", on: day(24)),
            say("8", "carl", "vibe check failed", on: day(24)),
            say("9", "dana", "vibe check failed", on: day(24)),
        ]
        let award = Award.all.first { $0.id == "trendsetter" }
        let omitted = boards(messages).map { $0.omitting(["alice"]) }
        #expect(award?.winner(in: omitted)?.label == "Fred")
        // Bob copied alice; he doesn't become the originator just because she's hidden.
        #expect(stats.board("trendsetters", omitted).entries.map(\.label) == ["Fred"])
    }

    @Test func botsNeitherStartNorCopyPhrases() {
        var server = stats.archive([
            say("1", "robot", "hard pass chief", on: day(19)),
            say("2", "alice", "hard pass chief", on: day(20)),
            say("3", "bob", "hard pass chief", on: day(21)),
            say("4", "carl", "hard pass chief", on: day(22)),
            say("5", "dana", "hard pass chief", on: day(23)),
        ], users: people)
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        let found = stats.board("trendsetters", RecapStats.leaderboards(for: server, timeZone: stats.utc)).entries
        #expect(found.map(\.label) == ["Alice"])
    }

    // MARK: Emoji and GIFs

    @Test func customEmojiTypedOrReactedCountByID() {
        let pog = { (reactors: [String]?) in [ArchivedReaction(emoji: ":pog:", emojiKey: "pog:42", count: 1, userIDs: reactors)] }
        let found = entries("emojiTrendsetters", [
            say("1", "alice", "<:pog:42>", on: day(20)),
            say("2", "bob", "nice <a:pog:42>", on: day(21)),
            say("3", "carl", "unrelated", on: day(22), reactions: pog(["dana"])),
            say("4", "eve", "unrelated", on: day(22), reactions: pog(nil)),
            say("5", "fred", "<:other:7> 😂", on: day(23)),
        ])
        // Bob typed it and Dana reacted with it; Eve's reaction has no reactor list, so it can't count.
        #expect(found.isEmpty)

        let more = entries("emojiTrendsetters", [
            say("1", "alice", "<:pog:42>", on: day(20)),
            say("2", "bob", "nice <a:pog:42>", on: day(21)),
            say("3", "carl", "unrelated", on: day(22), reactions: pog(["dana", "eve"])),
        ])
        #expect(more.first?.value == 3)
        #expect(more.first?.detail == "started :pog: — picked up by 3 people")
        #expect(more.first?.people == ["alice"])
    }

    @Test func gifsCountByLinkFromEmbedsOrTenorAndGiphyLinks() {
        let url = "https://tenor.com/view/dancing-cat-123"
        let gifv = [ArchivedEmbed(type: "gifv", url: url)]
        let found = entries("emojiTrendsetters", [
            say("1", "alice", url, on: day(20), embeds: gifv),
            say("2", "bob", "", on: day(21), embeds: gifv),
            say("3", "carl", "lmao \(url)", on: day(22)),
            say("4", "dana", "", on: day(23), embeds: gifv),
            say("5", "eve", "https://example.com/page", on: day(24), embeds: [ArchivedEmbed(type: "link", url: "https://example.com/page")]),
        ])
        #expect(found.map(\.label) == ["Alice"])
        #expect(found.first?.value == 3)
        #expect(found.first?.detail == "started a GIF — picked up by 3 people")
    }

    @Test func emojiEveryoneAlreadyUsedInTheFirstTwoWeeksDontCount() {
        let found = entries("emojiTrendsetters", [
            say("1", "alice", "<:pog:42>", on: day(1)), say("2", "bob", "<:pog:42>", on: day(2)),
            say("3", "carl", "<:pog:42>", on: day(3)), say("4", "dana", "<:pog:42>", on: day(30)),
            say("5", "eve", "<:pog:42>", on: day(30)), say("6", "fred", "<:pog:42>", on: day(30)),
        ])
        #expect(found.isEmpty)
    }

    // MARK: Awards

    @Test func bothTrendAwardsAreWiredToTheirBoards() {
        let byID = Dictionary(uniqueKeysWithValues: Award.all.map { ($0.id, $0) })
        #expect(byID["trendsetter"]?.boardID == "trendsetters")
        #expect(byID["emoji_trendsetter"]?.boardID == "emojiTrendsetters")
        let ids = Award.all.map(\.id)
        #expect(ids.firstIndex(of: "trendsetter") == ids.firstIndex(of: "talking_to_myself").map { $0 + 1 })
        #expect(ids.firstIndex(of: "emoji_trendsetter") == ids.firstIndex(of: "talking_to_myself").map { $0 + 2 })
    }

    // MARK: Performance

    /// ~50k messages from 200 people over a year. About 2 s in a debug build; the bound is generous:
    /// the point is catching accidental quadratic work, not timing to the millisecond.
    @Test func phraseBoardHandlesFiftyThousandMessages() {
        // Mostly rare made-up words so nearly every phrase is new: the worst case for memory and time.
        let vocabulary = (0..<3000).map { "word\($0)" } + ["the", "is", "so", "lol", "really", "and", "you", "it"]
        var generator = SystemRandomNumberGenerator()
        let users = (0..<200).map { "user\($0)" }
        let messages = (0..<50_000).map { index in
            let words = (0..<Int.random(in: 3...14, using: &generator)).map { _ in vocabulary.randomElement(using: &generator)! }
            return stats.message("\(index)", by: users[index % users.count], words.joined(separator: " "),
                                 at: stats.wednesday(hour: 0).addingTimeInterval(Double(index) * 600))
        }
        let server = stats.archive(messages, users: users)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = RecapStats.trendBoards(for: server) }
        print("Trendsetter perf: trend boards for 50k messages took \(elapsed)")
        #expect(elapsed < .seconds(10))
    }
}
