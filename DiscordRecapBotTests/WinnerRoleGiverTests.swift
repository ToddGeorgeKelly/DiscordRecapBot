import Foundation
import Testing
@testable import DiscordRecapBot

/// Holds the saved settings the giver reads and writes.
@MainActor
final class RoleSettingsBox {
    var settings: WinnerRoleSettings
    init(_ settings: WinnerRoleSettings) { self.settings = settings }
}

/// Handing out winner roles on Discord at each reveal, against a fake Discord.
@MainActor
struct WinnerRoleGiverTests {

    let yapper = Award.all.first { $0.id == "yapper" }!

    static let rolesJSON: [[String: Any]] = [
        ["id": "g1", "name": "@everyone", "color": 0, "position": 0, "managed": false, "permissions": "0"],
        ["id": "r-bot", "name": "RecapBot", "color": 0, "position": 5, "managed": true, "permissions": String(1 << 28)],
        ["id": "r-old", "name": "Mother Yapper", "color": 0, "position": 2, "managed": false, "permissions": "0"],
    ]

    static let membersJSON: [[String: Any]] = [
        ["user": ["id": "alice", "username": "alice"], "roles": []],
        ["user": ["id": "bob", "username": "bob"], "roles": ["r-old"]],
    ]

    /// A server with the roles and members above. Role changes answer 204, creating a role answers the new role,
    /// and any path in `failing` answers 403.
    func server(roles: [[String: Any]] = rolesJSON, failing: Set<String> = []) -> FakeTransport {
        FakeTransport { request, _ in
            let path = request.url!.path
            if failing.contains(path) { return .init(status: 403, body: ["message": "Missing Permissions", "code": 50013]) }
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/api/v10/guilds/g1/roles"): return .init(body: roles)
            case ("GET", "/api/v10/guilds/g1/members"): return .init(body: Self.membersJSON)
            case ("PATCH", let path) where path.hasPrefix("/api/v10/guilds/g1/roles/"):
                let id = String(path.split(separator: "/").last!)
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
                return .init(body: ["id": id, "name": body?["name"] ?? "", "color": 0, "position": 2, "managed": false, "permissions": "0"])
            case ("POST", "/api/v10/guilds/g1/roles"):
                return .init(body: ["id": "r-new", "name": "Award Winner", "color": 0, "position": 1, "managed": false, "permissions": "0"])
            case ("GET", "/api/v10/users/@me"): return .init(body: ["id": "botuser", "username": "RecapBot", "bot": true])
            case ("GET", "/api/v10/guilds/g1/members/botuser"): return .init(body: ["user": ["id": "botuser", "username": "RecapBot"], "roles": ["r-bot"]])
            default: return .init(status: 204, raw: Data())
            }
        }
    }

    func on(_ change: (inout WinnerRoleSettings) -> Void = { _ in }) -> RoleSettingsBox {
        var settings = WinnerRoleSettings()
        settings.givesRoles = true
        change(&settings)
        return RoleSettingsBox(settings)
    }

    func giver(_ transport: FakeTransport, _ box: RoleSettingsBox) -> WinnerRoleGiver {
        WinnerRoleGiver(guildID: "g1", client: DiscordClient(token: "t", transport: transport, sleep: SleepRecorder().sleep),
                        settings: { box.settings }, save: { box.settings = $0 }, name: { $0.capitalized })
    }

    /// "PUT alice r-old" style lines for every role change sent.
    func roleCalls(_ transport: FakeTransport) -> [String] {
        transport.requests.compactMap { request in
            let parts = request.url!.path.split(separator: "/")
            guard parts.count == 8, parts[4] == "members", parts[6] == "roles" else { return nil }
            return "\(request.httpMethod!) \(parts[5]) \(parts[7])"
        }
    }

    // MARK: Client

    @Test func clientAddsAndRemovesRolesAndCreatesThem() async throws {
        let transport = server()
        let client = DiscordClient(token: "t", transport: transport, sleep: SleepRecorder().sleep)

        try await client.addRole(guildID: "g1", userID: "alice", roleID: "r1")
        try await client.removeRole(guildID: "g1", userID: "bob", roleID: "r1")
        let role = try await client.createRole(guildID: "g1", name: "Award Winner")

        #expect(roleCalls(transport) == ["PUT alice r1", "DELETE bob r1"])
        #expect(role.id == "r-new")
        let create = transport.requests.last!
        #expect(create.httpMethod == "POST")
        let body = try JSONSerialization.jsonObject(with: create.httpBody ?? Data()) as? [String: Any]
        #expect(body?["name"] as? String == "Award Winner")
        #expect(body?["mentionable"] as? Bool == false)
    }

    @Test func clientRenamesARole() async throws {
        let transport = server()
        let client = DiscordClient(token: "t", transport: transport, sleep: SleepRecorder().sleep)

        let role = try await client.renameRole(guildID: "g1", roleID: "r-old", name: "Mother Yapper")

        #expect(role.name == "Mother Yapper")
        let rename = transport.requests.last!
        #expect(rename.httpMethod == "PATCH")
        #expect(rename.url!.path == "/api/v10/guilds/g1/roles/r-old")
        let body = try JSONSerialization.jsonObject(with: rename.httpBody ?? Data()) as? [String: Any]
        #expect(body?.keys.sorted() == ["name"])
        #expect(body?["name"] as? String == "Mother Yapper")
    }

    // MARK: Giving roles

    @Test func revealRenamesLastYearsRoleInsteadOfMakingANewOne() async {
        var roles = Self.rolesJSON
        roles[2]["name"] = "Certified Yapper of the Year"
        let transport = server(roles: roles)
        let box = on { $0.roleIDs["yapper"] = "r-old" }
        let giver = giver(transport, box)

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(!transport.requests.contains { $0.httpMethod == "POST" })
        let patches = transport.requests.filter { $0.httpMethod == "PATCH" }
        #expect(patches.map { $0.url!.path } == ["/api/v10/guilds/g1/roles/r-old"])
        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old"])
        #expect(box.settings.roleIDs["yapper"] == "r-old")
        #expect(giver.entries.contains { $0.text.contains("Renamed") && $0.text.contains("Mother Yapper") })
        #expect(giver.problems.isEmpty)
    }

    @Test func aFailedRenameIsLoggedAndTheRoleIsStillGiven() async {
        var roles = Self.rolesJSON
        roles[2]["name"] = "Certified Yapper of the Year"
        let transport = server(roles: roles, failing: ["/api/v10/guilds/g1/roles/r-old"])
        let giver = giver(transport, on { $0.roleIDs["yapper"] = "r-old" })

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old"])
        #expect(giver.problems.count == 1)
        #expect(giver.problems.first?.text.contains("rename") == true)
    }

    @Test func theHostsTitleIsUsedForANewRole() async {
        let transport = server(roles: [Self.rolesJSON[0], Self.rolesJSON[1]])
        let giver = giver(transport, on { $0.roleTitles["yapper"] = "Chatterbox" })

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        let body = transport.requests.first { $0.httpMethod == "POST" }.flatMap { $0.httpBody }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        #expect(body?["name"] as? String == "Chatterbox")
    }

    @Test func revealMovesTheExistingRoleFoundByName() async {
        let transport = server()
        let box = on()
        let giver = giver(transport, box)

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old"])
        #expect(box.settings.roleIDs["yapper"] == "r-old")
        #expect(!transport.requests.contains { $0.httpMethod == "POST" })
        #expect(giver.problems.isEmpty)
    }

    @Test func revealCreatesTheRoleWhenThereIsNoneAndSavesItsID() async {
        let transport = server(roles: [Self.rolesJSON[0], Self.rolesJSON[1]])
        let box = on()
        let giver = giver(transport, box)

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(box.settings.roleIDs["yapper"] == "r-new")
        #expect(roleCalls(transport) == ["PUT alice r-new"])
        let body = transport.requests.first { $0.httpMethod == "POST" }.flatMap { $0.httpBody }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        #expect(body?["name"] as? String == "Mother Yapper")
    }

    @Test func rerunWithAnotherWinnerMovesItBack() async {
        let transport = server()
        let giver = giver(transport, on())

        giver.give([.init(award: yapper, winners: ["alice"])])
        giver.give([.init(award: yapper, winners: ["bob"])])
        await giver.drain()

        // The members list is read once; after that the giver tracks who holds what.
        #expect(transport.requests.count { $0.url!.path == "/api/v10/guilds/g1/members" } == 1)
        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old", "PUT bob r-old", "DELETE alice r-old"])
    }

    @Test func sharedRoleIsCreatedOnceAndGivenToWinners() async {
        let transport = server()
        let box = on { $0.givesSharedRole = true }
        let giver = giver(transport, box)

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(box.settings.sharedRoleID == "r-new")
        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old", "PUT alice r-new"])
    }

    @Test func switchOffSendsNothing() async {
        let transport = server()
        let giver = giver(transport, RoleSettingsBox(WinnerRoleSettings()))

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(transport.requests.isEmpty)
    }

    @Test func aFailedRoleChangeIsLoggedAndTheRestStillGo() async {
        let transport = server(failing: ["/api/v10/guilds/g1/members/alice/roles/r-old"])
        let giver = giver(transport, on())

        giver.give([.init(award: yapper, winners: ["alice"])])
        await giver.drain()

        #expect(roleCalls(transport) == ["PUT alice r-old", "DELETE bob r-old"])
        #expect(giver.problems.count == 1)
        #expect(giver.problems.first?.text.contains("Alice") == true)
        #expect(giver.problems.first?.text.contains("Manage Roles") == true)
    }

    // MARK: Permission check

    @Test func checkPassesWhenTheBotCanManageTheRoles() async throws {
        let client = DiscordClient(token: "t", transport: server(), sleep: SleepRecorder().sleep)
        let problem = try await WinnerRoleGiver.check(guildID: "g1", client: client, settings: WinnerRoleSettings(), awards: [yapper])
        #expect(problem == nil)
    }

    @Test func checkFindsAnAwardRoleAboveTheBot() async throws {
        var roles = Self.rolesJSON
        roles[2]["position"] = 7
        let client = DiscordClient(token: "t", transport: server(roles: roles), sleep: SleepRecorder().sleep)
        let problem = try await WinnerRoleGiver.check(guildID: "g1", client: client, settings: WinnerRoleSettings(), awards: [yapper])
        #expect(problem == .botRoleTooLow(botRole: "RecapBot", above: ["Mother Yapper"]))
    }

    @Test func checkCountsAStoredRoleThatWillBeRenamed() async throws {
        var roles = Self.rolesJSON
        roles[2]["name"] = "Certified Yapper of the Year"
        roles[2]["position"] = 7
        let client = DiscordClient(token: "t", transport: server(roles: roles), sleep: SleepRecorder().sleep)
        var settings = WinnerRoleSettings()
        settings.roleIDs["yapper"] = "r-old"
        let problem = try await WinnerRoleGiver.check(guildID: "g1", client: client, settings: settings, awards: [yapper])
        #expect(problem == .botRoleTooLow(botRole: "RecapBot", above: ["Certified Yapper of the Year"]))
    }

    @Test func checkFindsMissingManageRoles() async throws {
        var roles = Self.rolesJSON
        roles[1]["permissions"] = "2048"
        let client = DiscordClient(token: "t", transport: server(roles: roles), sleep: SleepRecorder().sleep)
        let problem = try await WinnerRoleGiver.check(guildID: "g1", client: client, settings: WinnerRoleSettings(), awards: [yapper])
        #expect(problem == .missingManageRoles(botRole: "RecapBot"))
    }
}
