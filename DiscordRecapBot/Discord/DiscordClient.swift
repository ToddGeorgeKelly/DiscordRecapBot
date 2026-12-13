import Foundation

nonisolated protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

nonisolated struct URLSessionTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: request)
    }
}

nonisolated enum DiscordError: Error, Equatable, LocalizedError {
    case http(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .http(401, _): "Discord rejected the bot token. Double-check it and try again."
        case let .http(status, message): "Discord returned \(status): \(message)"
        }
    }
}

/// A small Discord REST client that waits out rate limits instead of failing. It reads, and posts slide images.
nonisolated final class DiscordClient: Sendable {
    private let token: String
    private let transport: HTTPTransport
    private let sleep: @Sendable (Double) async throws -> Void
    private let stats: RequestStats?
    private let baseURL = URL(string: "https://discord.com")!

    init(token: String,
         transport: HTTPTransport = URLSessionTransport(),
         sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         stats: RequestStats? = nil) {
        self.token = token
        self.transport = transport
        self.sleep = sleep
        self.stats = stats
    }

    // MARK: Endpoints

    func guilds() async throws -> [DiscordGuild] {
        try await get("users/@me/guilds")
    }

    func channels(guildID: String) async throws -> [DiscordChannel] {
        try await get("guilds/\(guildID)/channels")
    }

    func activeThreads(guildID: String) async throws -> [DiscordChannel] {
        let list: DiscordThreadList = try await get("guilds/\(guildID)/threads/active")
        return list.threads
    }

    /// Public archived threads in `channelID` that were archived on or after `since`.
    func archivedPublicThreads(channelID: String, since: Date) async throws -> [DiscordChannel] {
        var threads: [DiscordChannel] = []
        var before: String?
        while true {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let before { query.append(URLQueryItem(name: "before", value: before)) }
            let list: DiscordThreadList = try await get("channels/\(channelID)/threads/archived/public", query: query)
            // Threads come back most-recently-archived first, so stop once they predate the range.
            for thread in list.threads {
                guard let stamp = thread.threadMetadata?.archiveTimestamp, let date = Self.parseDate(stamp) else {
                    threads.append(thread)
                    continue
                }
                if date < since { return threads }
                threads.append(thread)
            }
            guard list.hasMore == true, let last = list.threads.last?.threadMetadata?.archiveTimestamp else { return threads }
            before = last
        }
    }

    /// Every role in the server, including @everyone (whose ID is the guild's).
    func roles(guildID: String) async throws -> [DiscordRole] {
        try await get("guilds/\(guildID)/roles")
    }

    /// The bot's own user.
    func currentUser() async throws -> DiscordUser {
        try await get("users/@me")
    }

    /// Anyone's account, with the banner and profile color the member list leaves out.
    func user(id: String) async throws -> DiscordUser {
        try await get("users/\(id)")
    }

    /// One member of the server, with their role IDs.
    func member(guildID: String, userID: String) async throws -> DiscordMember {
        try await get("guilds/\(guildID)/members/\(userID)")
    }

    /// Makes a plain role (no color, not shown separately, not pingable) at the bottom of the list.
    func createRole(guildID: String, name: String) async throws -> DiscordRole {
        let path = "guilds/\(guildID)/roles"
        var request = request(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Awards show winner role", forHTTPHeaderField: "X-Audit-Log-Reason")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": name, "mentionable": false, "hoist": false])
        // A 5xx may mean the role was made anyway, so never send it again by itself (that could make a duplicate).
        return try await send(request, path: path, retryingFailures: false)
    }

    /// Renames a role, keeping everything else about it (and who holds it).
    func renameRole(guildID: String, roleID: String, name: String) async throws -> DiscordRole {
        let path = "guilds/\(guildID)/roles/\(roleID)"
        var request = request(path)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Awards show winner role", forHTTPHeaderField: "X-Audit-Log-Reason")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": name])
        return try await send(request, path: path)
    }

    /// Gives a member a role. Doing it twice is harmless.
    func addRole(guildID: String, userID: String, roleID: String) async throws {
        try await changeRole("PUT", guildID: guildID, userID: userID, roleID: roleID)
    }

    /// Takes a role from a member. Doing it twice is harmless.
    func removeRole(guildID: String, userID: String, roleID: String) async throws {
        try await changeRole("DELETE", guildID: guildID, userID: userID, roleID: roleID)
    }

    private func changeRole(_ method: String, guildID: String, userID: String, roleID: String) async throws {
        let path = "guilds/\(guildID)/members/\(userID)/roles/\(roleID)"
        var request = request(path)
        request.httpMethod = method
        request.setValue("Awards show winner role", forHTTPHeaderField: "X-Audit-Log-Reason")
        let _: NoReply = try await send(request, path: path)
    }

    /// The empty body of a 204 No Content reply.
    private struct NoReply: Decodable {}

    func members(guildID: String) async throws -> [DiscordMember] {
        var members: [DiscordMember] = []
        var after = "0"
        while true {
            let page: [DiscordMember] = try await get("guilds/\(guildID)/members",
                                                      query: [.init(name: "limit", value: "1000"), .init(name: "after", value: after)])
            members += page
            guard page.count == 1000, let last = page.last?.user.id else { return members }
            after = last
        }
    }

    /// Delivers messages from `start` up to (not including) `end`, oldest first, one page at a time.
    /// Pass `after` to pick up just past a message already fetched.
    func messages(channelID: String, after resumeID: String? = nil, from start: Date, to end: Date,
                  onPage: ([DiscordMessage]) async throws -> Void) async throws {
        var after = resumeID ?? Snowflake.id(for: start)
        let endID = UInt64(Snowflake.id(for: end)) ?? .max
        while true {
            let page: [DiscordMessage] = try await get("channels/\(channelID)/messages",
                                                       query: [.init(name: "after", value: after), .init(name: "limit", value: "100")])
            let ascending = page.sorted { (UInt64($0.id) ?? 0) < (UInt64($1.id) ?? 0) }
            let inRange = ascending.filter { (UInt64($0.id) ?? 0) < endID }
            if !inRange.isEmpty { try await onPage(inRange) }
            guard page.count == 100, inRange.count == ascending.count, let last = ascending.last else { return }
            after = last.id
        }
    }

    /// Every message posted after `afterID`, oldest first. Pages forward when more than 100 have arrived.
    func messages(channelID: String, after afterID: String) async throws -> [DiscordMessage] {
        var messages: [DiscordMessage] = []
        var after = afterID
        while true {
            let page: [DiscordMessage] = try await get("channels/\(channelID)/messages",
                                                       query: [.init(name: "after", value: after), .init(name: "limit", value: "100")])
            // Each page is the 100 messages just after `after`, newest first.
            let ascending = page.sorted { (UInt64($0.id) ?? 0) < (UInt64($1.id) ?? 0) }
            messages += ascending
            guard page.count == 100, let last = ascending.last else { return messages }
            after = last.id
        }
    }

    /// One message, as it is now: its file and preview links are fresh.
    func message(channelID: String, messageID: String) async throws -> DiscordMessage {
        try await get("channels/\(channelID)/messages/\(messageID)")
    }

    /// Everyone who reacted to a message with one emoji.
    func reactors(channelID: String, messageID: String, emojiKey: String) async throws -> [DiscordUser] {
        let encoded = emojiKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ":_-"))) ?? emojiKey
        var users: [DiscordUser] = []
        var after: String?
        while true {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let after { query.append(URLQueryItem(name: "after", value: after)) }
            let page: [DiscordUser] = try await get("channels/\(channelID)/messages/\(messageID)/reactions/\(encoded)", query: query)
            users += page
            guard page.count == 100, let last = page.last?.id else { return users }
            after = last
        }
    }

    /// Posts a PNG to a channel as an attachment, with `content` as the message text. Returns the new message's ID.
    /// With `replyTo`, it's a reply to that message, which pings only its author. An animated GIF in place of the PNG
    /// goes as a GIF, its file name ending in ".gif".
    @discardableResult
    func postImage(channelID: String, png: Data, filename: String, content: String, replyTo: String? = nil) async throws -> String {
        let isGIF = AnimatedGIF.isGIF(png)
        let filename = isGIF ? URL(filePath: filename).deletingPathExtension().lastPathComponent + ".gif" : filename
        let path = "channels/\(channelID)/messages"
        var payload = Self.messagePayload(content: content, replyTo: replyTo)
        payload["attachments"] = [["id": 0, "filename": filename]]
        let boundary = "DiscordRecapBot-\(UUID().uuidString)"
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"payload_json\"")
        line("Content-Type: application/json")
        line("")
        body.append(try JSONSerialization.data(withJSONObject: payload))
        line("")
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"files[0]\"; filename=\"\(filename)\"")
        line("Content-Type: \(isGIF ? "image/gif" : "image/png")")
        line("")
        body.append(png)
        line("")
        line("--\(boundary)--")

        var request = request(path)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // A 5xx or a dropped connection may mean the message went through, so never send it again by itself.
        let message: PostedMessage = try await send(request, path: path, retryingFailures: false)
        return message.id
    }

    /// Posts a text message, as a reply to `replyTo` when given. Returns the new message's ID.
    @discardableResult
    func postMessage(channelID: String, content: String, replyTo: String? = nil) async throws -> String {
        let path = "channels/\(channelID)/messages"
        var request = request(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: Self.messagePayload(content: content, replyTo: replyTo))
        // A 5xx or a dropped connection may mean the message went through, so never send it again by itself.
        let message: PostedMessage = try await send(request, path: path, retryingFailures: false)
        return message.id
    }

    /// A message's JSON. Names in the text are plain text and never ping anyone; a reply pings only the person replied to,
    /// and still goes if their message was deleted.
    private static func messagePayload(content: String, replyTo: String?) -> [String: Any] {
        var payload: [String: Any] = ["content": content, "allowed_mentions": ["parse": [String]()]]
        if let replyTo {
            payload["message_reference"] = ["message_id": replyTo, "fail_if_not_exists": false]
            payload["allowed_mentions"] = ["parse": [String](), "replied_user": true]
        }
        return payload
    }

    private struct PostedMessage: Decodable {
        var id: String
    }

    // MARK: Plumbing

    /// `path` must already be percent-encoded.
    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(request(path, query: query), path: path)
    }

    /// A signed request to the API. `path` must already be percent-encoded.
    private func request(_ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.percentEncodedPath = "/api/v10/" + path
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("DiscordBot (https://github.com, 1.0) DiscordRecapBot", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Sends `request`, waiting out rate limits and (unless `retryingFailures` is off) retrying brief outages, and decodes
    /// the reply. A 429 is always retried, since Discord didn't act on it. `path` names the route in the request stats.
    private func send<T: Decodable>(_ request: URLRequest, path: String, retryingFailures: Bool = true) async throws -> T {
        var transientFailures = 0
        while true {
            let data: Data
            let http: HTTPURLResponse
            do {
                let sent = ContinuousClock.now
                let (body, response) = try await transport.data(for: request)
                guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                data = body
                http = response
                let elapsed = sent.duration(to: .now) / .seconds(1)
                stats?.record(path: path) { route in
                    route.requests += 1
                    route.replySeconds += elapsed
                    route.limit = response.value(forHTTPHeaderField: "X-RateLimit-Limit") ?? route.limit
                    route.bucket = response.value(forHTTPHeaderField: "X-RateLimit-Bucket") ?? route.bucket
                }
            } catch let error as URLError where retryingFailures && transientFailures < 3 {
                transientFailures += 1
                _ = error
                try await sleep(2)
                continue
            }

            let errorBody = try? JSONDecoder.discord.decode(DiscordErrorBody.self, from: data)
            switch http.statusCode {
            case 200..<300:
                if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0",
                   let resetAfter = http.value(forHTTPHeaderField: "X-RateLimit-Reset-After").flatMap(Double.init) {
                    stats?.record(path: path) { $0.bucketWaits += 1; $0.bucketWaitSeconds += resetAfter }
                    try await sleep(resetAfter)
                }
                if data.isEmpty, let empty = NoReply() as? T { return empty }
                return try JSONDecoder.discord.decode(T.self, from: data)
            case 429:
                let wait = errorBody?.retryAfter ?? http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1
                stats?.record(path: path) { $0.tooManyRequests += 1; $0.tooManyRequestsSeconds += wait }
                try await sleep(wait)
            case 500..<600 where retryingFailures && transientFailures < 3:
                transientFailures += 1
                try await sleep(2)
            default:
                throw DiscordError.http(status: http.statusCode, message: errorBody?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
            }
        }
    }

    static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
