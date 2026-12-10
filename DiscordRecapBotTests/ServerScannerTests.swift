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

    @Test func rescanRetriesChannelsThatWereNotReadableBefore() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels":
                return .init(body: [["id": "c2", "name": "secret", "type": 0]])
            case "/api/v10/guilds/g1/threads/active", "/api/v10/channels/c2/threads/archived/public":
                return .init(body: ["threads": [], "has_more": false])
            case "/api/v10/guilds/g1/members":
                return .init(body: [])
            case "/api/v10/channels/c2/messages":
                return .init(body: [messageJSON(id: snowflake(start, plus: 1 << 22), channel: "c2", author: "alice")])
            default:
                return .init(status: 403, body: ["message": "Missing Access"])
            }
        }
        let scanner = ServerScanner(client: DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep))
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        archive.channels = [ArchivedChannel(id: "c2", name: "secret", status: .noAccess)]

        try await scanner.scan(into: &archive, includeReactors: false) { _ in }

        #expect(archive.channels.first?.status == .complete)
        #expect(archive.messages.count == 1)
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

    @Test func recordsWhoIsStillInTheServerAndKeepsTheLastListIfMembersCantBeFetched() async throws {
        func scanner(membersAvailable: Bool) -> ServerScanner {
            let transport = FakeTransport { request, _ in
                switch request.url!.path {
                case "/api/v10/guilds/g1/channels":
                    return .init(body: [])
                case "/api/v10/guilds/g1/threads/active":
                    return .init(body: ["threads": [], "has_more": false])
                case "/api/v10/guilds/g1/members" where membersAvailable:
                    return .init(body: [["user": ["id": "alice", "username": "alice"]], ["user": ["id": "bob", "username": "bob"]]])
                default:
                    return .init(status: 403, body: ["message": "Missing Access"])
                }
            }
            return ServerScanner(client: DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep))
        }
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await scanner(membersAvailable: true).scan(into: &archive, includeReactors: false) { _ in }
        #expect(archive.memberIDs == ["alice", "bob"])

        try await scanner(membersAvailable: false).scan(into: &archive, includeReactors: false) { _ in }
        #expect(archive.memberIDs == ["alice", "bob"])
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

    @Test func recordsNSFWFlagsIncludingOnChannelsAlreadyScannedAndTheirThreads() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels":
                return .init(body: [["id": "c1", "name": "spicy", "type": 0, "nsfw": true],
                                    ["id": "c2", "name": "after-dark", "type": 0, "nsfw": true],
                                    ["id": "c3", "name": "general", "type": 0, "nsfw": false]])
            case "/api/v10/guilds/g1/threads/active":
                return .init(body: ["threads": [["id": "t1", "name": "spicy thread", "type": 11, "parent_id": "c1"]]])
            case "/api/v10/channels/c1/threads/archived/public", "/api/v10/channels/c2/threads/archived/public",
                 "/api/v10/channels/c3/threads/archived/public":
                return .init(body: ["threads": [], "has_more": false])
            default: return .init(body: [Any]())
            }
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        // Scanned before the flag was recorded.
        archive.channels = [ArchivedChannel(id: "c1", name: "spicy", status: .complete),
                            ArchivedChannel(id: "c3", name: "general", status: .complete, isNSFW: true)]

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: false) { _ in }

        let flags = Dictionary(uniqueKeysWithValues: archive.channels.map { ($0.id, $0.isNSFW) })
        #expect(flags == ["c1": true, "c2": true, "c3": false, "t1": true])
        #expect(transport.requests.contains { $0.url!.path == "/api/v10/channels/c1/messages" } == false)
    }

    /// A server with channels c1...c6: c3 is forbidden, the rest each hold two messages
    /// (one with a 🔥 reaction from "fan"), and c1 spans two pages.
    private func busyServer(delay: Duration = .zero) -> FakeTransport {
        let start = start
        return FakeTransport(delay: delay) { request, _ in
            let path = request.url!.path
            let parts = path.split(separator: "/").map(String.init)
            switch path {
            case "/api/v10/guilds/g1/channels":
                return .init(body: (1...6).map { ["id": "c\($0)", "name": "chan\($0)", "type": 0] })
            case "/api/v10/guilds/g1/threads/active":
                return .init(body: ["threads": []])
            case "/api/v10/channels/c3/messages":
                return .init(status: 403, body: ["message": "Missing Access"])
            case let p where p.contains("/reactions/"):
                return .init(body: [["id": "fan", "username": "fan"]])
            case let p where p.hasSuffix("/messages"):
                let channel = parts[3]
                let base = UInt64(channel.dropFirst())! * 1000
                if channel == "c1", request.query("after") == snowflake(start) {
                    // A full first page, so the client asks for a second one.
                    return .init(body: (1...100).map { messageJSON(id: snowflake(start, plus: (base + UInt64($0)) << 22),
                                                                   channel: channel, author: "a\(channel)") })
                }
                let offset: UInt64 = channel == "c1" ? 200 : 0
                return .init(body: [
                    messageJSON(id: snowflake(start, plus: (base + offset + 1) << 22), channel: channel, author: "a\(channel)",
                                reactions: [["count": 1, "emoji": ["id": NSNull(), "name": "🔥"]]]),
                    messageJSON(id: snowflake(start, plus: (base + offset + 2) << 22), channel: channel, author: "b\(channel)"),
                ])
            default:
                return .init(body: ["threads": [], "has_more": false])
            }
        }
    }

    @Test func scansSeveralChannelsAtOnceButNoMoreThanFour() async throws {
        let transport = busyServer(delay: .milliseconds(30))
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: true) { _ in }

        #expect(transport.maxInFlight > 1)
        #expect(transport.maxInFlight <= ServerScanner.maxConcurrentChannels)
        #expect(ServerScanner.maxConcurrentChannels == 4)
    }

    @Test func parallelScanCollectsEveryChannelsMessagesReactorsAndStatus() async throws {
        let client = DiscordClient(token: "abc", transport: busyServer(delay: .milliseconds(5)), sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        var lastCheckpoint: ServerArchive?
        var lastProgress: ScanProgress?

        try await ServerScanner(client: client).scan(
            into: &archive, includeReactors: true,
            onProgress: { lastProgress = $0 },
            onCheckpoint: { lastCheckpoint = $0 })

        let counts = Dictionary(uniqueKeysWithValues: archive.channels.map { ($0.id, $0.messageCount) })
        #expect(counts == ["c1": 102, "c2": 2, "c3": 0, "c4": 2, "c5": 2, "c6": 2])
        #expect(archive.channels.first { $0.id == "c3" }?.status == .noAccess)
        #expect(archive.channels.filter { $0.id != "c3" }.allSatisfy { $0.status == .complete })
        #expect(archive.messages.count == 110)
        #expect(Set(archive.messages.map(\.id)).count == 110)
        for channel in ["c1", "c2", "c4", "c5", "c6"] {
            #expect(archive.messages.filter { $0.channelID == channel }.count == counts[channel])
            #expect(archive.users["a\(channel)"] != nil)
        }
        #expect(archive.users["fan"]?.displayName == "fan")
        #expect(archive.messages.filter { $0.reactions.first?.userIDs == ["fan"] }.count == 5)
        #expect(lastCheckpoint?.messages.count == 110)
        #expect(lastProgress?.channelsTotal == 6)
    }

    @Test func progressNamesEveryChannelInFlight() async throws {
        let client = DiscordClient(token: "abc", transport: busyServer(delay: .milliseconds(30)), sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        var mostAtOnce = 0

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: false) { progress in
            mostAtOnce = max(mostAtOnce, progress.channelNames.count)
        }

        #expect(mostAtOnce == 4)
    }
    /// One channel, c1, holding 250 messages that the fake pages through by `after` like Discord does.
    private func bigChannel(delay: Duration = .zero) -> FakeTransport {
        let start = start
        let ids = (1...250).map { UInt64(Snowflake.id(for: start))! + (UInt64($0) << 22) }
        return FakeTransport(delay: delay) { request, _ in
            switch request.url!.path {
            case "/api/v10/guilds/g1/channels": return .init(body: [["id": "c1", "name": "general", "type": 0]])
            case "/api/v10/guilds/g1/threads/active": return .init(body: ["threads": []])
            case "/api/v10/channels/c1/messages":
                let after = UInt64(request.query("after")!)!
                // Discord sends the page newest first.
                return .init(body: ids.filter { $0 > after }.prefix(100).reversed()
                    .map { messageJSON(id: String($0), channel: "c1", author: "u\($0 % 3)") })
            default: return .init(body: ["threads": [], "has_more": false])
            }
        }
    }

    @Test func stoppingMidChannelKeepsFetchedMessagesAndResumesAfterTheLastOne() async throws {
        let transport = bigChannel(delay: .milliseconds(20))
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)

        // Stop as soon as the first page has been counted, like pressing Stop mid-channel.
        await #expect(throws: CancellationError.self) {
            try await ServerScanner(client: client).scan(into: &archive, includeReactors: false) { progress in
                if progress.messagesCollected > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }

        let kept = archive.messages.filter { $0.channelID == "c1" }
        #expect(kept.count >= 100)
        #expect(archive.channels.first?.status == .pending)
        let lastKept = try #require(kept.map { UInt64($0.id)! }.max())
        let firstRun = transport.requests.count

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: false) { _ in }

        let resumed = transport.requests.dropFirst(firstRun).filter { $0.url!.path == "/api/v10/channels/c1/messages" }
        #expect(resumed.first?.query("after") == String(lastKept))
        #expect(archive.messages.count == 250)
        #expect(Set(archive.messages.map(\.id)).count == 250)
        #expect(archive.channels.first?.status == .complete)
        #expect(archive.channels.first?.messageCount == 250)
    }
    @Test func checkpointsIncludeAChannelStillInProgress() async throws {
        let client = DiscordClient(token: "abc", transport: bigChannel(), sleep: SleepRecorder().sleep)
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: start, rangeEnd: end)
        var midChannel: [Int] = []

        try await ServerScanner(client: client).scan(into: &archive, includeReactors: false, onProgress: { _ in },
                                                     onCheckpoint: { snapshot in
            if snapshot.channels.first?.status == .pending { midChannel.append(snapshot.messages.count) }
        })

        // Saving any of these and quitting would keep the pages fetched so far.
        #expect(midChannel == [100, 200, 250])
    }
}
