import Foundation
import Testing
@testable import DiscordRecapBot

struct DiscordClientTests {

    let jan1 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC
    let jan2 = Date(timeIntervalSince1970: 1_767_312_000)

    @Test func sendsBotTokenAndDecodesGuilds() async throws {
        let transport = FakeTransport { _, _ in .init(body: [["id": "g1", "name": "Friends"]]) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let guilds = try await client.guilds()

        #expect(guilds.map(\.name) == ["Friends"])
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bot abc")
        #expect(transport.requests.first?.url?.path == "/api/v10/users/@me/guilds")
    }

    @Test func retriesAfterRateLimitUsingRetryAfter() async throws {
        let transport = FakeTransport { _, hits in
            hits == 0 ? .init(status: 429, body: ["retry_after": 2.5, "message": "slow down"])
                      : .init(body: [["id": "g1", "name": "Friends"]])
        }
        let sleeper = SleepRecorder()
        let client = DiscordClient(token: "abc", transport: transport, sleep: sleeper.sleep)

        let guilds = try await client.guilds()

        #expect(guilds.count == 1)
        #expect(sleeper.durations == [2.5])
    }

    @Test func waitsWhenRateLimitBucketIsEmpty() async throws {
        let transport = FakeTransport { _, _ in
            .init(body: [Any](), headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "1.25"])
        }
        let sleeper = SleepRecorder()
        let client = DiscordClient(token: "abc", transport: transport, sleep: sleeper.sleep)

        _ = try await client.guilds()

        #expect(sleeper.durations == [1.25])
    }

    @Test func forbiddenThrowsHTTPError() async {
        let transport = FakeTransport { _, _ in .init(status: 403, body: ["message": "Missing Access", "code": 50001]) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        await #expect(throws: DiscordError.http(status: 403, message: "Missing Access")) {
            _ = try await client.guilds()
        }
    }

