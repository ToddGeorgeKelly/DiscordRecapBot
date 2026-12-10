import Foundation
@testable import DiscordRecapBot

/// Answers requests from a routing closure and records what was asked for.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body: Any = [Any]()
        var headers: [String: String] = [:]
        /// Sent as-is instead of `body`, e.g. image bytes.
        var raw: Data?
    }

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var inFlight = 0
    private var _maxInFlight = 0
    private let delay: Duration
    private let route: @Sendable (URLRequest, Int) -> Reply

    var requests: [URLRequest] { lock.withLock { _requests } }
    /// The most requests that were ever waiting on a reply at the same time.
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    /// `route` gets the request and how many times that exact URL has been requested before.
    /// A non-zero `delay` holds each reply back so overlapping requests can be observed.
    init(delay: Duration = .zero, route: @escaping @Sendable (URLRequest, Int) -> Reply) {
        self.delay = delay
        self.route = route
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let previousHits = lock.withLock {
            let hits = _requests.filter { $0.url == request.url }.count
            _requests.append(request)
            inFlight += 1
            _maxInFlight = max(_maxInFlight, inFlight)
            return hits
        }
        defer { lock.withLock { inFlight -= 1 } }
        if delay > .zero { try await Task.sleep(for: delay) }
        let reply = route(request, previousHits)
        let data = try reply.raw ?? JSONSerialization.data(withJSONObject: reply.body, options: [.fragmentsAllowed])
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        return (data, response)
    }
}

/// Records sleeps instead of actually waiting.
final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _durations: [Double] = []
    var durations: [Double] { lock.withLock { _durations } }

    var sleep: @Sendable (Double) async throws -> Void {
        { [self] seconds in lock.withLock { _durations.append(seconds) } }
    }
}

extension URLRequest {
    func query(_ name: String) -> String? {
        URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }
}

/// JSON for a Discord message whose ID encodes `date`.
func messageJSON(id: String, channel: String = "c1", author: String = "u1", content: String = "hi",
                 reactions: [[String: Any]] = [], extra: [String: Any] = [:]) -> [String: Any] {
    var json: [String: Any] = [
        "id": id, "channel_id": channel, "content": content, "type": 0, "pinned": false,
        "timestamp": "2026-01-01T00:00:00+00:00", "edited_timestamp": NSNull(),
        "author": ["id": author, "username": author], "mentions": [], "attachments": [],
        "reactions": reactions,
    ]
    json.merge(extra) { _, new in new }
    return json
}

func snowflake(_ date: Date, plus offset: UInt64 = 0) -> String {
    String(UInt64(Snowflake.id(for: date))! + offset)
}
