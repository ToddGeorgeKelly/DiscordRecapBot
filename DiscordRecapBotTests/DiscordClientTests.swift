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
}
