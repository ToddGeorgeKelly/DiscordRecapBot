import Foundation
import Testing
@testable import DiscordRecapBot

struct RequestStatsTests {

    @Test func groupsRequestsByRouteAndCountsRateLimitWaits() async throws {
        let transport = FakeTransport { request, hits in
            let path = request.url!.path
            if path.contains("/reactions/") {
                // First reactor fetch hits a 429, the retry succeeds.
                return hits == 0 && path.contains("m1") ? .init(status: 429, body: ["retry_after": 0.5, "message": "slow"])
                                                        : .init(body: [Any](), headers: ["X-RateLimit-Limit": "5"])
            }
            return .init(body: [Any](), headers: ["X-RateLimit-Limit": "50", "X-RateLimit-Remaining": "0",
                                                  "X-RateLimit-Reset-After": "2"])
        }
        let stats = RequestStats()
        let client = DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep, stats: stats)

        try await client.messages(channelID: "111", from: .now, to: .distantFuture) { _ in }
        try await client.messages(channelID: "222", from: .now, to: .distantFuture) { _ in }
        _ = try await client.reactors(channelID: "111", messageID: "m1", emojiKey: "😂")
        _ = try await client.reactors(channelID: "111", messageID: "m2", emojiKey: "pog:123")

        let messages = try #require(stats.routes["channels/{id}/messages"])
        #expect(messages.requests == 2)
        #expect(messages.bucketWaits == 2)
        #expect(messages.bucketWaitSeconds == 4)
        #expect(messages.limit == "50")

        let reactions = try #require(stats.routes["channels/{id}/messages/{id}/reactions/{emoji}"])
        #expect(reactions.requests == 3)
        #expect(reactions.tooManyRequests == 1)
        #expect(reactions.tooManyRequestsSeconds == 0.5)
        #expect(reactions.limit == "5")

        #expect(stats.report().contains("channels/{id}/messages/{id}/reactions/{emoji}"))
    }
}
