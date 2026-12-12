import Foundation
import Testing
@testable import DiscordRecapBot

struct ServerMostsTests {

    let utc = TimeZone(identifier: "UTC")!
    /// 2026-03-04 (a Wednesday), noon UTC.
    let noon = Date(timeIntervalSince1970: 1_772_582_400 + 12 * 3600)

    func message(_ id: String, by author: String = "alice", _ content: String = "", at date: Date? = nil,
                 channel: String = "general", reactions: [ArchivedReaction] = [],
                 files: [ArchivedAttachment] = [], embeds: [ArchivedEmbed] = []) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: channel, authorID: author, timestamp: date ?? noon, content: content,
                        attachmentCount: files.count, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                        isEdited: false, isPinned: false, reactions: reactions, attachments: files, embeds: embeds)
    }

    func reaction(_ emoji: String, key: String? = nil, count: Int, by userIDs: [String]? = nil) -> ArchivedReaction {
        ArchivedReaction(emoji: emoji, emojiKey: key ?? emoji, count: count, userIDs: userIDs)
    }

    /// Alice, Bob and Carl plus a bot, in #general, #memes and #bots.
    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test", rangeStart: noon, rangeEnd: noon.addingTimeInterval(86400 * 300))
        for user in ["alice", "bob", "carl"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        archive.channels = [
            ArchivedChannel(id: "general", name: "general", status: .complete),
            ArchivedChannel(id: "memes", name: "memes", status: .complete),
            ArchivedChannel(id: "bots", name: "bot-spam", status: .complete),
        ]
        archive.messages = messages
        return archive
    }

    func mosts(_ archive: ServerArchive, games: Set<String> = [], excluding: Set<String> = [],
               timeZone: TimeZone? = nil) -> ServerMosts {
        ServerMosts.compute(archive: archive, gameRoleIDs: games, excludedChannelIDs: excluding, timeZone: timeZone ?? utc)
    }

    func rows(_ stat: ServerMosts.Stat, _ mosts: ServerMosts) -> [String] {
        (mosts.board(stat)?.entries ?? []).map { "\($0.label) \(Int($0.value))" }
    }

    // MARK: Emoji

    @Test func mostUsedEmojiAddsTypedEmojiToReactionsCountingEachMessageOnce() {
        let server = archive([
            message("1", "lol 😂😂😂 <:pog:42>", reactions: [reaction("😂", count: 3), reaction(":pog:", key: "pog:42", count: 2)]),
            message("2", by: "bob", "😂 <a:pog_dance:42> 🔥"),
            message("3", by: "robot", "🔥🔥 <:pog:42>"), // bots' messages don't count…
            message("4", by: "robot", "poll", reactions: [reaction("🔥", count: 2, by: ["alice", "robot"])]), // …nor bots' reactions
            message("5", by: "carl", "😂"),
        ])

        let result = mosts(server)

        // 😂: messages 1, 2 and 5 plus three reactions. pog: typed twice (renamed, same ID) plus two reactions.
        #expect(rows(.mostUsedEmoji, result) == ["😂 6", ":pog: 4", "🔥 2"])
        let pog = result.board(.mostUsedEmoji)?.entries.first { $0.label == ":pog:" }
        #expect(pog?.id == "pog:42")
        #expect(pog?.detail == "2 typed · 2 reactions")
        #expect(result.typedEmoji?.entries.map(\.label) == ["😂", ":pog:", "🔥"])
        #expect(result.reactionEmoji?.entries.map { "\($0.label) \(Int($0.value))" } == ["😂 3", ":pog: 2", "🔥 1"])
    }

    @Test func emojiTypedWithAndWithoutTheVariationSelectorAreTheSameEmoji() {
        let server = archive([message("1", "❤️"), message("2", by: "bob", "❤", reactions: [reaction("❤️", count: 1)])])

        #expect(rows(.mostUsedEmoji, mosts(server)) == ["❤️ 3"])
    }

    // MARK: Games

    func gamesArchive() -> ServerArchive {
        var server = archive([
            message("1", "anyone up for <@&111>? <@&111> <@&111>"),
            message("2", by: "bob", "<@&111> tonight, <@&222> tomorrow"),
            message("3", by: "carl", "<@&333> is not a game"),
            message("4", by: "robot", "<@&222> server restarting"),
        ])
        server.roles = [
            ArchivedRole(id: "111", name: "Minecraft", color: 0, position: 3),
            ArchivedRole(id: "222", name: "Valorant", color: 0, position: 2),
            ArchivedRole(id: "333", name: "Mods", color: 0, position: 4),
            ArchivedRole(id: "444", name: "Chess", color: 0, position: 1),
        ]
        server.memberIDs = ["alice", "bob", "carl", "robot"]
        server.memberRoleIDs = ["alice": ["111", "222", "333"], "bob": ["222"], "carl": ["222"], "robot": ["111"], "dana": ["111"]]
        return server
    }

    @Test func popularGamesRanksPickedGameRolesByMembersHoldingThem() {
        let result = mosts(gamesArchive(), games: ["111", "222", "444"])

        // Bots and people no longer in the server don't count; Chess has nobody, so it's left out.
        #expect(rows(.popularGames, result) == ["Valorant 3", "Minecraft 1"])
        #expect(result.board(.popularGames)?.entries.first?.id == "222")
    }

    @Test func pingedGamesCountsHumanMessagesThatPingEachGameRole() {
        let result = mosts(gamesArchive(), games: ["111", "222"])

        #expect(rows(.pingedGames, result) == ["Minecraft 2", "Valorant 1"])
    }

    @Test func gameStatsAreLeftOutUntilGameRolesArePicked() {
        let result = mosts(gamesArchive())

        #expect(result.board(.popularGames) == nil)
        #expect(result.board(.pingedGames) == nil)
    }

    // MARK: Chats and dates

    @Test func busiestChatsCountsHumanMessagesPerChannelLeavingOutExcludedOnes() {
        let server = archive([
            message("1"), message("2", channel: "memes"), message("3", channel: "memes"),
            message("4", channel: "bots"), message("5", channel: "bots"), message("6", channel: "bots"),
            message("7", by: "robot", channel: "general"), message("8", by: "robot", channel: "general"),
        ])

        #expect(rows(.busiestChats, mosts(server)) == ["#bot-spam 3", "#memes 2", "#general 1"])
        #expect(rows(.busiestChats, mosts(server, excluding: ["bots"])) == ["#memes 2", "#general 1"])
        #expect(mosts(server, excluding: ["bots"]).board(.busiestChats)?.entries.first?.id == "memes")
    }

    @Test func busiestDayAndMonthUseTheGivenTimeZone() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let march5 = noon.addingTimeInterval(86400 - 10 * 3600) // 2026-03-05 02:00 UTC, still March 4 in New York
        let server = archive([
            message("1", at: march5), message("2", at: march5), message("3", at: march5),
            message("4", at: march5.addingTimeInterval(12 * 3600)), message("5", at: march5.addingTimeInterval(12 * 3600)),
            message("6", at: noon.addingTimeInterval(40 * 86400)), // April 13
            message("7", by: "robot", at: noon.addingTimeInterval(40 * 86400)),
        ])

        let local = mosts(server, timeZone: newYork)
        #expect(local.board(.busiestDay)?.entries.map(\.id) == ["2026-03-04", "2026-03-05", "2026-04-13"])
        #expect(local.board(.busiestDay)?.entries.map(\.value) == [3, 2, 1])
        #expect(local.board(.busiestMonth)?.entries.map(\.id) == ["2026-03", "2026-04"])
        #expect(local.board(.busiestMonth)?.entries.map(\.value) == [5, 1])

        // In UTC all five March messages fall on the 5th.
        #expect(mosts(server).board(.busiestDay)?.entries.first?.id == "2026-03-05")
        #expect(mosts(server).board(.busiestDay)?.entries.first?.value == 5)
    }

    // MARK: Links

    @Test func topSitesCountsLinksByHostWithoutCountingAMessagesPreviewAgain() {
        let server = archive([
            message("1", "https://www.youtube.com/watch?v=a and https://youtu.be/b",
                    embeds: [ArchivedEmbed(type: "video", url: "https://www.youtube.com/watch?v=a")]),
            message("2", by: "bob", "(https://twitter.com/x/status/1) https://x.com/y/status/2."),
            message("3", by: "carl", "https://YouTube.com/watch?v=c"),
            message("4", by: "carl", "https://tenor.com/view/cat-gif-1 and https://cdn.discordapp.com/a/b.png"),
            message("5", by: "carl", "look", embeds: [ArchivedEmbed(type: "link", url: "https://example.org/page")]),
            message("6", by: "robot", "https://example.org/1 https://example.org/2 https://example.org/3"),
        ])

        #expect(rows(.topSites, mosts(server)) == ["youtube.com 3", "x.com 2", "example.org 1"])
    }

    // MARK: GIFs

    @Test func topGIFsMatchesTheSameGIFHoweverItWasPosted() {
        let cat = "https://tenor.com/view/cat-dance-gif-12345"
        let server = archive([
            message("1", cat, embeds: [ArchivedEmbed(type: "gifv", url: cat)]),
            message("2", by: "bob", "lol", embeds: [ArchivedEmbed(type: "gifv", url: "https://tenor.com/en-GB/view/cat-dance-gif-12345/")]),
            message("3", by: "carl", "https://giphy.com/gifs/happy-dog-AbC123"),
            message("4", by: "carl", "https://media.giphy.com/media/AbC123/giphy.gif"),
            message("5", files: [ArchivedAttachment(filename: "Party.gif", contentType: "image/gif")]),
            message("6", by: "bob", files: [ArchivedAttachment(filename: "party.gif", contentType: nil)]),
            message("7", by: "bob", files: [ArchivedAttachment(filename: "image.gif", contentType: "image/gif"),
                                            ArchivedAttachment(filename: "photo.png", contentType: "image/png")]),
            message("8", by: "robot", cat),
        ])

        let board = mosts(server).board(.topGIFs)

        #expect(board?.entries.map(\.id) == ["tenor:12345", "giphy:AbC123", "file:party.gif"])
        #expect(board?.entries.map(\.value) == [2, 2, 2])
        #expect(board?.entries.first?.label == "cat dance")
        #expect(board?.entries.first?.detail == cat)
    }

    // MARK: Words

    @Test func topWordsSkipsFillerLinksMentionsEmojiAndNumbers() {
        let server = archive([
            message("1", "The PIZZA is great, I don't care lol"),
            message("2", by: "bob", "pizza pizza <@123> <:pog:42> https://pizza.com/pizza 2026 x"),
            message("3", by: "carl", "great pizza"),
            message("4", by: "robot", "great great great great great"),
        ])

        #expect(rows(.topWords, mosts(server)) == ["pizza 4", "great 2", "care 1"])
    }

    // MARK: Overall

    @Test func countsFiftyThousandMessagesQuickly() {
        let vocabulary = (0..<3000).map { "word\($0)" } + ["the", "lol", "😂", "<:pog:42>", "https://youtu.be/x", "<@&111>"]
        let messages = (0..<50_000).map { index in
            let words = (0..<(3 + index % 12)).map { offset in vocabulary[(index * 31 + offset * 7) % vocabulary.count] }
            return message("\(index)", by: ["alice", "bob", "carl"][index % 3], words.joined(separator: " "),
                           at: noon.addingTimeInterval(Double(index) * 600))
        }
        let server = archive(messages)
        let elapsed = ContinuousClock().measure { _ = ServerMosts.Counts(archive: server, timeZone: utc) }
        print("ServerMosts perf: counts for 50k messages took \(elapsed)")
        #expect(elapsed < .seconds(5))
    }


    @Test func listsStatsInOrderAndLeavesOutOnesWithNoData() {
        var server = gamesArchive()
        server.messages.append(message("9", "😂 https://example.org https://tenor.com/view/cat-gif-9 pizza"))

        let result = mosts(server, games: ["111", "222"])

        #expect(result.stats.map(\.id) == ServerMosts.Stat.allCases.map(\.rawValue))
        #expect(result.stats.allSatisfy { $0.category == .mosts && !$0.title.isEmpty && !$0.entries.isEmpty })
        #expect(mosts(archive([])).stats.isEmpty)
    }
}

