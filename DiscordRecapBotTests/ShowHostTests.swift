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
        show.openWithVoting("yapper")

        let hostCounted = show.receive(authorID: "carl", content: "alice", at: .now)
        let guestCounted = show.receive(authorID: "bob", content: "alice", at: .now)

        #expect(hostCounted == false)
        #expect(guestCounted)
        #expect(show.voters.map(\.id).contains("carl") == false)
    }

    @Test func savesEachServersVoteChannel() throws {
        #expect(store.voteChannelID(guildID: "g1") == nil)

        try store.saveVoteChannelID("c9", guildID: "g1")

        #expect(store.voteChannelID(guildID: "g1") == "c9")
        #expect(store.voteChannelID(guildID: "g2") == nil)
        try store.saveVoteChannelID(nil, guildID: "g1")
        #expect(store.voteChannelID(guildID: "g1") == nil)
    }

    @Test func theOldShowChannelFileIsTheVoteChannel() throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try "c9".write(to: store.directory.appending(path: "g1-show-channel.txt"), atomically: true, encoding: .utf8)

        #expect(store.voteChannelID(guildID: "g1") == "c9")
    }

    @Test func slidesGoToTheVoteChannelUntilAPostChannelIsPicked() throws {
        #expect(store.postChannelID(guildID: "g1") == nil)
        #expect(store.savedPostChannelID(guildID: "g1") == nil)
        try store.saveVoteChannelID("c9", guildID: "g1")
        #expect(store.postChannelID(guildID: "g1") == "c9")

        try store.savePostChannelID("c2", guildID: "g1")
        #expect(store.postChannelID(guildID: "g1") == "c2")
        #expect(store.savedPostChannelID(guildID: "g1") == .some("c2"))
        #expect(store.voteChannelID(guildID: "g1") == "c9")
        #expect(store.postChannelID(guildID: "g2") == nil)

        // None is a choice of its own: no posts, even with a vote channel.
        try store.savePostChannelID(nil, guildID: "g1")
        #expect(store.postChannelID(guildID: "g1") == nil)
        #expect(store.savedPostChannelID(guildID: "g1") == .some(nil))
        #expect(store.voteChannelID(guildID: "g1") == "c9")
    }
}
