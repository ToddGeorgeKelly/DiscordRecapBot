import Foundation
import Testing
@testable import DiscordRecapBot

struct RecapStatsTests {

    let utc = TimeZone(identifier: "UTC")!

    /// 2026-03-04 (a Wednesday) at the given UTC hour.
    func wednesday(hour: Int) -> Date {
        Date(timeIntervalSince1970: 1_772_582_400 + TimeInterval(hour * 3600))
    }

    func message(
        _ id: String,
        by author: String,
        _ content: String = "hello there",
        at date: Date? = nil,
        channel: String = "general",
        reactions: [ArchivedReaction] = [],
        mentions: [String] = [],
        replyTo: String? = nil,
        attachments: Int = 0,
        edited: Bool = false,
        files: [ArchivedAttachment] = [],
        embeds: [ArchivedEmbed] = []
    ) -> ArchivedMessage {
        ArchivedMessage(
            id: id, channelID: channel, authorID: author,
            timestamp: date ?? wednesday(hour: 12),
            content: content, attachmentCount: attachments, stickerCount: 0,
            mentionedUserIDs: mentions, replyToAuthorID: replyTo,
            isEdited: edited, isPinned: false, reactions: reactions,
            attachments: files, embeds: embeds
        )
    }

    func archive(_ messages: [ArchivedMessage], users: [String] = ["alice", "bob", "carl"]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server",
                                    rangeStart: wednesday(hour: 0), rangeEnd: wednesday(hour: 0).addingTimeInterval(86400 * 365))
        for user in users {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete)]
        archive.messages = messages
        return archive
    }

    func board(_ key: String, _ boards: [Leaderboard]) -> Leaderboard {
        guard let found = boards.first(where: { $0.id == key }) else {
            Issue.record("No leaderboard with id \(key)")
            return Leaderboard(id: key, title: "", blurb: "", category: .activity, entries: [])
        }
        return found
    }

    /// `count` messages by one author, one minute apart, starting at noon on the test Wednesday.
    func many(_ count: Int, by author: String, _ content: String = "hello there", reactions: Int = 0,
              editedCount: Int = 0) -> [ArchivedMessage] {
        (0..<count).map { index in
            message("\(author)-\(index)", by: author, content, at: wednesday(hour: 12).addingTimeInterval(Double(index) * 60),
                    reactions: reactions > 0 ? [ArchivedReaction(emoji: "👍", emojiKey: "👍", count: reactions, userIDs: nil)] : [],
                    edited: index < editedCount)
        }
    }

    /// The test Wednesday plus whole minutes after midnight UTC.
    func minute(_ minutes: Int) -> Date {
        wednesday(hour: 0).addingTimeInterval(Double(minutes) * 60)
    }

    func value(_ label: String, in board: Leaderboard) -> Double? {
        board.entries.first { $0.label == label }?.value
    }

    @Test func countsMessagesPerUserIncludingSilentMembers() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice"), message("2", by: "alice"), message("3", by: "bob"),
        ]), timeZone: utc)
        let messages = board("messages", boards)
        #expect(messages.entries.map(\.label) == ["Alice", "Bob", "Carl"])
        #expect(messages.entries.map(\.value) == [2, 1, 0])
    }

    @Test func countsWordsAndLongestMessage() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", "one two three"), message("2", by: "bob", "a really long message here"),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("words", boards)) == 3)
        #expect(value("Bob", in: board("longestMessage", boards)) == 26)
    }

    @Test func reactionsGivenReceivedAndSelfReacts() {
        let reactions = [
            ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 2, userIDs: ["bob", "alice"]),
            ArchivedReaction(emoji: ":pog:", emojiKey: "pog:123", count: 1, userIDs: ["bob"]),
        ]
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", reactions: reactions),
        ]), timeZone: utc)
        #expect(value("Bob", in: board("reactionsGiven", boards)) == 2)
        #expect(value("Alice", in: board("reactionsReceived", boards)) == 3)
        #expect(value("Alice", in: board("selfReacts", boards)) == 1)
        #expect(board("topReactionEmojis", boards).entries.first?.label == "😂")
    }

    @Test func reactionsGivenIsOmittedWhenReactorsWereNotFetched() {
        let reactions = [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 2, userIDs: nil)]
        let boards = RecapStats.leaderboards(for: archive([message("1", by: "alice", reactions: reactions)]), timeZone: utc)
        #expect(boards.contains { $0.id == "reactionsGiven" } == false)
        #expect(value("Alice", in: board("reactionsReceived", boards)) == 2)
    }

    @Test func timeOfDayBucketsUseTheGivenTimeZone() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: wednesday(hour: 2)),
            message("2", by: "bob", at: wednesday(hour: 6)),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("nightOwl", boards)) == 1)
        #expect(value("Bob", in: board("earlyBird", boards)) == 1)
        #expect(value("Bob", in: board("nightOwl", boards)) == 0)
    }

    @Test func textPatternCounts() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", "WHY IS THIS HAPPENING"),
            message("2", by: "alice", "lmao what?"),
            message("3", by: "bob", "check https://example.com"),
            message("4", by: "carl", "ok"),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("allCaps", boards)) == 1)
        #expect(value("Alice", in: board("laughs", boards)) == 1)
        #expect(value("Alice", in: board("questions", boards)) == 1)
        #expect(value("Bob", in: board("links", boards)) == 1)
        #expect(value("Carl", in: board("oneWord", boards)) == 1)
    }

    @Test func mentionsRepliesEditsAndAttachments() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", mentions: ["bob"], replyTo: "bob", attachments: 2, edited: true),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("mentionsGiven", boards)) == 1)
        #expect(value("Bob", in: board("mentionsReceived", boards)) == 1)
        #expect(value("Bob", in: board("repliesReceived", boards)) == 1)
        #expect(value("Alice", in: board("edits", boards)) == 1)
        #expect(value("Alice", in: board("attachments", boards)) == 2)
    }

    @Test func mentionsMadeCountDistinctHumansOtherThanThemselvesSoBothMentionBoardsShareOneTotal() {
        var server = archive([
            message("1", by: "alice", mentions: ["bob", "bob", "alice", "robot", "carl"]),
            message("2", by: "bob", mentions: ["alice"]),
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        let boards = RecapStats.leaderboards(for: server, timeZone: utc)
        #expect(value("Alice", in: board("mentionsGiven", boards)) == 2)
        #expect(value("Bob", in: board("mentionsGiven", boards)) == 1)
        let given = board("mentionsGiven", boards).entries.reduce(0) { $0 + $1.value }
        let received = board("mentionsReceived", boards).entries.reduce(0) { $0 + $1.value }
        #expect(given == received)
    }

    @Test func botsAreExcludedFromUserBoards() {
        var server = archive([message("1", by: "robot")])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        let boards = RecapStats.leaderboards(for: server, timeZone: utc)
        #expect(value("Robot", in: board("messages", boards)) == nil)
    }

    @Test func serverWideBoards() {
        var server = archive([
            message("1", by: "alice", channel: "memes"), message("2", by: "bob", channel: "memes"),
            message("3", by: "bob", channel: "general"),
        ])
        server.channels.append(ArchivedChannel(id: "memes", name: "memes", status: .complete))
        let boards = RecapStats.leaderboards(for: server, timeZone: utc)
        #expect(board("topChannels", boards).entries.first?.label == "#memes")
        #expect(board("busiestHours", boards).entries.first?.value == 3)
    }

    @Test func activeDaysCountsDistinctDays() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: wednesday(hour: 1)),
            message("2", by: "alice", at: wednesday(hour: 5)),
            message("3", by: "alice", at: wednesday(hour: 30)),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("activeDays", boards)) == 2)
    }

    // MARK: - Award stats

    @Test func averageLengthNeedsFiftyMessages() {
        let boards = RecapStats.leaderboards(for: archive(
            many(50, by: "alice", "hello there") + many(50, by: "bob", "hi") + many(49, by: "carl", String(repeating: "x", count: 300))
        ), timeZone: utc)
        let averageLength = board("averageLength", boards)
        #expect(averageLength.entries.map(\.label) == ["Alice", "Bob"])
        #expect(averageLength.entries.map(\.value) == [11, 2])
        #expect(averageLength.blurb.contains("50"))
    }

    @Test func workHoursAreWeekdaysNineToFive() {
        let saturday = wednesday(hour: 72 + 10)
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: wednesday(hour: 9)),
            message("2", by: "alice", at: wednesday(hour: 16)),
            message("3", by: "alice", at: wednesday(hour: 17)),
            message("4", by: "bob", at: saturday),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("workHours", boards)) == 2)
        #expect(value("Bob", in: board("workHours", boards)) == 0)
    }

    @Test func reactionsPerMessageNeedsFiftyMessages() {
        let boards = RecapStats.leaderboards(for: archive(
            many(50, by: "alice", reactions: 2) + many(50, by: "bob") + many(1, by: "carl", reactions: 9)
        ), timeZone: utc)
        let perMessage = board("reactionsPerMessage", boards)
        #expect(perMessage.entries.map(\.label) == ["Alice", "Bob"])
        #expect(perMessage.entries.map(\.value) == [2, 0])
    }

    @Test func imagesAndGIFs() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", "lol", files: [ArchivedAttachment(filename: "meme.png", contentType: "image/png")],
                    embeds: [ArchivedEmbed(type: "image", url: "https://i.imgur.com/x.jpg")]),
            message("2", by: "bob", files: [ArchivedAttachment(filename: "dance.gif", contentType: "image/gif")]),
            message("3", by: "bob", files: [ArchivedAttachment(filename: "spin.GIF", contentType: nil)]),
            message("4", by: "carl", "https://tenor.com/view/cat-123", embeds: [ArchivedEmbed(type: "gifv", url: "https://tenor.com/view/cat-123")]),
            message("5", by: "carl", "https://giphy.com/gifs/dog"),
            message("6", by: "carl", files: [ArchivedAttachment(filename: "notes.txt", contentType: "text/plain")]),
        ], users: ["alice", "bob", "carl"]), timeZone: utc)
        #expect(value("Alice", in: board("images", boards)) == 2)
        #expect(value("Bob", in: board("images", boards)) == 0)
        #expect(value("Bob", in: board("gifs", boards)) == 2)
        #expect(value("Carl", in: board("gifs", boards)) == 2)
        #expect(value("Alice", in: board("gifs", boards)) == 0)
    }

    @Test func countsUnicodeAndCustomEmojiTyped() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", "nice 😂😂 <:pog:123> <a:dance:456> 👍🏽 ok"),
            message("2", by: "bob", "123 # * plain text"),
            message("3", by: "carl", "❤️ 👨‍👩‍👧"),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("emojis", boards)) == 5)
        #expect(value("Bob", in: board("emojis", boards)) == 0)
        #expect(value("Carl", in: board("emojis", boards)) == 2)
    }

    @Test func editRateIsAPercentageOfFiftyPlusMessages() {
        let boards = RecapStats.leaderboards(for: archive(
            many(50, by: "alice", editedCount: 10) + many(10, by: "bob", editedCount: 10)
        ), timeZone: utc)
        #expect(value("Alice", in: board("editRate", boards)) == 20)
        #expect(value("Bob", in: board("editRate", boards)) == nil)
    }

    @Test func monologuesAreFivePlusInARowWithTenMinuteGaps() {
        let boards = RecapStats.leaderboards(for: archive([
            // Alice: 5 in a row, 2 minutes apart. Bob posting in another channel doesn't break it.
            message("1", by: "alice", at: minute(600)), message("2", by: "alice", at: minute(602)),
            message("3", by: "bob", at: minute(603), channel: "memes"),
            message("4", by: "alice", at: minute(604)), message("5", by: "alice", at: minute(606)),
            message("6", by: "alice", at: minute(608)),
            // Bob interrupts; Carl then posts 4 (too few).
            message("7", by: "bob", at: minute(620)),
            message("8", by: "carl", at: minute(621)), message("9", by: "carl", at: minute(622)),
            message("10", by: "carl", at: minute(623)), message("11", by: "carl", at: minute(624)),
            // Bob posts 6, but a 15-minute gap splits them into 3 + 3.
            message("12", by: "bob", at: minute(700)), message("13", by: "bob", at: minute(701)),
            message("14", by: "bob", at: minute(702)), message("15", by: "bob", at: minute(717)),
            message("16", by: "bob", at: minute(718)), message("17", by: "bob", at: minute(719)),
        ].shuffled()), timeZone: utc)
        let monologues = board("monologues", boards)
        #expect(value("Alice", in: monologues) == 1)
        #expect(value("Bob", in: monologues) == 0)
        #expect(value("Carl", in: monologues) == 0)
    }

    @Test func deadChatsAreFourHourSilences() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: minute(600)),
            message("2", by: "bob", at: minute(630)),
            message("3", by: "carl", at: minute(630 + 300)),   // 5h later: Bob killed it, Carl revived it
            message("4", by: "alice", at: minute(931)),
            message("5", by: "bob", at: minute(931 + 240)),    // exactly 4h: Alice killed it, Bob revived it
            message("6", by: "carl", at: minute(1200)),        // last message: nothing after it, so no kill
            message("7", by: "alice", at: minute(660), channel: "memes"),
        ].shuffled()), timeZone: utc)
        let killers = board("chatKills", boards), revivals = board("chatRevivals", boards)
        #expect(value("Alice", in: killers) == 1)
        #expect(value("Bob", in: killers) == 1)
        #expect(value("Carl", in: killers) == 0)
        #expect(value("Carl", in: revivals) == 1)
        #expect(value("Bob", in: revivals) == 1)
        #expect(value("Alice", in: revivals) == 0)
    }

    @Test func longestDailyStreak() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: wednesday(hour: 1)), message("2", by: "alice", at: wednesday(hour: 25)),
            message("3", by: "alice", at: wednesday(hour: 49)), message("4", by: "alice", at: wednesday(hour: 50)),
            message("5", by: "alice", at: wednesday(hour: 97)),
            message("6", by: "bob", at: wednesday(hour: 1)),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("streak", boards)) == 3)
        #expect(value("Bob", in: board("streak", boards)) == 1)
        #expect(value("Carl", in: board("streak", boards)) == 0)
    }

    @Test func channelsPostedIn() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", channel: "general"), message("2", by: "alice", channel: "memes"),
            message("3", by: "alice", channel: "general"), message("4", by: "bob", channel: "general"),
        ]), timeZone: utc)
        #expect(value("Alice", in: board("channelsPosted", boards)) == 2)
        #expect(value("Bob", in: board("channelsPosted", boards)) == 1)
    }

    @Test func bestDayShowsTheDate() {
        let boards = RecapStats.leaderboards(for: archive([
            message("1", by: "alice", at: wednesday(hour: 1)), message("2", by: "alice", at: wednesday(hour: 2)),
            message("3", by: "alice", at: wednesday(hour: 3)), message("4", by: "alice", at: wednesday(hour: 30)),
            message("5", by: "alice", at: wednesday(hour: 31)),
        ]), timeZone: utc)
        let bestDay = board("bestDay", boards)
        #expect(value("Alice", in: bestDay) == 3)
        #expect(bestDay.entries.first?.detail?.contains("Mar 4") == true)
    }

    @Test func ghostBoardOnlyCountsTenPlusMessages() {
        let boards = RecapStats.leaderboards(for: archive(many(12, by: "alice") + many(10, by: "bob") + many(9, by: "carl")), timeZone: utc)
        let ghost = board("messagesTenPlus", boards)
        #expect(ghost.entries.map(\.label) == ["Alice", "Bob"])
        #expect(ghost.entries.last?.value == 10)
    }

    @Test func duosCountRepliesAndPingsBetweenTwoPeople() {
        var server = archive([
            message("1", by: "alice", mentions: ["bob"], replyTo: "bob"),   // reply that pings: counts once
            message("2", by: "bob", mentions: ["alice"]),
            message("3", by: "carl", mentions: ["alice", "carl"]),          // self-mention ignored
            message("4", by: "carl", mentions: ["robot"]),                  // bots ignored
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        let duos = board("duos", RecapStats.leaderboards(for: server, timeZone: utc))
        #expect(duos.entries.map(\.label) == ["Alice & Bob", "Alice & Carl"])
        #expect(duos.entries.map(\.value) == [2, 1])
    }

    @Test func findsHaikusAndCountsThemPerPersonLeavingOutBots() {
        let pond = "An old silent pond, a frog jumps into the pond. Splash! Silence again"
        let middle = "I am first with five then seven in the middle five again to end"
        var server = archive([
            message("1", by: "alice", pond, at: wednesday(hour: 9)),
            message("2", by: "alice", middle, at: wednesday(hour: 10)),
            message("3", by: "bob", middle, at: wednesday(hour: 11)),
            message("4", by: "carl", "not a haiku at all"),
            message("5", by: "robot", pond),
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)

        let haikus = RecapStats.haikus(for: server)
        #expect(haikus.map(\.messageID) == ["1", "2", "3"])
        #expect(haikus.first?.lines == ["An old silent pond,", "a frog jumps into the pond.", "Splash! Silence again"])
        #expect(haikus.first?.author == "Alice")
        #expect(haikus.first?.channel == "#general")
        #expect(haikus.first?.date == wednesday(hour: 9))

        let counts = board("haikus", RecapStats.leaderboards(for: server, timeZone: utc))
        #expect(counts.entries.map(\.label) == ["Alice", "Bob", "Carl"])
        #expect(counts.entries.map(\.value) == [2, 1, 0])

        let poet = Award.all.first { $0.id == "accidental_poet" }
        #expect(poet?.winner(in: [counts])?.label == "Alice")
    }

    @Test func longestMessagesRanksSingleMessagesByLengthLeavingOutBots() {
        var server = archive([
            message("1", by: "alice", "short"),
            message("2", by: "bob", String(repeating: "b", count: 200)),
            message("3", by: "alice", "a medium one"),
            message("4", by: "robot", String(repeating: "r", count: 500)),
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)

        let longest = board("longestMessages", RecapStats.leaderboards(for: server, timeZone: utc))
        #expect(longest.category == .style)
        #expect(longest.entries.map(\.id) == ["2", "3", "1"])
        #expect(longest.entries.map(\.label) == ["Bob", "Alice", "Alice"])
        #expect(longest.entries.map(\.value) == [200, 12, 5])
        #expect(longest.entries.first?.detail == String(repeating: "b", count: 120))
        #expect(longest.entries.last?.detail == "short")
    }

    @Test func longestMessagesKeepsTheTop25() {
        let messages = (1...30).map { length in
            message("m\(length)", by: "alice", String(repeating: "x", count: length))
        }
        let longest = board("longestMessages", RecapStats.leaderboards(for: archive(messages), timeZone: utc))
        #expect(longest.entries.count == 25)
        #expect(longest.entries.first?.value == 30)
        #expect(longest.entries.last?.value == 6)
    }
}
