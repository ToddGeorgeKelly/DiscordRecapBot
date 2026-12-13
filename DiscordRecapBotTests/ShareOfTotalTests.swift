import Foundation
import Testing
@testable import DiscordRecapBot

/// "17% of all messages, out of 12,519": the winner's slice of a server-wide total.
struct ShareOfTotalTests {

    let stats = RecapStatsTests()

    func board(_ id: String, _ values: [(String, Double)], category: Leaderboard.Category = .activity) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: category,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) })
    }

    // MARK: Text

    @Test func theShareIsAWholePercentWithThePhraseAndTheTotalUnderIt() throws {
        let shares = ShareOfTotal(boards: [board("messages", [("alice", 2128), ("bob", 10391)])])
        let share = try #require(shares.share(value: 2128, boardID: "messages"))
        #expect(share.percentText == "17% of all messages")
        #expect(share.outOfText == "out of 12,519")
    }

    @Test func aTinyShareSaysLessThanOnePercentAndAWholeShareIsAHundred() throws {
        let shares = ShareOfTotal(boards: [board("messages", [("alice", 1), ("bob", 999)]), board("gifs", [("alice", 4)])])
        #expect(try #require(shares.share(value: 1, boardID: "messages")).percentText == "<1% of all messages")
        #expect(try #require(shares.share(value: 4, boardID: "gifs")).percentText == "100% of all GIFs")
    }

    @Test func halvesRoundUp() throws {
        let shares = ShareOfTotal(boards: [board("links", [("alice", 1), ("bob", 7)])])
        #expect(try #require(shares.share(value: 1, boardID: "links")).percentText == "13% of all links") // 12.5%
    }

    // MARK: Which boards

    @Test func boardsThatArentASliceOfATotalHaveNoShare() {
        let shares = ShareOfTotal(boards: [
            board("averageLength", [("alice", 40), ("bob", 3)]),
            board("streak", [("alice", 9)]),
            board("channelsPosted", [("alice", 4)]),
            board("bestDay", [("alice", 50)]),
            board("messagesTenPlus", [("alice", 50)]),
            board("monologues", [("alice", 5)]),
            board("trendsetters", [("alice", 5)]),
            board("duos", [("alice", 5)], category: .pairs),
            board("activeDays", [("alice", 5)]),
            board("nsfwShare", [("alice", 50)]),
        ])
        for id in ["averageLength", "streak", "channelsPosted", "bestDay", "messagesTenPlus", "monologues", "trendsetters", "duos",
                   "activeDays", "nsfwShare", "unknownBoard"] {
            #expect(shares.share(value: 5, boardID: id) == nil, "\(id) has no share")
        }
    }

    @Test func everyShareBoardHasAPhrase() {
        let ids = ["messages", "nightOwl", "earlyBird", "workHours", "weekend", "reactionsReceived", "images", "gifs", "links",
                   "allCaps", "questions", "laughs", "emojis", "pins", "repliesReceived", "mentionsGiven", "mentionsReceived",
                   "chatKills", "chatRevivals", "nsfwMessages", "nsfwImages", "nsfwReactionsReceived", "nsfwAfterDark",
                   "nsfwReactionsGiven", "nsfwEggplant", "nsfwPeach", "nsfwSplash", "words", "attachments", "repliesSent",
                   "stickers", "exclamations", "oneWord", "edits", "reactionsGiven", "selfReacts", "haikus", "pangrams",
                   "palindromes", "keyboardSmashes", "nice", "wishes", "selfReplies"]
        for id in ids {
            #expect(ShareOfTotal.phrase(for: id)?.hasPrefix("of all ") == true, "\(id) has a phrase")
        }
        #expect(ShareOfTotal.phrase(for: "nsfwEggplant") == "of all 🍆")
        #expect(ShareOfTotal.phrase(for: "mentionsGiven") == ShareOfTotal.phrase(for: "mentionsReceived"))
    }

    @Test func noValueOrNoTotalMeansNoShare() {
        let shares = ShareOfTotal(boards: [board("messages", [("alice", 0)]), board("gifs", [("alice", 3)])])
        #expect(shares.share(value: 0, boardID: "messages") == nil)
        #expect(shares.share(value: 0, boardID: "gifs") == nil)
    }

    @Test func customAwardsCountingMessagesOrEmojiHaveASharePhrase() {
        let bro = CustomAward(id: "custom-bro", name: "Bro", rule: .mostWords, words: "bro")
        let two = CustomAward(id: "custom-two", name: "Two", rule: .mostWords, words: "bro, dude")
        let many = CustomAward(id: "custom-many", name: "Many", rule: .mostWords, words: "bro, dude, man")
        let fire = CustomAward(id: "custom-fire", name: "Fire", rule: .emoji, ruleEmoji: "🔥")
        let memes = CustomAward(id: "custom-memes", name: "Memes", rule: .channel, channelID: "c1", channelName: "memes")
        let least = CustomAward(id: "custom-least", name: "Clean", rule: .leastWords, words: "damn")
        #expect(ShareOfTotal.phrase(for: bro) == "of all messages saying bro")
        #expect(ShareOfTotal.phrase(for: two) == "of all messages saying bro or dude")
        #expect(ShareOfTotal.phrase(for: many) == "of all matching messages")
        #expect(ShareOfTotal.phrase(for: fire) == "of all 🔥")
        #expect(ShareOfTotal.phrase(for: memes) == "of all messages in #memes")
        #expect(ShareOfTotal.phrase(for: least) == nil)

        let shares = ShareOfTotal(boards: [board("custom-fire", [("alice", 3), ("bob", 1)]), board("custom-least", [("alice", 3)])],
                                  customAwards: [fire, least])
        #expect(shares.share(value: 3, boardID: "custom-fire")?.percentText == "75% of all 🔥")
        #expect(shares.share(value: 3, boardID: "custom-least") == nil)
    }

    // MARK: Rare awards

    @Test func rareAwardsShowTheirShareAlwaysByDefault() {
        let shares = ShareOfTotal(boards: [board("pangrams", [("alice", 1), ("bob", 1)])])
        #expect(shares.share(value: 1, boardID: "pangrams")?.percentText == "50% of all pangrams")
    }

    @Test func rareAwardsCanShowTheirShareOnlyWhenTheTotalIsBigEnough() {
        var shares = ShareOfTotal(boards: [board("pangrams", [("alice", 6), ("bob", 3)]), board("haikus", [("alice", 10)]),
                                           board("messages", [("alice", 2)])])
        shares.rareRule = ShareOfTotal.RareRule(mode: .atLeast, minimum: 10)
        #expect(shares.share(value: 6, boardID: "pangrams") == nil, "9 pangrams is under 10")
        #expect(shares.share(value: 10, boardID: "haikus") != nil, "10 haikus is enough")
        #expect(shares.share(value: 2, boardID: "messages") != nil, "the rule only touches rare awards")
    }

    @Test func rareAwardsCanNeverShowTheirShare() {
        var shares = ShareOfTotal(boards: [board("haikus", [("alice", 100)]), board("messages", [("alice", 2)])])
        shares.rareRule = ShareOfTotal.RareRule(mode: .never)
        #expect(shares.share(value: 100, boardID: "haikus") == nil)
        #expect(shares.share(value: 2, boardID: "messages") != nil)
        for id in ["haikus", "pangrams", "palindromes", "keyboardSmashes", "nice", "wishes", "selfReplies"] {
            #expect(ShareOfTotal.rareBoardIDs.contains(id))
        }
    }

    @Test func theRareRuleIsSavedPerServerAndAlwaysIsTheDefault() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.rareShareRule(guildID: "g1") == ShareOfTotal.RareRule())
        #expect(ShareOfTotal.RareRule() == ShareOfTotal.RareRule(mode: .always, minimum: 10))
        try store.saveRareShareRule(ShareOfTotal.RareRule(mode: .atLeast, minimum: 25), guildID: "g1")
        #expect(store.rareShareRule(guildID: "g1") == ShareOfTotal.RareRule(mode: .atLeast, minimum: 25))
        #expect(store.rareShareRule(guildID: "g2") == ShareOfTotal.RareRule())
        try store.saveRareShareRule(ShareOfTotal.RareRule(mode: .never, minimum: 25), guildID: "g1")
        #expect(store.rareShareRule(guildID: "g1") == ShareOfTotal.RareRule(mode: .never, minimum: 25))
        try store.saveRareShareRule(ShareOfTotal.RareRule(), guildID: "g1")
        #expect(store.rareShareRule(guildID: "g1") == ShareOfTotal.RareRule())
    }

    // MARK: A server's totals

    @Test func totalsCountHiddenPeopleButNeverBots() throws {
        var server = stats.archive([
            stats.message("1", by: "alice"), stats.message("2", by: "bob"), stats.message("3", by: "carl"),
            stats.message("4", by: "carl"), stats.message("5", by: "robot"),
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)
        let results = ServerResults(archive: server, omitted: ["carl"], nsfwOverride: nil)
        let share = try #require(results.shares().share(value: 1, boardID: "messages"))
        #expect(share.outOfText == "out of 4")
        #expect(share.percentText == "25% of all messages")
    }

    @Test func theShowGivesEachPersonRowItsShare() throws {
        let server = stats.archive([stats.message("1", by: "alice"), stats.message("2", by: "alice"), stats.message("3", by: "alice"),
                                    stats.message("4", by: "bob")])
        let show = ServerResults(archive: server, omitted: [], nsfwOverride: nil).makeShow(hostID: "")
        let tile = try #require(show.tile("yapper"))
        let winner = try #require(tile.winners.first)
        #expect(show.share(for: winner, on: tile)?.percentText == "75% of all messages")
        let runnerUp = try #require(show.runnersUp(for: "yapper").first)
        #expect(show.share(for: runnerUp, on: tile)?.percentText == "25% of all messages")
    }

    @Test func theShowFollowsTheRareRule() throws {
        let server = stats.archive([stats.message("1", by: "alice", "replying", replyTo: "alice"), stats.message("2", by: "bob")])
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        let always = results.makeShow(hostID: "")
        let never = results.makeShow(hostID: "", rareShares: ShareOfTotal.RareRule(mode: .never))
        let tile = try #require(always.tile("talking_to_myself"))
        let winner = try #require(tile.winners.first)
        #expect(always.share(for: winner, on: tile)?.percentText == "100% of all self-replies")
        #expect(never.share(for: winner, on: tile) == nil)
    }

    @Test func theHostCanChangeTheRareRuleDuringTheShow() throws {
        let server = stats.archive([stats.message("1", by: "alice", "replying", replyTo: "alice"), stats.message("2", by: "bob")])
        var session = ShowSession(show: ServerResults(archive: server, omitted: [], nsfwOverride: nil).makeShow(hostID: ""), haikus: [])
        let tile = try #require(session.show.tile("talking_to_myself"))
        let winner = try #require(tile.winners.first)
        session.setRareShares(ShareOfTotal.RareRule(mode: .never))
        #expect(session.show.share(for: winner, on: tile) == nil)
        session.setRareShares(ShareOfTotal.RareRule())
        #expect(session.show.share(for: winner, on: tile) != nil)
    }

    @Test func recapRanksCarryTheirShareAndFollowTheRareRule() throws {
        let server = stats.archive([
            stats.message("1", by: "alice", "replying", replyTo: "alice"), stats.message("2", by: "alice"), stats.message("3", by: "bob"),
            stats.message("4", by: "bob"), stats.message("5", by: "bob"),
        ])
        let results = ServerResults(archive: server, omitted: [], nsfwOverride: nil)
        let recap = try #require(results.recap(for: "alice"))
        #expect(recap.ranks.first { $0.boardID == "messages" }?.share?.percentText == "40% of all messages")
        #expect(recap.ranks.first { $0.boardID == "selfReplies" }?.share?.percentText == "100% of all self-replies")
        #expect(recap.ranks.first { $0.boardID == "longestMessage" }?.share == nil)
        let strict = try #require(results.recap(for: "alice", rareShares: ShareOfTotal.RareRule(mode: .atLeast, minimum: 10)))
        #expect(strict.ranks.first { $0.boardID == "selfReplies" }?.share == nil)
        #expect(strict.ranks.first { $0.boardID == "messages" }?.share != nil)
    }
}
