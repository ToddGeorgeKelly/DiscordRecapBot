import Foundation
import Testing
@testable import DiscordRecapBot

struct ArchiveStoreTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func savesAndLoadsArchive() throws {
        let store = ArchiveStore(directory: directory)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends",
                                    rangeStart: Date(timeIntervalSince1970: 0), rangeEnd: Date(timeIntervalSince1970: 100))
        archive.users["u"] = ArchivedUser(id: "u", displayName: "U", isBot: false)

        try store.save(archive)
        let loaded = try store.load(guildID: "g1")

        #expect(loaded?.guildName == "Friends")
        #expect(loaded?.users["u"]?.displayName == "U")
    }

    @Test func loadingMissingArchiveReturnsNil() throws {
        #expect(try ArchiveStore(directory: directory).load(guildID: "nope") == nil)
    }

    @Test func deleteRemovesArchive() throws {
        let store = ArchiveStore(directory: directory)
        try store.save(ServerArchive(guildID: "g1", guildName: "F", rangeStart: .now, rangeEnd: .now))
        try store.delete(guildID: "g1")
        #expect(try store.load(guildID: "g1") == nil)
    }
}

struct CSVExportTests {

    @Test func exportsEveryEntryWithRankAndEscapesText() {
        let boards = [
            Leaderboard(id: "messages", title: "Messages sent", blurb: "", category: .activity, entries: [
                .init(id: "a", label: "Alice", value: 10),
                .init(id: "b", label: "Bob, \"the builder\"", value: 2.5, detail: "line1\nline2"),
            ])
        ]

        let csv = CSVExport.csv(for: boards)

        #expect(csv == """
        Leaderboard,Rank,Name,Value,Detail
        Messages sent,1,Alice,10,
        Messages sent,2,"Bob, ""the builder\"\"\",2.5,"line1
        line2"

        """)
    }
}
