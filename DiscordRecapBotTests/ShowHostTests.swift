import Foundation
import Testing
@testable import DiscordRecapBot

/// The host picks themselves per server so their own messages never count as votes.
struct ShowHostTests {

    let stats = RecapStatsTests()
    let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    @Test func savesEachServersHostWithoutListingItAsAServer() throws {
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))
        #expect(store.showHostID(guildID: "g1") == nil)

        try store.saveShowHostID("alice", guildID: "g1")

        #expect(store.showHostID(guildID: "g1") == "alice")
        #expect(store.showHostID(guildID: "g2") == nil)
        #expect(store.savedServers().map(\.guildID) == ["g1"])
    }

    @Test func clearingTheHostSkipsNobody() throws {
        try store.saveShowHostID("alice", guildID: "g1")

        try store.saveShowHostID(nil, guildID: "g1")
        #expect(store.showHostID(guildID: "g1") == nil)

        try store.saveShowHostID("bob", guildID: "g1")
        try store.saveShowHostID("", guildID: "g1")
        #expect(store.showHostID(guildID: "g1") == nil)
    }

    @Test func theHostsOwnVotesDontCountButEveryoneElsesDo() {
        let server = stats.archive([
            stats.message("1", by: "alice", "hi"),
            stats.message("2", by: "alice", "hi again"),
            stats.message("3", by: "bob", "hey"),
        ])
        var show = ServerResults(archive: server, omitted: [], nsfwOverride: nil).makeShow(hostID: "carl")
        show.open("yapper")

        let hostCounted = show.receive(authorID: "carl", content: "alice", at: .now)
        let guestCounted = show.receive(authorID: "bob", content: "alice", at: .now)

        #expect(hostCounted == false)
        #expect(guestCounted)
        #expect(show.voters.map(\.id).contains("carl") == false)
    }

    @Test func savesEachServersShowChannel() throws {
        #expect(store.showChannelID(guildID: "g1") == nil)

        try store.saveShowChannelID("c9", guildID: "g1")

        #expect(store.showChannelID(guildID: "g1") == "c9")
        #expect(store.showChannelID(guildID: "g2") == nil)
        try store.saveShowChannelID(nil, guildID: "g1")
        #expect(store.showChannelID(guildID: "g1") == nil)
    }
}
