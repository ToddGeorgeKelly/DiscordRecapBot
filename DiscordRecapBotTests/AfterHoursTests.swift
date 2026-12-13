import Foundation
import Testing
@testable import DiscordRecapBot

/// The 🔞 After Hours awards: computed only from the server's NSFW channels.
struct AfterHoursTests {

    let stats = RecapStatsTests()
    let nsfw: Set<String> = ["spicy"]

    /// The test archive plus a "spicy" channel flagged NSFW by Discord.
    func archive(_ messages: [ArchivedMessage], users: [String] = ["alice", "bob", "carl"]) -> ServerArchive {
        var archive = stats.archive(messages, users: users)
        archive.channels.append(ArchivedChannel(id: "spicy", name: "spicy", status: .complete, isNSFW: true))
        return archive
    }

    func boards(_ archive: ServerArchive, channels: Set<String>? = nil) -> [Leaderboard] {
        RecapStats.afterHoursBoards(for: archive, nsfwChannels: channels ?? nsfw, timeZone: stats.utc)
    }

    func reaction(_ emoji: String, by reactors: [String]?, count: Int? = nil) -> ArchivedReaction {
        ArchivedReaction(emoji: emoji, emojiKey: emoji, count: count ?? reactors?.count ?? 1, userIDs: reactors)
    }

    // MARK: Boards

    @Test func messagesImagesReactionsAndLateNightOnlyCountNSFWChannels() {
        let boards = boards(archive([
            stats.message("1", by: "alice", at: stats.wednesday(hour: 2), channel: "spicy",
                          reactions: [reaction("🔥", by: nil, count: 3)],
                          files: [ArchivedAttachment(filename: "a.png", contentType: "image/png")]),
            stats.message("2", by: "alice", "https://tenor.com/view/x", at: stats.wednesday(hour: 4), channel: "spicy"),
            stats.message("3", by: "bob", at: stats.wednesday(hour: 0), channel: "spicy"),
            stats.message("4", by: "bob", at: stats.wednesday(hour: 1), reactions: [reaction("🔥", by: nil, count: 9)],
                          files: [ArchivedAttachment(filename: "b.png", contentType: "image/png")]),
            stats.message("5", by: "bob", at: stats.wednesday(hour: 1)),
        ]))

        #expect(stats.value("Alice", in: stats.board("nsfwMessages", boards)) == 2)
        #expect(stats.value("Bob", in: stats.board("nsfwMessages", boards)) == 1)
        #expect(stats.value("Carl", in: stats.board("nsfwMessages", boards)) == 0)
        #expect(stats.value("Alice", in: stats.board("nsfwImages", boards)) == 2) // one image + one GIF
        #expect(stats.value("Bob", in: stats.board("nsfwImages", boards)) == 0)
        #expect(stats.value("Alice", in: stats.board("nsfwReactionsReceived", boards)) == 3)
        #expect(stats.value("Bob", in: stats.board("nsfwReactionsReceived", boards)) == 0)
        // 00:00 to 04:00: 2 AM and midnight count, 4 AM doesn't.
        #expect(stats.value("Alice", in: stats.board("nsfwAfterDark", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("nsfwAfterDark", boards)) == 1)

        for board in boards {
            #expect(board.category == .afterHours)
            #expect(board.entries.allSatisfy { $0.people == [$0.id] })
        }
    }

    @Test func botsAreLeftOut() {
        var server = archive([stats.message("1", by: "robot", channel: "spicy")])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)

