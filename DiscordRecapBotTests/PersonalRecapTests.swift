import Foundation
import Testing
@testable import DiscordRecapBot

/// The `!recap` slide's data: a person's awards, best ranks, most-liked message, and favorite emoji and GIF.
struct PersonalRecapTests {

    let noon = Date(timeIntervalSince1970: 1_772_625_600)

    func board(_ id: String, title: String? = nil, category: Leaderboard.Category = .activity,
               _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: id, title: title ?? id, blurb: "", category: category,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) })
    }

    func message(_ id: String, by author: String, _ content: String = "hello", in channel: String = "general",
                 reactions: [ArchivedReaction] = []) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: channel, authorID: author, timestamp: noon.addingTimeInterval(Double(Int(id) ?? 0) * 60),
                        content: content, attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                        isEdited: false, isPinned: false, reactions: reactions)
    }

    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server", rangeStart: noon, rangeEnd: noon.addingTimeInterval(86400))
        for user in ["alice", "bob", "carl", "dana"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete),
                            ArchivedChannel(id: "spicy", name: "spicy", status: .complete, isNSFW: true)]
        archive.messages = messages
        return archive
    }

    // MARK: Best ranks

    @Test func bestRanksKeepsTheTwelveLowestRanks() {
        // Alice is 1st on b0-b4, 2nd on b5-b9, 3rd on b10-b14.
        let boards = (0..<15).map { index in
            let place = index / 5
            var values: [(String, Double)] = [("bob", 50), ("carl", 40), ("dana", 30)]
            values.insert(("alice", 45), at: place)
            values = values.enumerated().map { ($0.element.0, Double(100 - $0.offset * 10)) }
            return board("b\(index)", values)
        }
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: boards, awards: [])
        #expect(ranks.count == 12)
        #expect(ranks.map(\.rank) == Array(repeating: 1, count: 5) + Array(repeating: 2, count: 5) + [3, 3])
        #expect(ranks.map(\.boardID).prefix(5) == ["b0", "b1", "b2", "b3", "b4"])
    }

    @Test func tiedRanksGoToTheBiggerBoardThenBoardOrder() {
        let boards = [
            board("small", [("alice", 9), ("bob", 1)]),
            board("big", [("alice", 9), ("bob", 5), ("carl", 3), ("dana", 1)]),
            board("alsoSmall", [("alice", 9), ("bob", 1)]),
        ]
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: boards, awards: [])
        #expect(ranks.map(\.boardID) == ["big", "small", "alsoSmall"])
        #expect(ranks.map(\.entrants) == [4, 2, 2])
    }

    @Test func equalValuesShareARankAndZerosDoNotRank() {
        let boards = [
            board("tied", [("bob", 9), ("alice", 9), ("carl", 2)]),
            board("zero", [("bob", 3), ("alice", 0)]),
        ]
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: boards, awards: [])
        #expect(ranks.map(\.boardID) == ["tied"])
        #expect(ranks.first?.rank == 1)
        #expect(ranks.first?.entrants == 3)
    }

    @Test func onlyPerPersonBoardsRank() {
        let pairs = Leaderboard(id: "duos", title: "Duos", blurb: "", category: .pairs,
                                entries: [.init(id: "alice|bob", label: "Alice & Bob", value: 5, people: ["alice", "bob"])])
        let server = Leaderboard(id: "topChannels", title: "Busiest channels", blurb: "", category: .server,
                                 entries: [.init(id: "general", label: "#general", value: 5)])
        let messages = Leaderboard(id: "longestMessages", title: "Longest messages", blurb: "", category: .style,
                                   entries: [.init(id: "m1", label: "Alice", value: 500, people: ["alice"])])
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: [pairs, server, messages, board("messages", [("alice", 3)]),
                                                                   board("messagesTenPlus", [("alice", 3)])], awards: [])
        #expect(ranks.map(\.boardID) == ["messages"])
    }

    @Test func ranksUseTheAwardEmojiTheBoardTitleAndAUnit() {
        let boards = [
            board("messages", title: "Messages sent", [("alice", 18402)]),
            board("streak", title: "Longest daily streak", [("alice", 96)]),
            board("editRate", title: "% of messages edited", [("alice", 12.5)]),
            board("stickers", title: "Stickers sent", [("alice", 4)]),
        ]
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: boards, awards: Award.all)
        #expect(ranks.map(\.emoji) == ["🗣️", "🔥", "✏️", "🏷️"])
        #expect(ranks.map(\.title) == ["Messages sent", "Longest daily streak", "% of messages edited", "Stickers sent"])
        #expect(ranks.map(\.value) == ["18,402", "96 days", "12.5%", "4"])
    }

    @Test func boardsBehindHiddenAwardsDoNotRank() {
        let boards = [board("nice", [("alice", 3)]), board("averageLength", [("alice", 40)])]
        // Few Words Needed shares Average length with The Novelist, which is still shown.
        let settings = AwardSettings(overrides: ["nice": .hide, "few_words": .hide])
        let hidden = PersonalRecap.hiddenBoardIDs(awards: Award.all, settings: settings)
        #expect(hidden == ["nice"])
        let ranks = PersonalRecap.bestRanks(for: "alice", boards: boards, awards: Award.all, hiddenBoardIDs: hidden)
        #expect(ranks.map(\.boardID) == ["averageLength"])
    }

    // MARK: Awards won

    @Test func awardsWonIncludeSharedAndPairWins() {
        let awards = Award.all.filter { ["yapper", "night_owl", "duo", "streak"].contains($0.id) }
        let duos = Leaderboard(id: "duos", title: "Duos", blurb: "", category: .pairs,
                               entries: [.init(id: "alice|bob", label: "Alice & Bob", value: 5, people: ["alice", "bob"])])
        let boards = [
            board("messages", [("alice", 10), ("bob", 3)]),
            board("nightOwl", [("bob", 4), ("alice", 4)]),
            board("streak", [("carl", 9), ("alice", 2)]),
            duos,
        ]
        let won = PersonalRecap.awardsWon(by: "alice", awards: awards, boards: boards, names: ["bob": "Bob"])
        #expect(won.map(\.id) == ["yapper", "night_owl", "duo"])
        #expect(won.map(\.sharedWith) == [[], ["Bob"], ["Bob"]])
        #expect(PersonalRecap.awardsWon(by: "carl", awards: awards, boards: boards, names: [:]).map(\.id) == ["streak"])
    }

    // MARK: Favorites

    @Test func topEmojiCountsTypedAndReactedEmojiOutsideNSFWChannels() {
        let favorites = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", "lol 😭😭"),
            message("2", by: "alice", "😭 again"),
            message("3", by: "bob", "nice", reactions: [ArchivedReaction(emoji: "🔥", emojiKey: "🔥", count: 1, userIDs: ["alice"])]),
            message("4", by: "alice", "🍆", in: "spicy"),
            message("5", by: "alice", "🍆", in: "spicy"),
            message("6", by: "alice", "🍆", in: "spicy"),
            message("7", by: "robo", "🤖🤖"),
        ]), excludingChannels: ["spicy"])
        #expect(favorites["alice"]?.emoji == "😭")
        #expect(favorites["alice"]?.emojiCount == 2)
        #expect(favorites["bob"]?.emoji == nil)
        #expect(favorites["robo"] == nil)
    }

    @Test func aCustomTopEmojiKeepsItsIDForTheImage() throws {
        let favorites = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", "<:wellyes:123456> ok"),
            message("2", by: "bob", "hi", reactions: [ArchivedReaction(emoji: ":wellyes:", emojiKey: "wellyes:123456", count: 1,
                                                                      userIDs: ["alice"])]),
            message("3", by: "bob", "<a:party:777> 😭"),
            message("4", by: "bob", "<a:party:777>"),
        ]), excludingChannels: [])
        let alice = try #require(favorites["alice"])
        #expect(alice.emoji == ":wellyes:")
        #expect(alice.emojiCount == 2)
        #expect(alice.customEmoji == CustomEmoji(entryID: "wellyes:123456"))
        let image = try #require(alice.customEmoji?.cdnImage)
        #expect(image.url.absoluteString == "https://cdn.discordapp.com/emojis/123456.png?size=128")
        #expect(image.fileName == "emoji-123456.png")
        #expect(favorites["bob"]?.customEmoji?.id == "777")
    }

    @Test func aUnicodeTopEmojiHasNoCustomImage() {
        let favorites = PersonalRecap.favorites(in: archive([message("1", by: "alice", "😭")]), excludingChannels: [])
        #expect(favorites["alice"]?.customEmoji == nil)
    }

    @Test func topGIFIsTheirMostPostedOutsideNSFWChannels() {
        let cat = "https://tenor.com/view/cat-dance-gif-111"
        let dog = "https://tenor.com/view/dog-spin-gif-222"
        let favorites = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", cat),
            message("2", by: "alice", "\(cat) again"),
            message("3", by: "alice", dog),
            message("4", by: "alice", dog, in: "spicy"),
            message("5", by: "alice", dog, in: "spicy"),
        ]), excludingChannels: ["spicy"])
        #expect(favorites["alice"]?.gif?.key == "tenor:111")
        #expect(favorites["alice"]?.gifCount == 2)
        #expect(favorites["alice"]?.gif?.sources.map(\.messageID) == ["1", "2"])
    }

    // MARK: Whole recaps

    func results(_ messages: [ArchivedMessage], omitted: Set<String> = []) -> ServerResults {
        ServerResults(archive: archive(messages), omitted: omitted, nsfwOverride: nil)
    }

    @Test func mostLikedMessageIsSkippedForHiddenPeople() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", "banger", reactions: [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 5, userIDs: nil)]),
        ]), rule: LikeRule())
        #expect(PersonalRecap.likedMessage(by: "alice", in: liked, hidden: [])?.id == "1")
        #expect(PersonalRecap.likedMessage(by: "alice", in: liked, hidden: ["alice"]) == nil)
        #expect(PersonalRecap.likedMessage(by: "bob", in: liked, hidden: []) == nil)
    }

    @Test func recapsGoToEveryoneWithSomethingToShowExceptOmittedPeopleAndBots() {
        let results = results([
            message("1", by: "alice", "hi 😭", reactions: [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 3, userIDs: nil)]),
            message("2", by: "bob", "yo"),
            message("3", by: "carl", "hey"),
            message("4", by: "robo", "beep"),
        ], omitted: ["carl"])
        // Dana never posted, so she has nothing to show.
        #expect(results.recapMembers.map(\.id) == ["alice", "bob"])
        #expect(results.recap(for: "carl") == nil)
        #expect(results.recap(for: "robo") == nil)
        #expect(results.recap(for: "dana") == nil)
    }

    @Test func aRecapGathersEverything() throws {
        let results = results([
            message("1", by: "alice", "best one 😭", reactions: [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 3, userIDs: nil)]),
            message("2", by: "alice", "again 😭"),
            message("3", by: "bob", "yo"),
        ])
        let recap = try #require(results.recap(for: "alice"))
        #expect(recap.name == "Alice")
        #expect(recap.serverName == "Test Server")
        #expect(recap.awards.contains { $0.id == "yapper" })
        #expect(recap.ranks.count <= PersonalRecap.rankLimit)
        #expect(recap.ranks.first { $0.boardID == "messages" }?.rank == 1)
        #expect(recap.likedMessage?.quote == "best one 😭")
        #expect(recap.likeCountLabel == "3 reactions")
        #expect(recap.favorites.emoji == "😭")
    }

    @Test func aHostHiddenAwardIsLeftOffTheRecap() throws {
        var results = results([message("1", by: "alice", "hi"), message("2", by: "alice", "yo"), message("3", by: "bob", "hey")])
        results.setAwardSettings(AwardSettings(overrides: ["yapper": .hide]))
        let recap = try #require(results.recap(for: "alice"))
        #expect(!recap.awards.contains { $0.id == "yapper" })
        #expect(!recap.ranks.contains { $0.boardID == "messages" })
    }
}