    @Test func pagesMessagesForwardUntilEndDate() async throws {
        let firstPage = (0..<100).map { messageJSON(id: snowflake(jan1, plus: UInt64($0 + 1) << 22)) }
        let secondPage = [messageJSON(id: snowflake(jan1, plus: 500 << 22)), messageJSON(id: snowflake(jan2, plus: 5 << 22))]
        let transport = FakeTransport { request, _ in
            // Discord returns newest-first within a page.
            request.query("after") == snowflake(jan1) ? .init(body: Array(firstPage.reversed())) : .init(body: Array(secondPage.reversed()))
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        var received: [DiscordMessage] = []
        try await client.messages(channelID: "c1", from: jan1, to: jan2) { page in received += page }

        #expect(received.count == 101)
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].query("after") == firstPage.last!["id"] as? String)
        #expect(received.map(\.id) == received.map(\.id).sorted { UInt64($0)! < UInt64($1)! })
    }

    @Test func fetchesReactorsWithEncodedEmojiAndPaging() async throws {
        let transport = FakeTransport { request, _ in
            if request.query("after") == nil {
                return .init(body: (0..<100).map { ["id": "u\($0)", "username": "u\($0)"] })
            }
            return .init(body: [["id": "last", "username": "last"]])
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let users = try await client.reactors(channelID: "c1", messageID: "m1", emojiKey: "😂")

        #expect(users.count == 101)
        #expect(transport.requests[0].url?.absoluteString.contains("/reactions/%F0%9F%98%82") == true)
        #expect(transport.requests[1].query("after") == "u99")
    }

    // MARK: Reading show votes

    @Test func fetchesEveryMessageAfterAnIDOldestFirstPagingPastAHundred() async throws {
        let start = snowflake(jan1)
        let firstPage = (0..<100).map { messageJSON(id: snowflake(jan1, plus: UInt64($0 + 1) << 22)) }
        let secondPage = [messageJSON(id: snowflake(jan1, plus: 500 << 22))]
        let transport = FakeTransport { request, _ in
            // Discord returns newest-first within a page.
            request.query("after") == start ? .init(body: Array(firstPage.reversed())) : .init(body: Array(secondPage.reversed()))
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let messages = try await client.messages(channelID: "c1", after: start)

        #expect(messages.count == 101)
        #expect(transport.requests.first?.url?.path == "/api/v10/channels/c1/messages")
        #expect(transport.requests.first?.query("limit") == "100")
        #expect(transport.requests[1].query("after") == firstPage.last!["id"] as? String)
        #expect(messages.map(\.id) == messages.map(\.id).sorted { UInt64($0)! < UInt64($1)! })
    }

    @Test func decodesWhoSentAMessageAndWhoItMentions() async throws {
        let transport = FakeTransport { _, _ in
            .init(body: [messageJSON(id: "10", author: "u1", content: "<@u2>", extra: [
                "author": ["id": "u1", "username": "sam_1", "global_name": "Sam", "bot": false],
                "member": ["nick": "Sammy"],
                "mentions": [["id": "u2", "username": "jo"]],
            ])])
        }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let message = try #require(try await client.messages(channelID: "c1", after: "1").first)

        #expect(message.author.username == "sam_1")
        #expect(message.author.globalName == "Sam")
        #expect(message.author.bot == false)
        #expect(message.member?.nick == "Sammy")
        #expect(message.mentions?.map(\.id) == ["u2"])
        #expect(message.content == "<@u2>")
        #expect(message.timestamp == "2026-01-01T00:00:00+00:00")
    }
    // MARK: Posting images

    /// The parts of a multipart/form-data body, split on the boundary from the request's Content-Type.
    func parts(of request: URLRequest) throws -> [(headers: String, body: Data)] {
        let type = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        #expect(type.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(type.dropFirst("multipart/form-data; boundary=".count))
        let body = try #require(request.httpBody)
        let delimiter = Data("--\(boundary)".utf8)
        #expect(body.suffix(delimiter.count + 4) == delimiter + Data("--\r\n".utf8))
        var parts: [(String, Data)] = []
        var chunks: [Data] = []
        var rest = body[...]
        while let range = rest.firstRange(of: delimiter) {
            chunks.append(Data(rest[..<range.lowerBound]))
            rest = rest[range.upperBound...]
        }
        for chunk in chunks.dropFirst() {
            // Each part: CRLF, headers, blank line, body, CRLF.
            let separator = Data("\r\n\r\n".utf8)
            let split = try #require(chunk.firstRange(of: separator))
            let headers = String(decoding: chunk[chunk.startIndex..<split.lowerBound], as: UTF8.self)
            parts.append((headers, Data(chunk[split.upperBound...].dropLast(2))))
        }
        return parts
    }

    @Test func postsAnImageAsMultipartWithPayloadJSON() async throws {
        let transport = FakeTransport { _, _ in .init(body: messageJSON(id: "99", channel: "c7")) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF])

        let id = try await client.postImage(channelID: "c7", png: png, filename: "yapper-winner.png", content: "🗣️ **Yapper** goes to Alice!")

        #expect(id == "99")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v10/channels/c7/messages")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot abc")
        let parts = try parts(of: request)
        #expect(parts.count == 2)
        #expect(parts[0].headers.contains("Content-Disposition: form-data; name=\"payload_json\""))
        #expect(parts[0].headers.contains("Content-Type: application/json"))
        let payload = try #require(try JSONSerialization.jsonObject(with: parts[0].body) as? [String: Any])
        #expect(payload["content"] as? String == "🗣️ **Yapper** goes to Alice!")
        let attachments = try #require(payload["attachments"] as? [[String: Any]])
        #expect(attachments.count == 1)
        #expect(attachments.first?["id"] as? Int == 0)
        #expect(attachments.first?["filename"] as? String == "yapper-winner.png")
        // Names in the text never ping anyone.
        #expect((payload["allowed_mentions"] as? [String: Any])?["parse"] as? [String] == [])
        #expect(parts[1].headers.contains("Content-Disposition: form-data; name=\"files[0]\"; filename=\"yapper-winner.png\""))
        #expect(parts[1].headers.contains("Content-Type: image/png"))
        #expect(parts[1].body == png)
    }

    @Test func postsAnAnimatedGIFAsAGIF() async throws {
        let transport = FakeTransport { _, _ in .init(body: messageJSON(id: "99", channel: "c7")) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
        let gif = Data("GIF89a".utf8) + Data([0, 1, 2])

        try await client.postImage(channelID: "c7", png: gif, filename: "yapper-winner.png", content: "")

        let parts = try parts(of: try #require(transport.requests.first))
        let payload = try #require(try JSONSerialization.jsonObject(with: parts[0].body) as? [String: Any])
        #expect((payload["attachments"] as? [[String: Any]])?.first?["filename"] as? String == "yapper-winner.gif")
        #expect(parts[1].headers.contains("Content-Disposition: form-data; name=\"files[0]\"; filename=\"yapper-winner.gif\""))
        #expect(parts[1].headers.contains("Content-Type: image/gif"))
        #expect(parts[1].body == gif)
    }

    @Test func postsAnImageAsAReplyThatPingsOnlyTheAsker() async throws {
        let transport = FakeTransport { _, _ in .init(body: messageJSON(id: "99", channel: "c7")) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        try await client.postImage(channelID: "c7", png: Data([1]), filename: "recap.png", content: "", replyTo: "42")

        let request = try #require(transport.requests.first)
        let payload = try #require(try JSONSerialization.jsonObject(with: parts(of: request)[0].body) as? [String: Any])
        let reference = try #require(payload["message_reference"] as? [String: Any])
        #expect(reference["message_id"] as? String == "42")
        #expect(reference["fail_if_not_exists"] as? Bool == false)
        let mentions = try #require(payload["allowed_mentions"] as? [String: Any])
        #expect(mentions["parse"] as? [String] == [])
        #expect(mentions["replied_user"] as? Bool == true)
    }

    @Test func postsATextReply() async throws {
        let transport = FakeTransport { _, _ in .init(body: messageJSON(id: "100", channel: "c7")) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        let id = try await client.postMessage(channelID: "c7", content: "No recap for you", replyTo: "42")

        #expect(id == "100")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v10/channels/c7/messages")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["content"] as? String == "No recap for you")
        #expect((payload["message_reference"] as? [String: Any])?["message_id"] as? String == "42")
        #expect((payload["allowed_mentions"] as? [String: Any])?["parse"] as? [String] == [])
    }

    @Test func postingAnImageWaitsOutRateLimits() async throws {
        let transport = FakeTransport { _, hits in
            hits == 0 ? .init(status: 429, body: ["retry_after": 1.5, "message": "slow down"]) : .init(body: messageJSON(id: "5"))
        }
        let sleeper = SleepRecorder()
        let client = DiscordClient(token: "abc", transport: transport, sleep: sleeper.sleep)

        _ = try await client.postImage(channelID: "c1", png: Data([1]), filename: "a.png", content: "")

        #expect(sleeper.durations == [1.5])
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].httpBody == transport.requests[0].httpBody)
    }

    @Test func postingWithoutPermissionThrowsHTTPError() async {
        let transport = FakeTransport { _, _ in .init(status: 403, body: ["message": "Missing Permissions", "code": 50013]) }
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)

        await #expect(throws: DiscordError.http(status: 403, message: "Missing Permissions")) {
            _ = try await client.postImage(channelID: "c1", png: Data([1]), filename: "a.png", content: "")
        }
    }

    @Test func postingAnImageNeverRetriesAServerError() async {
        // A 5xx may mean the message went through anyway; sending again could post it twice.
        let transport = FakeTransport { _, hits in
            hits == 0 ? .init(status: 502, body: ["message": "Bad Gateway"]) : .init(body: messageJSON(id: "5"))
        }
        let sleeper = SleepRecorder()
        let client = DiscordClient(token: "abc", transport: transport, sleep: sleeper.sleep)

        await #expect(throws: DiscordError.http(status: 502, message: "Bad Gateway")) {
            _ = try await client.postImage(channelID: "c1", png: Data([1]), filename: "a.png", content: "")
        }
        #expect(transport.requests.count == 1)
        #expect(sleeper.durations.isEmpty)
    }

    @Test func readsStillRetryServerErrors() async throws {
        let transport = FakeTransport { _, hits in
            hits == 0 ? .init(status: 502, body: ["message": "Bad Gateway"]) : .init(body: [["id": "g1", "name": "Friends"]])
        }
        let sleeper = SleepRecorder()
        let client = DiscordClient(token: "abc", transport: transport, sleep: sleeper.sleep)

        let guilds = try await client.guilds()

        #expect(guilds.count == 1)
        #expect(transport.requests.count == 2)
    }
}
