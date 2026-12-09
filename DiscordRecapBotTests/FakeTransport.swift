import Foundation
@testable import DiscordRecapBot

/// Answers requests from a routing closure and records what was asked for.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body: Any = [Any]()
        var headers: [String: String] = [:]
    }

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private let route: (URLRequest, Int) -> Reply

    var requests: [URLRequest] { lock.withLock { _requests } }

    /// `route` gets the request and how many times that exact URL has been requested before.
    init(route: @escaping (URLRequest, Int) -> Reply) {
        self.route = route
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let previousHits = lock.withLock {
            let hits = _requests.filter { $0.url == request.url }.count
            _requests.append(request)
            return hits
        }
        let reply = route(request, previousHits)
        let data = try JSONSerialization.data(withJSONObject: reply.body, options: [.fragmentsAllowed])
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
