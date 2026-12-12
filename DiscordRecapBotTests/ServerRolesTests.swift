import Foundation
import Testing
@testable import DiscordRecapBot

struct ServerRolesTests {

    let start = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC
    let end = Date(timeIntervalSince1970: 1_798_761_600)   // 2027-01-01 UTC
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// The guild's roles as Discord sends them: @everyone (same ID as the guild), two game roles, and a bot's managed role.
    let rolesJSON: [[String: Any]] = [
        ["id": "g1", "name": "@everyone", "color": 0, "position": 0, "managed": false],
        ["id": "r-mc", "name": "Minecraft", "color": 0x2ECC71, "position": 3, "managed": false],
        ["id": "r-val", "name": "Valorant", "color": 0, "position": 2, "managed": false],
        ["id": "r-bot", "name": "RecapBot", "color": 0, "position": 5, "managed": true, "tags": ["bot_id": "b1"]],
    ]

    let membersJSON: [[String: Any]] = [
        ["user": ["id": "alice", "username": "alice"], "roles": ["r-mc", "r-val"]],
        ["user": ["id": "bob", "username": "bob"], "roles": ["r-mc"]],
        ["user": ["id": "carl", "username": "carl"]],
    ]

    @Test func archivesSavedBeforeRolesWereRecordedStillLoad() throws {
        let json = #"{"guildID":"g","guildName":"G","rangeStart":0,"rangeEnd":0,"users":{},"channels":[],"messages":[],"includesReactors":true,"lastUpdated":0}"#

        let archive = try JSONDecoder().decode(ServerArchive.self, from: Data(json.utf8))

        #expect(archive.roles == nil)
        #expect(archive.memberRoleIDs == nil)
    }

    @Test func rolesAndMemberRolesSurviveSavingAndLoading() throws {
        let store = ArchiveStore(directory: directory)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        archive.roles = [ArchivedRole(id: "r-mc", name: "Minecraft", color: 0x2ECC71, position: 3)]
        archive.memberRoleIDs = ["alice": ["r-mc"]]

        try store.save(archive)
        let loaded = try store.load(guildID: "g1")

        #expect(loaded?.roles == archive.roles)
        #expect(loaded?.memberRoleIDs == ["alice": ["r-mc"]])
    }

    @Test func clientFetchesTheServersRolesAndMembersCarryTheirRoleIDs() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/roles": .init(body: rolesJSON)
            default: .init(body: membersJSON)
            }
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let roles = try await client.roles(guildID: "g1")
        let members = try await client.members(guildID: "g1")

        #expect(roles.map(\.name) == ["@everyone", "Minecraft", "Valorant", "RecapBot"])
        #expect(roles.map(\.managed) == [false, false, false, true])
        #expect(roles.first { $0.id == "r-mc" }?.color == 0x2ECC71)
        #expect(members.map(\.roles) == [["r-mc", "r-val"], ["r-mc"], nil])
    }

    /// A server with no channels whose roles and members can be listed; records every request path.
    func rolesServer() -> FakeTransport {
        FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels": .init(body: [])
            case "/api/v10/guilds/g1/threads/active": .init(body: ["threads": [], "has_more": false])
            case "/api/v10/guilds/g1/members": .init(body: membersJSON)
            case "/api/v10/guilds/g1/roles": .init(body: rolesJSON)
            default: .init(status: 403, body: ["message": "Missing Access"])
            }
        }
    }

    @Test func scanSavesTheServersOwnRolesAndWhoHoldsThem() async throws {
        let scanner = ServerScanner(client: DiscordClient(token: "abc", transport: rolesServer(), sleep: SleepRecorder().sleep))
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await scanner.scan(into: &archive, includeReactors: false) { _ in }

        // @everyone and the bot's managed role are left out.
        #expect(archive.roles == [
            ArchivedRole(id: "r-mc", name: "Minecraft", color: 0x2ECC71, position: 3),
            ArchivedRole(id: "r-val", name: "Valorant", color: 0, position: 2),
        ])
        #expect(archive.memberRoleIDs == ["alice": ["r-mc", "r-val"], "bob": ["r-mc"], "carl": []])
    }

    @Test func refreshingRolesUpdatesRolesAndMembersWithoutReadingMessages() async throws {
        let transport = rolesServer()
        let scanner = ServerScanner(client: DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep))
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        archive.channels = [ArchivedChannel(id: "c1", name: "general", status: .pending)]
        archive.memberIDs = ["alice", "dana"]

        try await scanner.refreshRoles(in: &archive)

        #expect(archive.roles?.map(\.id) == ["r-mc", "r-val"])
        #expect(archive.memberRoleIDs?["bob"] == ["r-mc"])
        #expect(archive.memberIDs == ["alice", "bob", "carl"])
        #expect(archive.users["carl"]?.username == "carl")
        #expect(archive.channels.first?.status == .pending)
        #expect(Set(transport.requests.compactMap(\.url?.path)) == ["/api/v10/guilds/g1/roles", "/api/v10/guilds/g1/members"])
    }

    @Test func refreshingRolesFailsWhenMembersCantBeListed() async throws {
        let transport = FakeTransport { request, _ in
            request.url!.path == "/api/v10/guilds/g1/roles"
                ? .init(body: rolesJSON) : .init(status: 403, body: ["message": "Missing Access"])
        }
        let scanner = ServerScanner(client: DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep))
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        await #expect(throws: DiscordError.self) { try await scanner.refreshRoles(in: &archive) }
    }

    @Test func savesEachServersGameRolesAndExcludedChatsWithoutListingThemAsServers() throws {
        let store = ArchiveStore(directory: directory)
        #expect(store.gameRoleIDs(guildID: "g1").isEmpty)
        #expect(store.mostsExcludedChannelIDs(guildID: "g1").isEmpty)

        try store.saveGameRoleIDs(["r-mc", "r-val"], guildID: "g1")
        try store.saveMostsExcludedChannelIDs(["c-bots"], guildID: "g1")

        #expect(store.gameRoleIDs(guildID: "g1") == ["r-mc", "r-val"])
        #expect(store.gameRoleIDs(guildID: "g2").isEmpty)
        #expect(store.mostsExcludedChannelIDs(guildID: "g1") == ["c-bots"])
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "g1-game-roles.txt").path))
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "g1-mosts-excluded-channels.txt").path))
        #expect(store.savedServers().isEmpty)

        try store.saveGameRoleIDs([], guildID: "g1")
        #expect(store.gameRoleIDs(guildID: "g1").isEmpty)
    }
}