        #expect(stats.value("Robot", in: stats.board("nsfwMessages", boards(server))) == nil)
    }

    @Test func noShameIsShareOfAllTheirMessagesWithATwentyMessageMinimum() {
        let aliceGeneral = (0..<15).map { stats.message("ag\($0)", by: "alice") }
        let aliceSpicy = (0..<5).map { stats.message("as\($0)", by: "alice", channel: "spicy") }
        let bobSpicy = (0..<3).map { stats.message("bs\($0)", by: "bob", channel: "spicy") }

        let noShame = stats.board("nsfwShare", boards(archive(aliceGeneral + aliceSpicy + bobSpicy)))

        #expect(stats.value("Alice", in: noShame) == 25)
        #expect(stats.value("Bob", in: noShame) == nil) // only 3 messages in total
        #expect(noShame.blurb.contains("min. 20 messages"))
        #expect(RecapStats.noShameMinimum == 20)
    }

    @Test func silentWitnessAndEnablerUseReactionsGivenThere() {
        let reactedBy = { (reactors: [String]) in [reaction("👀", by: reactors)] }
        var messages = (0..<10).map { stats.message("s\($0)", by: "alice", channel: "spicy", reactions: reactedBy(["carl", "bob"])) }
        messages += [stats.message("b1", by: "bob", channel: "spicy", reactions: reactedBy(["bob", "carl"])),
                     stats.message("b2", by: "bob", channel: "spicy")]
        // Reactions outside the NSFW channel don't count.
        messages += (0..<20).map { stats.message("g\($0)", by: "alice", reactions: reactedBy(["dana"])) }
        messages += (0..<9).map { stats.message("d\($0)", by: "alice", channel: "spicy", reactions: reactedBy(["dana"])) }

        let boards = boards(archive(messages, users: ["alice", "bob", "carl", "dana"]))
        let witness = stats.board("nsfwLurker", boards)
        let enabler = stats.board("nsfwReactionsGiven", boards)

        #expect(stats.value("Carl", in: witness) == 11)        // 11 given, 0 posted
        #expect(stats.value("Bob", in: witness) == 11.0 / 3)   // 11 given, 2 posted
        #expect(stats.value("Dana", in: witness) == nil)       // only 9 given there
        #expect(witness.blurb.contains("min. 10 reactions given"))
        #expect(stats.value("Carl", in: enabler) == 11)
        #expect(stats.value("Dana", in: enabler) == 9)
        #expect(stats.value("Alice", in: enabler) == 0)
    }

    @Test func reactorBoardsAreEmptyWithoutReactorData() {
        let boards = boards(archive([stats.message("1", by: "alice", channel: "spicy", reactions: [reaction("👀", by: nil, count: 5)])]))

        #expect(stats.board("nsfwLurker", boards).entries.isEmpty)
        #expect(stats.board("nsfwReactionsGiven", boards).entries.isEmpty)
    }

    @Test func emojiBoardsCountTypedEmojiPlusReactionsGiven() {
        let boards = boards(archive([
            stats.message("1", by: "alice", "🍆🍆 nice 🍑", channel: "spicy", reactions: [reaction("🍆", by: ["bob"]), reaction("💦", by: ["bob", "carl"])]),
            stats.message("2", by: "carl", "💦💦💦", channel: "spicy"),
            stats.message("3", by: "bob", "🍆🍆🍆🍆 🍑", reactions: [reaction("🍑", by: ["alice"])]), // not NSFW
        ]))

        #expect(stats.value("Alice", in: stats.board("nsfwEggplant", boards)) == 2)
        #expect(stats.value("Bob", in: stats.board("nsfwEggplant", boards)) == 1)
        #expect(stats.value("Alice", in: stats.board("nsfwPeach", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("nsfwPeach", boards)) == 0)
        #expect(stats.value("Carl", in: stats.board("nsfwSplash", boards)) == 4)
        #expect(stats.value("Bob", in: stats.board("nsfwSplash", boards)) == 1)
    }

    @Test func noNSFWChannelsMeansNoWinners() {
        let server = archive([stats.message("1", by: "alice", "🍆", channel: "spicy")])
        let boards = boards(server, channels: [])

        for award in Award.afterHours {
            #expect(award.winner(in: boards) == nil, "\(award.name) has a winner with no NSFW channels")
        }
    }

    // MARK: Awards

    @Test func afterHoursIsItsOwnGroupOfTenAwards() {
        #expect(Award.afterHours.count == 10)
        #expect(Set(Award.afterHours.map(\.id)).count == 10)
        #expect(Set(Award.afterHours.map(\.id)).isDisjoint(with: Award.all.map(\.id)))
        #expect(Award.all.count == 41)

        let boardIDs = Set(boards(archive([])).map(\.id))
        for award in Award.afterHours {
            #expect(boardIDs.contains(award.boardID), "\(award.name) uses missing board \(award.boardID)")
            #expect(award.pick == .most)
        }
    }

    // MARK: Which channels

    @Test func usesDiscordFlagsUnlessTheHostOverrides() {
        var server = archive([])
        server.channels.append(ArchivedChannel(id: "memes", name: "memes", status: .complete))

        #expect(server.nsfwChannelIDs(override: nil) == ["spicy"])
        #expect(server.nsfwChannelIDs(override: ["memes"]) == ["memes"])
        #expect(server.nsfwChannelIDs(override: []) == [])
    }

    @Test func serverResultsUseTheOverrideAndHideOmittedPeople() {
        let server = archive([
            stats.message("1", by: "alice", channel: "spicy"),
            stats.message("2", by: "bob"), stats.message("3", by: "bob"),
        ])
        var results = ServerResults(archive: server, omitted: ["carl"], nsfwOverride: nil)
        #expect(stats.board("nsfwMessages", results.afterHoursBoards).entries.map(\.id) == ["alice", "bob"])
        #expect(results.nsfwChannelIDs == ["spicy"])

        results.setNSFWChannels(["general"])
        #expect(results.nsfwChannelIDs == ["general"])
        #expect(stats.board("nsfwMessages", results.afterHoursBoards).entries.first?.id == "bob")

        results.setOmitted(["bob"])
        #expect(!results.afterHoursBoards.contains { $0.entries.contains { $0.id == "bob" } })
        // The regular boards don't include After Hours boards.
        #expect(!results.boards.contains { $0.category == .afterHours })
    }

    @Test func savesEachServersNSFWOverrideWithoutListingItAsAServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))
        #expect(store.nsfwOverride(guildID: "g1") == nil)

        try store.saveNSFWOverride(["c1", "c2"], guildID: "g1")
        #expect(store.nsfwOverride(guildID: "g1") == ["c1", "c2"])
        #expect(store.nsfwOverride(guildID: "g2") == nil)

        try store.saveNSFWOverride([], guildID: "g1")
        #expect(store.nsfwOverride(guildID: "g1") == [])
        #expect(store.savedServers().map(\.guildID) == ["g1"])

        try store.clearNSFWOverride(guildID: "g1")
        #expect(store.nsfwOverride(guildID: "g1") == nil)
    }

    // MARK: Archive format

    @Test func oldArchivesWithoutTheNSFWFlagStillDecode() throws {
        let json = """
        {"guildID":"g","guildName":"Old","rangeStart":"2026-01-01T00:00:00Z","rangeEnd":"2027-01-01T00:00:00Z",
         "users":{},"messages":[],"includesReactors":true,"lastUpdated":"2026-06-01T00:00:00Z",
         "channels":[{"id":"c1","name":"general","status":"complete","messageCount":4}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let archive = try decoder.decode(ServerArchive.self, from: Data(json.utf8))

        #expect(archive.channels.first?.isNSFW == false)
        #expect(archive.channels.first?.messageCount == 4)
    }
}
