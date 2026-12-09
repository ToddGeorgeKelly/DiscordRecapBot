import Foundation
import Testing
@testable import DiscordRecapBot

struct ServerScannerTests {

    let start = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC
    let end = Date(timeIntervalSince1970: 1_798_761_600)   // 2027-01-01 UTC

    @Test func convertsDiscordMessageToArchivedMessage() throws {
        let json = messageJSON(
            id: snowflake(start, plus: 1 << 22), author: "alice", content: "hey <@bob>",
            reactions: [
                ["count": 2, "emoji": ["id": NSNull(), "name": "😂"]],
                ["count": 1, "emoji": ["id": "42", "name": "pog"]],
            ],
            extra: [
                "mentions": [["id": "bob", "username": "bob"]],
                "referenced_message": messageJSON(id: "1", author: "bob"),
                "edited_timestamp": "2026-01-02T00:00:00+00:00",
                "sticker_items": [["id": "s", "name": "wave"]],
                "attachments": [["id": "a1"], ["id": "a2"]],
            ])
        let message = try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))

        let archived = ArchivedMessage(message)

        #expect(archived.authorID == "alice")
        #expect(archived.timestamp == Snowflake.date(from: message.id))
        #expect(archived.mentionedUserIDs == ["bob"])
        #expect(archived.replyToAuthorID == "bob")
        #expect(archived.isEdited)
        #expect(archived.stickerCount == 1)
        #expect(archived.attachmentCount == 2)
        #expect(archived.reactions.map(\.emoji) == ["😂", ":pog:"])
        #expect(archived.reactions.map(\.emojiKey) == ["😂", "pog:42"])
        #expect(archived.reactions.allSatisfy { $0.userIDs == nil })
    }

    @Test func keepsAttachmentTypesAndEmbedsForImageAndGIFAwards() throws {
        let json = messageJSON(
            id: snowflake(start, plus: 1 << 22), author: "alice", content: "https://tenor.com/view/cat",
            extra: [
                "attachments": [
                    ["id": "a1", "filename": "meme.png", "content_type": "image/png"],
                    ["id": "a2", "filename": "notes.txt"],
                ],
                "embeds": [["type": "gifv", "url": "https://tenor.com/view/cat"]],
            ])
        let message = try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))

        let archived = ArchivedMessage(message)

        #expect(archived.attachmentCount == 2)
        #expect(archived.attachments == [
            ArchivedAttachment(filename: "meme.png", contentType: "image/png"),
            ArchivedAttachment(filename: "notes.txt", contentType: nil),
        ])
        #expect(archived.embeds == [ArchivedEmbed(type: "gifv", url: "https://tenor.com/view/cat")])
    }

    @Test func scansReadableChannelsFetchesReactorsAndMarksForbiddenChannels() async throws {
        let messageID = snowflake(start, plus: 1 << 22)
        let transport = FakeTransport { request, _ in
            let path = request.url!.path
            switch path {
            case "/api/v10/guilds/g1/channels":
                return .init(body: [
                    ["id": "c1", "name": "general", "type": 0],
                    ["id": "c2", "name": "secret", "type": 0],
                    ["id": "cat", "name": "Category", "type": 4],
                ])
            case "/api/v10/guilds/g1/threads/active":
                return .init(body: ["threads": [["id": "t1", "name": "a thread", "type": 11, "parent_id": "c1"]]])
            case "/api/v10/guilds/g1/members":
                return .init(body: [["user": ["id": "alice", "username": "alice", "global_name": "Alice A"], "nick": "Ali"]])
            case "/api/v10/channels/c1/threads/archived/public":
                return .init(body: ["threads": [], "has_more": false])
            case "/api/v10/channels/c1/messages":
                return .init(body: [messageJSON(id: messageID, channel: "c1", author: "alice",
                                                reactions: [["count": 1, "emoji": ["id": NSNull(), "name": "🔥"]]])])
            case "/api/v10/channels/t1/messages":
                return .init(body: [messageJSON(id: snowflake(start, plus: 2 << 22), channel: "t1", author: "bob")])
            case let p where p.hasPrefix("/api/v10/channels/c1/messages/\(messageID)/reactions/"):
                return .init(body: [["id": "bob", "username": "bob"]])
            default:
                return .init(status: 403, body: ["message": "Missing Access"])
            }
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        let scanner = ServerScanner(client: client)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await scanner.scan(into: &archive, includeReactors: true) { _ in }

        #expect(archive.users["alice"]?.displayName == "Ali")
        #expect(archive.users["bob"]?.displayName == "bob")
        #expect(archive.channels.first { $0.id == "c2" }?.status == .noAccess)
        #expect(archive.channels.first { $0.id == "c1" }?.status == .complete)
        #expect(archive.channels.contains { $0.id == "cat" } == false)
        #expect(archive.messages.count == 2)
        #expect(archive.messages.first { $0.channelID == "c1" }?.reactions.first?.userIDs == ["bob"])
    }

    @Test func resumingSkipsChannelsAlreadyComplete() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels": return .init(body: [["id": "c1", "name": "general", "type": 0]])
            case "/api/v10/guilds/g1/threads/active": return .init(body: ["threads": []])
            case "/api/v10/channels/c1/threads/archived/public": return .init(body: ["threads": [], "has_more": false])
            default: return .init(body: [Any]())
            }
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        archive.channels = [ArchivedChannel(id: "c1", name: "general", status: .complete)]

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: false) { _ in }

        #expect(transport.requests.contains { $0.url!.path == "/api/v10/channels/c1/messages" } == false)
    }
}
