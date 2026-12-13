import Foundation
import Testing
@testable import DiscordRecapBot

/// Usernames, nicknames, and avatar hashes saved during a scan, and how the show uses them.
struct MemberProfileTests {

    let start = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
    let end = Date(timeIntervalSince1970: 1_798_761_600)   // 2027-01-01

    private func scanner(members: [[String: Any]], messages: [[String: Any]] = []) -> ServerScanner {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels":
                return .init(body: messages.isEmpty ? [] : [["id": "c1", "name": "general", "type": 0]])
            case "/api/v10/guilds/g1/threads/active":
                return .init(body: ["threads": [], "has_more": false])
            case "/api/v10/guilds/g1/members":
                return .init(body: members)
            case "/api/v10/channels/c1/messages":
                return .init(body: messages)
            default:
                return .init(status: 403, body: ["message": "Missing Access"])
            }
        }
        return ServerScanner(client: DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep))
    }

    @Test func scanSavesUsernamesNicknamesAndAvatarHashes() async throws {
        let members: [[String: Any]] = [
            ["user": ["id": "1", "username": "ally_cat", "global_name": "Alice", "avatar": "abc"], "nick": "Al", "avatar": "guildhash"],
            ["user": ["id": "2", "username": "bobby", "avatar": NSNull()], "nick": NSNull()],
        ]
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await scanner(members: members).scan(into: &archive, includeReactors: false) { _ in }

        let alice = try #require(archive.users["1"])
        #expect(alice.displayName == "Al")
        #expect(alice.username == "ally_cat")
        #expect(alice.globalName == "Alice")
        #expect(alice.nickname == "Al")
        #expect(alice.avatarHash == "abc")
        #expect(alice.guildAvatarHash == "guildhash")
        let bob = try #require(archive.users["2"])
        #expect(bob.username == "bobby")
        #expect(bob.globalName == nil)
        #expect(bob.nickname == nil)
        #expect(bob.avatarHash == nil)
        #expect(bob.guildAvatarHash == nil)
    }

    @Test func messageAuthorsWithoutMemberListStillGetUsernameAndAvatar() async throws {
        let message = messageJSON(id: snowflake(start, plus: 1 << 22), author: "carl",
                                  extra: ["author": ["id": "carl", "username": "carl99", "global_name": "Carl", "avatar": "c1hash"]])
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await scanner(members: [], messages: [message]).scan(into: &archive, includeReactors: false) { _ in }

        let carl = try #require(archive.users["carl"])
        #expect(carl.displayName == "Carl")
        #expect(carl.username == "carl99")
        #expect(carl.avatarHash == "c1hash")
    }

    @Test func usersSavedBeforeProfilesWereRecordedStillLoad() throws {
        let json = #"{"id":"1","displayName":"Alice","isBot":false}"#

        let user = try JSONDecoder().decode(ArchivedUser.self, from: Data(json.utf8))

        #expect(user.displayName == "Alice")
        #expect(user.username == nil)
        #expect(user.globalName == nil)
        #expect(user.nickname == nil)
        #expect(user.avatarHash == nil)
        #expect(user.guildAvatarHash == nil)
    }

    @Test func candidatesAnswerToDisplayNameUsernameGlobalNameAndNickname() {
        let users = [
            "1": ArchivedUser(id: "1", displayName: "Al", isBot: false, username: "ally_cat", globalName: "Alice", nickname: "Al"),
            "2": ArchivedUser(id: "2", displayName: "Bob", isBot: false),
        ]
        let board = Leaderboard(id: "messages", title: "", blurb: "", category: .activity,
                                entries: [Leaderboard.Entry(id: "1", label: "Al", value: 5, people: ["1"])])
        var show = AwardShow(boards: [board], afterHoursBoards: [], users: users, hidden: [], hostID: "")

        let alice = show.voters.first { $0.id == "1" }
        #expect(alice?.names == ["Al", "ally_cat", "Alice"])
        #expect(show.voters.first { $0.id == "2" }?.names == ["Bob"])

        show.openWithVoting("yapper")
        for (voter, typed) in [("2", "ALLY_CAT"), ("3", "@alice"), ("4", "al")] {
            let counted = show.receive(authorID: voter, content: typed, at: start)
            #expect(counted, "\(typed) should count")
            #expect(show.votes[voter] == "1")
        }
    }
}