/// Server Mosts in a server's results, following the host's saved game roles and excluded chats.
struct ServerMostsResultsTests {

    let fixtures = ServerMostsTests()

    func server() -> ServerArchive {
        var server = fixtures.gamesArchive()
        server.messages.append(fixtures.message("9", channel: "bots"))
        server.messages.append(fixtures.message("10", channel: "bots"))
        server.messages.append(fixtures.message("11", channel: "bots"))
        return server
    }

    @Test func resultsRecountMostsWhenGameRolesOrExcludedChatsChange() {
        var results = ServerResults(archive: server(), omitted: [], nsfwOverride: nil)
        #expect(results.serverMosts.board(.popularGames) == nil)
        #expect(results.serverMosts.board(.busiestChats)?.entries.first?.id == "bots")

        results.setGameRoles(["222"])
        results.setMostsExcludedChannels(["bots"])

        #expect(results.gameRoleIDs == ["222"])
        #expect(results.mostsExcludedChannelIDs == ["bots"])
        #expect(results.serverMosts.board(.popularGames)?.entries.map(\.label) == ["Valorant"])
        #expect(results.serverMosts.board(.busiestChats)?.entries.contains { $0.id == "bots" } == false)
    }

    @Test func loadedAndCaughtUpResultsUseTheSavedMostsSettings() async throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(server())
        try store.saveGameRoleIDs(["111"], guildID: "g")

        let loaded = try #require(try await ServerResults.load(guildID: "g", from: store))
        #expect(loaded.serverMosts.board(.popularGames)?.entries.map(\.id) == ["111"])

        try store.saveGameRoleIDs(["222"], guildID: "g")
        try store.saveMostsExcludedChannelIDs(["bots"], guildID: "g")
        let caughtUp = loaded.catchingUp(with: store)

        #expect(caughtUp.serverMosts.board(.popularGames)?.entries.map(\.id) == ["222"])
        #expect(caughtUp.mostsExcludedChannelIDs == ["bots"])
    }
}
