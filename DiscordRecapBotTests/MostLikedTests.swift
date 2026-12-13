import Foundation
import Testing
@testable import DiscordRecapBot

/// Certified Banger: the single most-liked message, counted by the host's like rule.
struct MostLikedTests {

    let noon = Date(timeIntervalSince1970: 1_772_625_600)

    func reaction(_ emoji: String, _ count: Int, key: String? = nil, by people: [String]? = nil) -> ArchivedReaction {
        ArchivedReaction(emoji: emoji, emojiKey: key ?? emoji, count: count, userIDs: people)
    }

    func message(_ id: String, by author: String, _ content: String = "hello", in channel: String = "general",
                 minutesIn: Double = 0, reactions: [ArchivedReaction]) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: channel, authorID: author, timestamp: noon.addingTimeInterval(minutesIn * 60), content: content,
                        attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                        isEdited: false, isPinned: false, reactions: reactions)
    }

    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server", rangeStart: noon, rangeEnd: noon.addingTimeInterval(86400))
        for user in ["alice", "bob", "carl", "dana", "eve"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete),
                            ArchivedChannel(id: "spicy", name: "spicy", status: .complete, isNSFW: true)]
        archive.messages = messages
        return archive
    }

    func summary(_ messages: [LikedMessage]) -> [String] {
        messages.map { "\($0.id) \($0.likes)" }
    }

    // MARK: Counting likes

    @Test func allReactionsAddsUpEveryReaction() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 4), reaction("💀", 3)]),
            message("2", by: "bob", reactions: [reaction("👍", 5)]),
        ]), rule: LikeRule(mode: .allReactions))
        #expect(summary(liked.top(3)) == ["1 7", "2 5"])
    }

    @Test func uniquePeopleCountsEachReactorOnceLeavingOutTheAuthorAndBots() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 4, by: ["bob", "carl", "alice", "robo"]),
                                                  reaction("💀", 2, by: ["bob", "dana"])]),
            message("2", by: "bob", reactions: [reaction("👍", 2, by: ["alice", "carl"])]),
        ]), rule: LikeRule(mode: .uniquePeople))
        #expect(summary(liked.top(3)) == ["1 3", "2 2"])
    }

    @Test func uniquePeopleNeedsReactorData() {
        let withReactors = archive([message("1", by: "alice", reactions: [reaction("😂", 2, by: ["bob", "carl"])])])
        var withoutReactors = archive([message("1", by: "alice", reactions: [reaction("😂", 2)])])
        withoutReactors.includesReactors = false
        #expect(LikeRule.canCountPeople(in: withReactors))
        #expect(!LikeRule.canCountPeople(in: withoutReactors))
    }

    @Test func uniquePeopleFallsBackToAllReactionsWithoutReactorData() {
        var noReactors = archive([message("1", by: "alice", reactions: [reaction("😂", 4), reaction("💀", 3)])])
        noReactors.includesReactors = false
        let liked = MostLiked(archive: noReactors, rule: LikeRule(mode: .uniquePeople))
        #expect(liked.rule.mode == .allReactions)
        #expect(summary(liked.top(3)) == ["1 7"])
    }

    @Test func chosenEmojiCountsOnlyThoseEmoji() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 9), reaction("❤️", 1)]),
            // Discord sometimes sends a heart without the variation selector.
            message("2", by: "bob", reactions: [reaction("\u{2764}", 3), reaction(":pog:", 2, key: "pog:123")]),
        ]), rule: LikeRule(mode: .chosenEmoji, emoji: ["❤️", "pog:123"]))
        #expect(summary(liked.top(3)) == ["2 5", "1 1"])
    }

    @Test func defaultRuleIsAllReactionsWithCommonLikeEmojiReady() {
        let rule = LikeRule()
        #expect(rule.mode == .allReactions)
        #expect(rule.emoji == ["❤️", "👍", "🔥", "😂", "💯"])
    }

    @Test func countLabelsNameWhatWasCounted() {
        #expect(LikeRule(mode: .allReactions).countLabel(1) == "1 reaction")
        #expect(LikeRule(mode: .allReactions).countLabel(1204) == "1,204 reactions")
        #expect(LikeRule(mode: .uniquePeople).countLabel(3) == "3 people")
        #expect(LikeRule(mode: .uniquePeople).countLabel(1) == "1 person")
        #expect(LikeRule(mode: .chosenEmoji).countLabel(2) == "2 likes")
    }

    @Test func modesHaveShortTitles() {
        #expect(LikeRule.Mode.allCases.map(\.title) == ["All reactions", "People who reacted", "Like emoji"])
    }

    @Test func reactionOptionsAreTheServersReactionsMostUsedFirst() {
        let options = LikeRule.reactionOptions(in: archive([
            message("1", by: "alice", reactions: [reaction("😂", 4), reaction(":pog:", 6, key: "pog:123")]),
            message("2", by: "bob", reactions: [reaction("😂", 3)]),
        ]))
        #expect(options.map(\.key) == ["😂", "pog:123"])
        #expect(options.map(\.emoji) == ["😂", ":pog:"])
        #expect(options.map(\.count) == [7, 6])
    }

    // MARK: Ranking

    @Test func tiesGoToTheEarlierMessage() {
        let liked = MostLiked(archive: archive([
            message("2", by: "bob", minutesIn: 5, reactions: [reaction("😂", 3)]),
            message("1", by: "alice", minutesIn: 1, reactions: [reaction("😂", 3)]),
        ]), rule: LikeRule())
        #expect(summary(liked.top(3)) == ["1 3", "2 3"])
    }

    @Test func botsMessagesAndUnlikedMessagesDontRank() {
        let liked = MostLiked(archive: archive([
            message("1", by: "robo", reactions: [reaction("😂", 50)]),
            message("2", by: "alice", reactions: []),
            message("3", by: "bob", reactions: [reaction("😂", 1)]),
        ]), rule: LikeRule())
        #expect(summary(liked.top(3)) == ["3 1"])
    }

    @Test func leftOutChannelsDontCount() {
        let messages = [
            message("1", by: "alice", in: "spicy", reactions: [reaction("🥵", 40)]),
            message("2", by: "bob", reactions: [reaction("😂", 2)]),
        ]
        let liked = MostLiked(archive: archive(messages), rule: LikeRule(), excludedChannels: ["spicy"])
        #expect(summary(liked.top(3)) == ["2 2"])
    }

    @Test func hiddenPeopleAreSkipped() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 9)]),
            message("2", by: "bob", reactions: [reaction("😂", 5)]),
            message("3", by: "carl", reactions: [reaction("😂", 3)]),
        ]), rule: LikeRule())
        #expect(summary(liked.top(3, hiding: ["alice"])) == ["2 5", "3 3"])
    }

    @Test func topReactionIsTheBiggestCountedOne() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 9), reaction("❤️", 2), reaction("👍", 4)]),
        ]), rule: LikeRule(mode: .chosenEmoji, emoji: ["❤️", "👍"]))
        #expect(liked.top(1).first?.topReaction == "👍")
        let all = MostLiked(archive: archive([message("1", by: "alice", reactions: [reaction("😂", 9), reaction("👍", 4)])]),
                            rule: LikeRule())
        #expect(all.top(1).first?.topReaction == "😂")
    }

    @Test func carriesAuthorNameAndQuote() throws {
        let liked = MostLiked(archive: archive([message("1", by: "alice", "best take ever", reactions: [reaction("😂", 2)])]),
                              rule: LikeRule())
        let top = try #require(liked.top(1).first)
        #expect(top.authorID == "alice")
        #expect(top.authorName == "Alice")
        #expect(top.quote == "best take ever")
    }

    // MARK: Per person

    @Test func mostLikedMessageByAPerson() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", reactions: [reaction("😂", 9)]),
            message("2", by: "bob", reactions: [reaction("😂", 2)]),
            message("3", by: "bob", reactions: [reaction("😂", 6)]),
        ]), rule: LikeRule())
        #expect(liked.mostLikedMessage(by: "bob")?.id == "3")
        #expect(liked.mostLikedMessage(by: "carl") == nil)
        #expect(MostLiked().mostLikedMessage(by: "bob") == nil)
    }

    // MARK: Quotes

    @Test func quotesSpellOutMentionsChannelsAndCustomEmoji() {
        var server = archive([])
        server.roles = [ArchivedRole(id: "r1", name: "Gamers", color: 0, position: 1)]
        let quote = LikedMessage.quote("hey <@bob> and <@!carl>, see <#general> <:pog:123> <a:dance:456> <@&r1> <@999>",
                                       in: server)
        #expect(quote == "hey @Bob and @Carl, see #general :pog: :dance: @Gamers @someone")
    }

    @Test func quotesForMessagesWithoutText() {
        var image = message("1", by: "alice", "", reactions: [])
        image.attachmentCount = 1
        #expect(LikedMessage.quote(for: image, in: archive([])) == "🖼️ An image")
        var sticker = message("2", by: "alice", "", reactions: [])
        sticker.stickerCount = 1
        #expect(LikedMessage.quote(for: sticker, in: archive([])) == "🏷️ A sticker")
        var link = message("3", by: "alice", "   ", reactions: [])
        link.embeds = [ArchivedEmbed(type: "gifv", url: "https://tenor.com/x")]
        #expect(LikedMessage.quote(for: link, in: archive([])) == "🖼️ An image")
    }

    // MARK: The award's board

    @Test func boardRanksMessagesWithTheirAuthors() throws {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", "first", reactions: [reaction("😂", 9)]),
            message("2", by: "bob", "second", reactions: [reaction("😂", 6)]),
            message("3", by: "alice", "third", reactions: [reaction("😂", 4)]),
        ]), rule: LikeRule())
        let board = liked.board
        #expect(board.id == MostLiked.boardID)
        #expect(board.entries.map(\.id) == ["1", "2", "3"])
        #expect(board.entries.map(\.label) == ["Alice", "Bob", "Alice"])
        #expect(board.entries.map(\.people) == [["alice"], ["bob"], ["alice"]])
        #expect(board.entries.map(\.value) == [9, 6, 4])
        #expect(board.entries.map(\.detail) == ["first", "second", "third"])
    }

    /// Two of one person's messages tied for the top is still one win for them, with their earlier message.
    @Test func boardKeepsOnePersonsEarliestMessageInATopTie() {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", minutesIn: 1, reactions: [reaction("😂", 9)]),
            message("2", by: "alice", minutesIn: 2, reactions: [reaction("😂", 9)]),
            message("3", by: "bob", minutesIn: 3, reactions: [reaction("😂", 9)]),
            message("4", by: "bob", minutesIn: 4, reactions: [reaction("😂", 5)]),
        ]), rule: LikeRule())
        #expect(liked.board.entries.map(\.id) == ["1", "3", "4"])
    }

    @Test func awardIsACrowdFavorite() throws {
        let award = try #require(Award.all.first { $0.id == "most_liked" })
        #expect(award.boardID == MostLiked.boardID)
        #expect(award.goesTo == "Most-liked single message")
        #expect(award.column == .crowdFavorites)
    }

    // MARK: On the show

    func show(hidden: Set<String> = []) -> AwardShow {
        let liked = MostLiked(archive: archive([
            message("1", by: "alice", "the winner", reactions: [reaction("🔥", 9)]),
            message("2", by: "alice", "also alice", reactions: [reaction("😂", 7)]),
            message("3", by: "bob", "bob's best", reactions: [reaction("😂", 6)]),
            message("4", by: "carl", "carl's", reactions: [reaction("😂", 5)]),
        ]), rule: LikeRule())
        return AwardShow(boards: [liked.board.omitting(hidden)], afterHoursBoards: [], users: archive([]).users, hidden: hidden,
                         hostID: "", mostLiked: liked)
    }

    @Test func runnersUpAreTheNextTwoMessagesEvenByTheWinner() throws {
        let show = show()
        let tile = try #require(show.tile("most_liked"))
        #expect(tile.winners.map(\.id) == ["1"])
        #expect(show.runnersUp(for: "most_liked").map(\.id) == ["2", "3"])
    }

    @Test func revealFindsTheQuotedMessage() throws {
        let show = show()
        let tile = try #require(show.tile("most_liked"))
        let winner = try #require(tile.winners.first)
        let message = try #require(show.likedMessage(for: winner, on: tile))
        #expect(message.quote == "the winner")
        #expect(message.topReaction == "🔥")
        #expect(show.likeCountLabel(9) == "9 reactions")
        let yapper = AwardShow(boards: [], afterHoursBoards: [], users: [:], hidden: [], hostID: "")
        #expect(yapper.likedMessage(for: winner, on: tile) == nil)
    }

    @Test func hiddenPeoplesMessagesLeaveTheShow() throws {
        let show = show(hidden: ["alice"])
        let tile = try #require(show.tile("most_liked"))
        #expect(tile.winners.map(\.id) == ["3"])
        #expect(show.runnersUp(for: "most_liked").map(\.id) == ["4"])
    }

    // MARK: Saving the rule

    @Test func ruleIsSavedPerServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.likeRule(guildID: "g1") == LikeRule())
        let picked = LikeRule(mode: .chosenEmoji, emoji: ["🔥", "pog:123"])
        try store.saveLikeRule(picked, guildID: "g1")
        #expect(store.likeRule(guildID: "g1") == picked)
        #expect(store.likeRule(guildID: "g2") == LikeRule())
    }

    @Test func ruleMissingKeysFallBackToDefaults() throws {
        let rule = try JSONDecoder().decode(LikeRule.self, from: Data(#"{"mode":"uniquePeople"}"#.utf8))
        #expect(rule == LikeRule(mode: .uniquePeople))
    }
}
