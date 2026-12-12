import Foundation
import Testing
@testable import DiscordRecapBot

/// The host's own awards (words, emoji, channel rules) and renamed built-ins.
struct CustomAwardTests {

    let stats = RecapStatsTests()

    func custom(_ rule: CustomAward.Rule, words: String = "", emoji: String = "", channel: String = "",
                id: String = "custom-test") -> CustomAward {
        CustomAward(id: id, emoji: "🏆", name: "Test", goesTo: "", rule: rule, words: words, ruleEmoji: emoji,
                    channelID: channel, channelName: channel)
    }

    func board(for award: CustomAward, _ archive: ServerArchive) -> Leaderboard {
        stats.board(award.id, CustomAwardStats.boards(for: archive, awards: [award]))
    }

    func values(_ board: Leaderboard) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: board.entries.map { ($0.id, $0.value) })
    }

    func reaction(_ emoji: String, by users: [String]?) -> ArchivedReaction {
        ArchivedReaction(emoji: emoji, emojiKey: emoji, count: users?.count ?? 1, userIDs: users)
    }

    // MARK: Word matching

    @Test func wordsMatchWholeWordsIgnoringCase() {
        let words = CustomAwardStats.phrases(from: "bro")
        #expect(CustomAwardStats.contains(words, in: "Bro!"))
        #expect(CustomAwardStats.contains(words, in: "ok BRO, sure"))
        #expect(!CustomAwardStats.contains(words, in: "my brother"))
        #expect(!CustomAwardStats.contains(words, in: "brb"))
    }

    @Test func multiWordEntriesMatchAsAPhrase() {
        let words = CustomAwardStats.phrases(from: "no cap, fr")
        #expect(CustomAwardStats.contains(words, in: "No cap that was wild"))
        #expect(CustomAwardStats.contains(words, in: "fr fr"))
        #expect(!CustomAwardStats.contains(words, in: "cap no"))
        #expect(!CustomAwardStats.contains(words, in: "no hat cap"))
    }

    @Test func blankAndSymbolOnlyEntriesAreIgnored() {
        #expect(CustomAwardStats.phrases(from: " , bro ,, !!! ,") == [["bro"]])
        #expect(CustomAwardStats.phrases(from: "").isEmpty)
    }

    @Test func customEmojiNamesInTextDontCountAsWords() {
        let words = CustomAwardStats.phrases(from: "bro")
        #expect(!CustomAwardStats.contains(words, in: "<:bro:123456>"))
    }

    @Test func mostWordsCountsEachMessageOnce() {
        let award = custom(.mostWords, words: "bro, dude")
        let archive = stats.archive([
            stats.message("1", by: "alice", "bro dude bro"),
            stats.message("2", by: "alice", "Dude."),
            stats.message("3", by: "bob", "brother"),
            stats.message("4", by: "bob", "bro"),
        ])
        let board = board(for: award, archive)
        #expect(values(board) == ["alice": 2, "bob": 1, "carl": 0])
        #expect(board.category == .houseRules)
        #expect(award.award.winner(in: [board])?.id == "alice")
    }

    // MARK: Least share, zero allowed

    @Test func leastWordsRanksShareAmongPeopleWithTenMessagesAndZeroCanWin() {
        let award = custom(.leastWords, words: "damn")
        var messages: [ArchivedMessage] = []
        for index in 0..<10 { messages.append(stats.message("a\(index)", by: "alice", index < 5 ? "damn" : "ok")) }
        for index in 0..<20 { messages.append(stats.message("b\(index)", by: "bob", index < 1 ? "DAMN it" : "fine")) }
        for index in 0..<10 { messages.append(stats.message("c\(index)", by: "carl", "golly")) }
        messages.append(stats.message("d", by: "dana", "nice"))  // too few messages
        let archive = stats.archive(messages, users: ["alice", "bob", "carl", "dana"])

        let board = board(for: award, archive)
        #expect(values(board) == ["alice": 50, "bob": 5, "carl": 0])
        #expect(award.award.pick == .leastAllowingZero)
        #expect(award.award.winner(in: [board])?.id == "carl")
    }

    @Test func leastAllowingZeroCountsEveryEligiblePersonForTheFilter() {
        let award = custom(.leastWords, words: "damn").award
        let board = Leaderboard(id: award.boardID, title: "", blurb: "", category: .houseRules, entries: [
            .init(id: "a", label: "A", value: 0), .init(id: "b", label: "B", value: 0),
        ])
        #expect(AwardFilter.peopleCount(for: award, in: [board]) == 2)
        #expect(AwardFilter.visibility(for: award, boards: [board], settings: AwardSettings(minimumPeople: 2)) == .shown)
        let empty = Leaderboard(id: award.boardID, title: "", blurb: "", category: .houseRules, entries: [])
        #expect(AwardFilter.visibility(for: award, boards: [empty], settings: AwardSettings()) == .cutNoData)
    }

    @Test func builtInLeastStillSkipsZeros() {
        let ghost = Award.all.first { $0.id == "ghost" }!
        let board = Leaderboard(id: "messagesTenPlus", title: "", blurb: "", category: .activity, entries: [
            .init(id: "a", label: "A", value: 20), .init(id: "b", label: "B", value: 0),
        ])
        #expect(ghost.winner(in: [board])?.id == "a")
        #expect(AwardFilter.peopleCount(for: ghost, in: [board]) == 1)
    }

    // MARK: Emoji

    @Test func emojiCountsTypedAndReactedUnicode() {
        let award = custom(.emoji, emoji: "🔥")
        let archive = stats.archive([
            stats.message("1", by: "alice", "🔥🔥 so good 🔥", reactions: [reaction("🔥", by: ["bob", "carl"])]),
            stats.message("2", by: "bob", "nice 😂", reactions: [reaction("🔥", by: ["bob"]), reaction("😂", by: ["alice"])]),
        ])
        #expect(values(board(for: award, archive)) == ["alice": 3, "bob": 2, "carl": 1])
    }

    @Test func emojiIgnoresVariationSelectorsAndSkinTones() {
        let award = custom(.emoji, emoji: "👍")
        let archive = stats.archive([
            stats.message("1", by: "alice", "👍🏽 and 👍", reactions: [reaction("👍🏻", by: ["bob"])]),
            stats.message("2", by: "carl", "❤️"),
        ])
        #expect(values(board(for: award, archive)) == ["alice": 2, "bob": 1, "carl": 0])
        let heart = custom(.emoji, emoji: "❤")
        #expect(values(board(for: heart, archive))["carl"] == 1)
    }

    @Test func emojiMatchesCustomServerEmojiByName() {
        let archive = stats.archive([
            stats.message("1", by: "alice", "lol <:pog:111> <a:pog:222> <:pogger:333>",
                          reactions: [ArchivedReaction(emoji: ":pog:", emojiKey: "pog:111", count: 1, userIDs: ["carl"])]),
        ])
        for typed in [":pog:", "<:pog:111>", "pog"] {
            #expect(values(board(for: custom(.emoji, emoji: typed), archive)) == ["alice": 2, "bob": 0, "carl": 1], "\(typed)")
        }
    }

    @Test func emojiWithoutReactorDataCountsTypedOnly() {
        let archive = stats.archive([stats.message("1", by: "alice", "🔥", reactions: [reaction("🔥", by: nil)])])
        #expect(values(board(for: custom(.emoji, emoji: "🔥"), archive))["alice"] == 1)
    }

    // MARK: Channel

    @Test func channelCountsMessagesInThatChannelOnly() {
        var archive = stats.archive([
            stats.message("1", by: "alice", channel: "memes"),
            stats.message("2", by: "alice", channel: "memes"),
            stats.message("3", by: "bob", channel: "general"),
            stats.message("4", by: "bob", channel: "memes"),
        ])
        archive.channels.append(ArchivedChannel(id: "memes", name: "memes", status: .complete))
        #expect(values(board(for: custom(.channel, channel: "memes"), archive)) == ["alice": 2, "bob": 1, "carl": 0])
    }

    @Test func botsAreLeftOff() {
        var archive = stats.archive([stats.message("1", by: "robo", "bro"), stats.message("2", by: "alice", "bro")])
        archive.users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        #expect(values(board(for: custom(.mostWords, words: "bro"), archive)) == ["alice": 1, "bob": 0, "carl": 0])
    }

    @Test func awardsWithNothingToCountGetAnEmptyBoard() {
        let archive = stats.archive([stats.message("1", by: "alice", "bro")])
        for award in [custom(.mostWords, words: " , "), custom(.emoji), custom(.channel)] {
            #expect(board(for: award, archive).entries.isEmpty)
        }
    }

    // MARK: The award itself

    @Test func customAwardsAreStableIDsDistinctFromBuiltIns() {
        let one = CustomAward(), two = CustomAward()
        #expect(one.id.hasPrefix("custom-"))
        #expect(one.id != two.id)
        let builtInIDs = Set((Award.all + Award.afterHours).flatMap { [$0.id, $0.boardID] })
        #expect(!builtInIDs.contains(one.id))
        #expect(one.award.id == one.id && one.award.boardID == one.id)
    }

    @Test func blankDescriptionFallsBackToTheRule() {
        #expect(custom(.mostWords, words: "bro, no cap").award.goesTo == "Most messages saying bro, no cap")
        #expect(custom(.leastWords, words: "damn").award.goesTo == "Lowest share of messages saying damn (10+ messages)")
        #expect(custom(.emoji, emoji: "🔥").award.goesTo == "Most 🔥 typed or reacted")
        #expect(custom(.channel, channel: "memes").award.goesTo == "Most messages in #memes")
        var described = custom(.emoji, emoji: "🔥")
        described.goesTo = "Hottest takes"
        #expect(described.award.goesTo == "Hottest takes")
    }

    @Test func anAwardIsCompleteOnceItHasANameAndWhatItCounts() {
        #expect(custom(.mostWords, words: "bro").isComplete)
        #expect(!custom(.mostWords, words: " , ").isComplete)
        #expect(!custom(.emoji).isComplete)
        #expect(!custom(.channel).isComplete)
        var unnamed = custom(.emoji, emoji: "🔥")
        unnamed.name = "  "
        #expect(!unnamed.isComplete)
    }

    @Test func customAwardsGoInTheHouseRulesColumnBeforeAfterHours() {
        #expect(CustomAward().award.column == .houseRules)
        #expect(Array(Award.Column.allCases.suffix(2)) == [.houseRules, .afterHours])
        let settings = CustomAwardSettings(awards: [custom(.emoji, emoji: "🔥", id: "custom-b"), custom(.channel, channel: "x", id: "custom-a")])
        #expect(Award.Column.houseRules.awards(from: settings.mainAwards).map(\.id) == ["custom-b", "custom-a"])
        #expect(Award.Column.pairs.awards(from: settings.mainAwards).map(\.id) == ["duo", "jinx"])
    }

    @Test func savingAnAwardReplacesItByIDOrAddsItAtTheEnd() {
        var settings = CustomAwardSettings(awards: [custom(.emoji, emoji: "🔥", id: "custom-a"), custom(.channel, channel: "x", id: "custom-b")])
        var edited = custom(.emoji, emoji: "💀", id: "custom-a")
        edited.name = "Dead"
        settings.save(edited)
        settings.save(custom(.mostWords, words: "bro", id: "custom-c"))
        #expect(settings.awards.map(\.id) == ["custom-a", "custom-b", "custom-c"])
        #expect(settings.awards[0].name == "Dead")
        settings.delete("custom-b")
        #expect(settings.awards.map(\.id) == ["custom-a", "custom-c"])
    }

    // MARK: Renaming built-ins

    @Test func renamesOverlayBuiltInsAndBlankFieldsKeepTheDefault() {
        let settings = CustomAwardSettings(renames: ["yapper": Award.Rename(emoji: "📣", name: "Loudest", goesTo: ""),
                                                     "thirstiest": Award.Rename(name: "Parched")])
        let yapper = settings.mainAwards.first { $0.id == "yapper" }!
        #expect(yapper.emoji == "📣" && yapper.name == "Loudest" && yapper.goesTo == "Most messages sent")
        #expect(yapper.boardID == "messages")
        #expect(settings.afterHoursAwards.first { $0.id == "thirstiest" }?.name == "Parched")
        #expect(settings.mainAwards.first { $0.id == "novelist" }?.name == "The Novelist")
    }

    @Test func settingARenameToTheDefaultsResetsIt() {
        var settings = CustomAwardSettings()
        settings.setRename(Award.Rename(name: "Loudest"), for: "yapper")
        #expect(settings.renames["yapper"]?.name == "Loudest")
        settings.setRename(Award.Rename(emoji: " ", name: "", goesTo: ""), for: "yapper")
        #expect(settings.renames["yapper"] == nil)
    }

    // MARK: Saving

    @Test func savesPerServerWithoutListingAsAServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))
        #expect(store.customAwards(guildID: "g1") == CustomAwardSettings())

        let settings = CustomAwardSettings(awards: [custom(.mostWords, words: "bro")], renames: ["yapper": Award.Rename(name: "Loud")])
        try store.saveCustomAwards(settings, guildID: "g1")

        #expect(store.customAwards(guildID: "g1") == settings)
        #expect(store.customAwards(guildID: "g2") == CustomAwardSettings())
        #expect(store.savedServers().map(\.guildID) == ["g1"])
        #expect(FileManager.default.fileExists(atPath: store.directory.appending(path: "g1-custom-awards.json").path))
    }

    @Test func decodingToleratesMissingFieldsAndSkipsBrokenAwards() throws {
        let json = #"""
        {"awards": [
            {"id": "custom-1", "name": "Bro Award", "rule": "mostWords", "words": "bro"},
            {"id": "custom-2", "name": "Mystery", "rule": "someFutureRule"},
            {"name": "No ID"}
        ]}
        """#
        let settings = try JSONDecoder().decode(CustomAwardSettings.self, from: Data(json.utf8))
        #expect(settings.awards.map(\.id) == ["custom-1"])
        #expect(settings.awards[0].emoji == "🏆")
        #expect(settings.awards[0].goesTo == "")
        #expect(settings.renames.isEmpty)
        #expect(try JSONDecoder().decode(CustomAwardSettings.self, from: Data("{}".utf8)) == CustomAwardSettings())
    }

    // MARK: Flowing through results and the show

    @Test func resultsIncludeCustomBoardsRenamesAndHonorOmittedPeople() {
        let award = custom(.mostWords, words: "bro")
        let archive = stats.archive([stats.message("1", by: "alice", "bro"), stats.message("2", by: "bob", "bro bro")])
        var results = ServerResults(archive: archive, omitted: ["alice"], nsfwOverride: nil,
                                    customAwards: CustomAwardSettings(awards: [award], renames: ["yapper": Award.Rename(name: "Loud")]))

        let board = stats.board(award.id, results.boards)
        #expect(board.entries.map(\.id).sorted() == ["bob", "carl"])
        #expect(results.awards.contains { $0.id == award.id })
        #expect(results.awards.first { $0.id == "yapper" }?.name == "Loud")
        #expect(results.shownAwards(results.awards).contains { $0.id == award.id })

        results.setCustomAwards(CustomAwardSettings())
        #expect(!results.boards.contains { $0.id == award.id })
        #expect(!results.awards.contains { $0.id == award.id })
    }

    @Test func loadingBuildsCustomAwardsFromTheSavedFile() async throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(stats.archive([stats.message("1", by: "alice", "bro")]))
        let award = custom(.mostWords, words: "bro")
        let built = await ServerResults.build(stats.archive([stats.message("1", by: "alice", "bro")]), store: store)
        #expect(!built.boards.contains { $0.id == award.id })

        try store.saveCustomAwards(CustomAwardSettings(awards: [award]), guildID: "g")
        let caughtUp = built.catchingUp(with: store)
        #expect(stats.board(award.id, caughtUp.boards).entries.first?.id == "alice")
        let loaded = try #require(try await ServerResults.load(guildID: "g", from: store))
        #expect(loaded.customAwards.awards == [award])
        #expect(stats.board(award.id, loaded.boards).entries.first?.id == "alice")
    }

    @Test func theShowPutsCustomAwardsInHouseRulesAndUsesRenamedBuiltIns() {
        let award = custom(.mostWords, words: "bro")
        let settings = CustomAwardSettings(awards: [award], renames: ["yapper": Award.Rename(emoji: "📣", name: "Loud")])
        let boards = [
            Leaderboard(id: "messages", title: "", blurb: "", category: .activity, entries: [.init(id: "a", label: "A", value: 3, people: ["a"])]),
            Leaderboard(id: award.id, title: "", blurb: "", category: .houseRules, entries: [.init(id: "b", label: "B", value: 2, people: ["b"])]),
        ]
        var game = AwardShow(boards: boards, afterHoursBoards: [
            Leaderboard(id: "nsfwMessages", title: "", blurb: "", category: .afterHours, entries: [.init(id: "a", label: "A", value: 1, people: ["a"])]),
        ], users: [:], hidden: [], hostID: "host", awards: settings.mainAwards + settings.afterHoursAwards)
        game.includesAfterHours = true

        // One tile each, so Volume & Timing and House Rules fold into Other, in that order; After Hours never folds.
        #expect(game.tiles.map(\.column) == [.other, .award(.afterHours)])
        #expect(game.tiles[0].tiles.map(\.id) == ["yapper", award.id])
        #expect(game.tiles[0].tiles[1].winners.map(\.label) == ["B"])
        #expect(game.tiles[0].tiles[0].award.name == "Loud")
    }
}
