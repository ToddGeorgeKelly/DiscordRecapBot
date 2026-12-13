import Foundation
import Testing
@testable import DiscordRecapBot

/// The matching messages behind the message awards (pangram, palindrome, Nice., 11:11…): every match for the
/// award page, and one quoted example for the stage.
struct AwardExamplesTests {

    let utc = TimeZone(identifier: "UTC")!

    /// 2026-03-04 (a Wednesday) at the given UTC hour and minute.
    func wednesday(hour: Int, minute: Int = 0, second: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_772_582_400 + TimeInterval(hour * 3600 + minute * 60 + second))
    }

    func message(_ id: String, by author: String, _ content: String, at date: Date? = nil, channel: String = "general",
                 replyTo: String? = nil, likes: Int = 0) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: channel, authorID: author, timestamp: date ?? wednesday(hour: 12),
                        content: content, attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: replyTo,
                        isEdited: false, isPinned: false,
                        reactions: likes > 0 ? [ArchivedReaction(emoji: "👍", emojiKey: "👍", count: likes)] : [])
    }

    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server",
                                    rangeStart: wednesday(hour: 0), rangeEnd: wednesday(hour: 0).addingTimeInterval(86400 * 365))
        for user in ["alice", "bob", "carl"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete),
                            ArchivedChannel(id: "spicy", name: "spicy", status: .complete)]
        archive.messages = messages
        return archive
    }

    func examples(_ messages: [ArchivedMessage], nsfw: Set<String> = []) -> AwardExamples {
        var examples = AwardExamples(archive: archive(messages), timeZone: utc)
        examples.nsfwChannels = nsfw
        return examples
    }

    func person(_ id: String) -> Leaderboard.Entry {
        Leaderboard.Entry(id: id, label: id.capitalized, value: 1, people: [id])
    }

    let pangram = "the quick brown fox jumps over the lazy dog"

    // MARK: Collecting matches

    @Test func collectsEachPersonsMatchesPerAwardOldestFirst() {
        let found = examples([
            message("1", by: "alice", "sphinx of black quartz judge my vow", at: wednesday(hour: 14)),
            message("2", by: "alice", pangram, at: wednesday(hour: 9)),
            message("3", by: "bob", pangram),
            message("4", by: "alice", "just a normal message"),
            message("5", by: "alice", "asdfjkl;"),
            message("6", by: "alice", "lol 69"),
            message("7", by: "alice", "never odd or even"),
        ])
        #expect(found.matches(boardID: "pangrams", for: person("alice")).map(\.messageID) == ["2", "1"])
        #expect(found.matches(boardID: "pangrams", for: person("bob")).map(\.messageID) == ["3"])
        #expect(found.matches(boardID: "keyboardSmashes", for: person("alice")).map(\.messageID) == ["5"])
        #expect(found.matches(boardID: "nice", for: person("alice")).map(\.messageID) == ["6"])
        #expect(found.matches(boardID: "palindromes", for: person("alice")).map(\.messageID) == ["7"])
        #expect(found.matches(boardID: "pangrams", for: person("carl")).isEmpty)
    }

    @Test func eachMatchKnowsItsChannelAndDate() {
        let found = examples([message("1", by: "alice", pangram, at: wednesday(hour: 9))])
        let match = found.matches(boardID: "pangrams", for: person("alice"))[0]
        #expect(match.channel == "#general")
        #expect(match.date == wednesday(hour: 9))
        #expect(match.people == ["alice"])
    }

    @Test func botsAreSkipped() {
        let found = examples([message("1", by: "robo", pangram)])
        #expect(found.matches(boardID: "pangrams", for: person("robo")).isEmpty)
    }

    @Test func wishesAreMessagesSentAtElevenElevenInTheServersTimeZone() {
        let found = examples([
            message("1", by: "alice", "make a wish", at: wednesday(hour: 23, minute: 11)),
            message("2", by: "alice", "morning wish", at: wednesday(hour: 11, minute: 11, second: 40)),
            message("3", by: "alice", "too late", at: wednesday(hour: 11, minute: 12)),
        ])
        #expect(found.matches(boardID: "wishes", for: person("alice")).map(\.messageID) == ["2", "1"])
    }

    @Test func selfRepliesAreRepliesToYourOwnMessage() {
        let found = examples([
            message("1", by: "alice", "and another thing", replyTo: "alice"),
            message("2", by: "alice", "replying to bob", replyTo: "bob"),
        ])
        #expect(found.matches(boardID: "selfReplies", for: person("alice")).map(\.messageID) == ["1"])
    }

    @Test func haikusAreQuotedLineByLine() {
        let found = examples([message("1", by: "alice", "an old silent pond a frog jumps into the pond splash silence again")])
        let match = found.matches(boardID: "haikus", for: person("alice"))
        #expect(match.map(\.text) == ["an old silent pond / a frog jumps into the pond / splash silence again"])
    }

    @Test func aJinxBelongsToThePairAndQuotesWhatTheyBothSaid() {
        let found = examples([
            message("1", by: "alice", "No way!", at: wednesday(hour: 12)),
            message("2", by: "bob", "no way", at: wednesday(hour: 12, second: 4)),
            message("3", by: "carl", "no way", at: wednesday(hour: 13)),
        ])
        let pair = Leaderboard.Entry(id: "alice|bob", label: "Alice & Bob", value: 1, people: ["alice", "bob"])
        let matches = found.matches(boardID: "jinxes", for: pair)
        #expect(matches.map(\.messageID) == ["2"])
        #expect(matches.first?.people == ["alice", "bob"])
        #expect(matches.first?.text == "no way")
        #expect(found.matches(boardID: "jinxes", for: person("alice")).isEmpty)
    }

    @Test func matchCountsAgreeWithTheBoards() {
        let messages = [
            message("1", by: "alice", pangram),
            message("2", by: "alice", "asdfjkl"),
            message("3", by: "bob", "jfkdlsjf"),
            message("4", by: "bob", "420 blaze it"),
            message("5", by: "carl", "hi", at: wednesday(hour: 23, minute: 11), replyTo: "carl"),
            message("6", by: "alice", "same", at: wednesday(hour: 15)),
            message("7", by: "carl", "same", at: wednesday(hour: 15, second: 2)),
        ]
        let boards = RecapStats.leaderboards(for: archive(messages), timeZone: utc)
        let found = examples(messages)
        for boardID in AwardExamples.boardIDs {
            let board = boards.first { $0.id == boardID }!
            for entry in board.entries {
                #expect(found.matches(boardID: boardID, for: entry).count == Int(entry.value), "\(boardID) \(entry.label)")
            }
        }
    }

    @Test func otherBoardsHaveNoExamples() {
        let found = examples([message("1", by: "alice", pangram)])
        #expect(found.matches(boardID: "messages", for: person("alice")).isEmpty)
        #expect(found.quote(boardID: "messages", for: person("alice")) == nil)
    }

    // MARK: Picking the quote

    @Test func theQuoteIsTheMostReactedMatch() {
        let found = examples([
            message("1", by: "alice", "first " + pangram, at: wednesday(hour: 9), likes: 2),
            message("2", by: "alice", "second " + pangram, at: wednesday(hour: 10), likes: 7),
            message("3", by: "alice", "third " + pangram, at: wednesday(hour: 11), likes: 1),
        ])
        #expect(found.quote(boardID: "pangrams", for: person("alice"))?.messageID == "2")
    }

    @Test func reactionTiesGoToTheMostRecent() {
        let found = examples([
            message("1", by: "alice", "first " + pangram, at: wednesday(hour: 9)),
            message("2", by: "alice", "second " + pangram, at: wednesday(hour: 11)),
            message("3", by: "alice", "third " + pangram, at: wednesday(hour: 10)),
        ])
        #expect(found.quote(boardID: "pangrams", for: person("alice"))?.messageID == "2")
    }

    @Test func nsfwChannelMessagesAreNeverQuotedButStillListed() {
        let found = examples([
            message("1", by: "alice", "spicy " + pangram, channel: "spicy", likes: 9),
            message("2", by: "alice", "tame " + pangram),
        ], nsfw: ["spicy"])
        #expect(found.quote(boardID: "pangrams", for: person("alice"))?.messageID == "2")
        let listed = found.matches(boardID: "pangrams", for: person("alice"))
        #expect(listed.map(\.messageID) == ["1", "2"])
        #expect(listed.map { found.isNSFW($0) } == [true, false])
    }

    @Test func noQuoteWhenEveryMatchIsNSFW() {
        let found = examples([message("1", by: "alice", pangram, channel: "spicy")], nsfw: ["spicy"])
        #expect(found.quote(boardID: "pangrams", for: person("alice")) == nil)
    }

    @Test func messagesWithNoTextAreNotQuoted() {
        let found = examples([
            message("1", by: "alice", "", at: wednesday(hour: 11, minute: 11), likes: 5),
            message("2", by: "alice", "wish", at: wednesday(hour: 23, minute: 11)),
        ])
        #expect(found.quote(boardID: "wishes", for: person("alice"))?.messageID == "2")
    }

    // MARK: Readable text

    @Test func mentionsChannelsAndCustomEmojiReadAsNames() {
        let found = examples([message("1", by: "alice", "<@bob> <@!carl> 69 in <#general> <:pog:123> <a:dance:456> <@999>")])
        #expect(found.matches(boardID: "nice", for: person("alice")).first?.text
                == "@Bob @Carl 69 in #general :pog: :dance: @someone")
    }

    @Test func lineBreaksAndRunsOfSpacesBecomeOneSpace() {
        let found = examples([message("1", by: "alice", "lol\n\n  69   \t nice")])
        #expect(found.matches(boardID: "nice", for: person("alice")).first?.text == "lol 69 nice")
    }

    // MARK: On the show and in the results

    func show(_ messages: [ArchivedMessage], scoring: ScoringSettings = ScoringSettings()) -> AwardShow {
        let server = archive(messages)
        return AwardShow(boards: RecapStats.leaderboards(for: server, timeZone: utc), afterHoursBoards: [], users: server.users,
                         hidden: [], hostID: "", scoring: scoring, examples: examples(messages))
    }

    @Test func theRevealQuotesTheWinnersExample() throws {
        let show = show([message("1", by: "alice", pangram), message("2", by: "bob", "hello")])
        let tile = try #require(show.tile("pangram"))
        let winner = try #require(tile.winners.first)
        #expect(show.example(for: winner, on: tile)?.messageID == "1")
        let yapper = try #require(show.tile("yapper"))
        #expect(show.example(for: try #require(yapper.winners.first), on: yapper) == nil)
    }

    @Test func messageAwardsStillQuoteInBothMode() throws {
        let show = show([message("1", by: "alice", pangram)], scoring: ScoringSettings(mode: .both, minMessages: 1))
        let tile = try #require(show.tile("pangram"))
        #expect(show.example(for: try #require(tile.mainWinners.first), on: tile)?.messageID == "1")
    }

    @Test func resultsKeepExamplesAndSkipTheServersNSFWChannelsForQuotes() throws {
        var server = archive([message("1", by: "alice", "spicy " + pangram, channel: "spicy", likes: 5),
                              message("2", by: "alice", pangram)])
        server.channels[1].isNSFW = true
        var results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        #expect(results.examples.quote(boardID: "pangrams", for: person("alice"))?.messageID == "2")
        results.setNSFWChannels([])
        #expect(results.examples.quote(boardID: "pangrams", for: person("alice"))?.messageID == "1")
        #expect(results.examples.matches(boardID: "pangrams", for: person("alice")).count == 2)
    }

    // MARK: Truncating

    @Test func shortTextIsLeftAlone() {
        #expect(AwardExamples.truncated("hello there", limit: 20) == "hello there")
    }

    @Test func longTextIsCutAtAWordWithAnEllipsis() {
        #expect(AwardExamples.truncated("the quick brown fox jumps over", limit: 18) == "the quick brown…")
    }

    @Test func trailingPunctuationIsDroppedBeforeTheEllipsis() {
        #expect(AwardExamples.truncated("wow, really, truly amazing", limit: 13) == "wow, really…")
    }

    @Test func oneLongWordIsCutMidWord() {
        #expect(AwardExamples.truncated("asdfjkljfkdlsjfkdlasdf", limit: 10) == "asdfjkljf…")
    }

    @Test func truncatingCountsTheEllipsis() {
        let cut = AwardExamples.truncated(String(repeating: "word ", count: 50), limit: 40)
        #expect(cut.count <= 40)
        #expect(cut.hasSuffix("word…"))
    }
}
