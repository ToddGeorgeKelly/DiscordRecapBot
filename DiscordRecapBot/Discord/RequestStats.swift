import Foundation

/// Tallies every Discord request by route so a real scan shows where the time goes:
/// time spent waiting on replies, on empty rate-limit buckets, and on 429s.
nonisolated final class RequestStats: @unchecked Sendable {
    struct Route: Sendable {
        var requests = 0
        /// Seconds spent waiting for Discord to answer.
        var replySeconds = 0.0
        /// Waits because the bucket said "0 remaining".
        var bucketWaits = 0
        var bucketWaitSeconds = 0.0
        var tooManyRequests = 0
        var tooManyRequestsSeconds = 0.0
        /// The latest `X-RateLimit-Limit` and `X-RateLimit-Bucket` Discord sent.
        var limit: String?
        var bucket: String?
    }

    private let lock = NSLock()
    private var _routes: [String: Route] = [:]
    private let started = Date()

    var routes: [String: Route] { lock.withLock { _routes } }

    func record(path: String, _ update: (inout Route) -> Void) {
        let key = Self.template(for: path)
        lock.withLock { update(&_routes[key, default: Route()]) }
    }

    /// "channels/123/messages/456/reactions/%F0%9F%98%82" → "channels/{id}/messages/{id}/reactions/{emoji}".
    static func template(for path: String) -> String {
        let segments = path.split(separator: "/").map(String.init)
        return segments.indices.map { index in
            let previous = index > 0 ? segments[index - 1] : ""
            if previous == "reactions" { return "{emoji}" }
            if ["channels", "guilds", "messages", "users"].contains(previous), segments[index] != "@me" { return "{id}" }
            return segments[index]
        }.joined(separator: "/")
    }

    /// One line per route, busiest first.
    func report() -> String {
        let elapsed = Date().timeIntervalSince(started)
        var lines = ["Scan running for \(Self.seconds(elapsed))"]
        for (route, stats) in routes.sorted(by: { $0.value.requests > $1.value.requests }) {
            let average = stats.requests > 0 ? stats.replySeconds / Double(stats.requests) : 0
            lines.append("""
                \(route): \(stats.requests) requests, \(String(format: "%.0f", average * 1000)) ms avg reply \
                (\(Self.seconds(stats.replySeconds)) total), \
                \(stats.bucketWaits) bucket waits (\(Self.seconds(stats.bucketWaitSeconds))), \
                \(stats.tooManyRequests) 429s (\(Self.seconds(stats.tooManyRequestsSeconds))), \
                limit \(stats.limit ?? "?"), bucket \(stats.bucket ?? "?")
                """)
        }
        return lines.joined(separator: "\n")
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.1fs", value)
    }
}
