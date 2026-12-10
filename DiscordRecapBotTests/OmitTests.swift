import Foundation
import Testing
@testable import DiscordRecapBot

/// Omitting a person hides them from results without changing anyone else's numbers.
struct OmitTests {

    let stats = RecapStatsTests()

    @Test func omittingDropsEveryRowAboutThatPersonButKeepsServerRows() {
        let server = stats.archive([
            stats.message("1", by: "alice", "hi bob, this is a long message", reactions: [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 2)], replyTo: "bob"),
            stats.message("2", by: "bob", "hey"),
            stats.message("3", by: "carl", "yo", mentions: ["bob"]),
        ])
        let boards = RecapStats.leaderboards(for: server, timeZone: stats.utc)
            .map { $0.omitting(["alice"]) }

        #expect(stats.board("messages", boards).entries.map(\.id).sorted() == ["bob", "carl"])
        #expect(stats.board("duos", boards).entries.map(\.label) == ["Bob & Carl"])
        #expect(!stats.board("longestMessages", boards).entries.contains { $0.id == "1" })
        #expect(stats.board("mostReactedMessages", boards).entries.isEmpty)
        // Server-wide rows aren't about a person, and alice's message still counts there.
        #expect(stats.board("topChannels", boards).entries.first?.value == 3)
    }

    @Test func omittingDropsHaikusByThatAuthor() {
        let haiku = "An old silent pond, a frog jumps into the pond. Splash! Silence again"
        let server = stats.archive([stats.message("1", by: "alice", haiku), stats.message("2", by: "bob", haiku)])

        let haikus = RecapStats.haikus(for: server).filter { !["alice"].contains($0.authorID) }

        #expect(haikus.map(\.messageID) == ["2"])
    }

    @Test func savesEachServersOmitListWithoutListingItAsAServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))

        try store.saveOmitted(["alice", "bob"], guildID: "g1")

        #expect(store.omitted(guildID: "g1") == ["alice", "bob"])
        #expect(store.omitted(guildID: "g2").isEmpty)
        #expect(store.savedServers().map(\.guildID) == ["g1"])
    }

    @Test func atSuggestionsMatchNamesSkippingBotsAndAlreadyOmitted() {
        let users = [
            ArchivedUser(id: "1", displayName: "Alice", isBot: false),
            ArchivedUser(id: "2", displayName: "Sally", isBot: false),
            ArchivedUser(id: "3", displayName: "Alfred", isBot: false),
            ArchivedUser(id: "4", displayName: "AlertBot", isBot: true),
            ArchivedUser(id: "5", displayName: "Bob", isBot: false),
        ]

        #expect(OmitList.suggestions(for: "@AL", users: users, omitted: ["3"]).map(\.displayName) == ["Alice", "Sally"])
        #expect(OmitList.suggestions(for: "@", users: users, omitted: []).map(\.displayName) == ["Alfred", "Alice", "Bob", "Sally"])
        #expect(OmitList.suggestions(for: "al", users: users, omitted: []).isEmpty)
    }
}
