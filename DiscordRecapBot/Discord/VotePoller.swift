import Foundation
import Observation

/// A chat message from the vote channel, read as a possible vote.
nonisolated struct ChatMessage: Equatable, Sendable {
    var id: String
    var authorID: String
    /// Server nickname, else Discord display name, else username.
    var authorName: String
    var content: String
    var date: Date
}

/// Reads the vote channel every couple of seconds while one award takes predictions, handing new messages to the show
/// oldest first. Starts from the moment the tile opened, then from the newest message seen. Errors back off and retry.
@Observable
final class VotePoller {
    typealias Fetch = @Sendable (_ channelID: String, _ afterID: String) async throws -> [DiscordMessage]
    typealias Sleep = @Sendable (Duration) async throws -> Void

    enum State: Equatable {
        case listening
        /// Doing one last read before the reveal.
        case finishing
        case stopped
    }

    /// The host page's line about the channel, plus a note when messages arrive without text.
    struct Status: Equatable {
        var text: String
        var isProblem: Bool
        var note: String?
    }

    /// The wait between reads when all is well.
    static let interval: Duration = .seconds(2)
    /// The longest wait after repeated errors.
    static let maxBackoff: Duration = .seconds(30)

    let channelID: String
    let channelName: String
    let awardID: String
    private(set) var state: State = .listening
    /// Messages from people (not bots) read so far.
    private(set) var messagesRead = 0
    /// Messages from people that came through with no text: the bot's Message Content intent is off.
    private(set) var emptyMessages = 0
    /// Why the last read failed. Nil once a read succeeds.
    private(set) var error: Error?

    /// Reads after this message ID.
    private var cursor: String
    private var failures = 0
    /// Bumped on stop and finish, so a read still in flight from before is thrown away.
    private var generation = 0
    private var task: Task<Void, Never>?
    private let fetch: Fetch
    private let sleep: Sleep
    private let deliver: ([ChatMessage]) -> Void

    init(channelID: String, channelName: String, awardID: String, since: Date, fetch: @escaping Fetch,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }, deliver: @escaping ([ChatMessage]) -> Void) {
        self.channelID = channelID
        self.channelName = channelName
        self.awardID = awardID
        cursor = Snowflake.id(for: since)
        self.fetch = fetch
        self.sleep = sleep
        self.deliver = deliver
    }

    // MARK: Running

    /// Starts reading in the background until stopped or finished.
    func start() {
        task = Task { await run() }
    }

    /// Reads, waits, and reads again until stopped or cancelled.
    func run() async {
        while state == .listening, !Task.isCancelled {
            let wait = await poll()
            guard state == .listening else { return }
            do { try await sleep(wait) } catch { return }
        }
    }

    /// Stops reading. A read in flight is thrown away.
    func stop() {
        state = .stopped
        generation += 1
        task?.cancel()
        task = nil
    }

    /// Stops the loop and reads one last time so votes from the final seconds count. Gives up after `timeout`
    /// so a slow Discord never holds up the reveal for long.
    func finish(timeout: Duration = .seconds(1)) async {
        guard state == .listening else { return }
        state = .finishing
        generation += 1
        task?.cancel()
        task = nil
        let current = generation
        let fetch = fetch, sleep = sleep, channelID = channelID, after = cursor
        let messages: [DiscordMessage]? = await withTaskGroup(of: [DiscordMessage]?.self) { group in
            group.addTask { try? await fetch(channelID, after) }
            group.addTask {
                try? await sleep(timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let messages, current == generation { take(messages) }
        if current == generation { state = .stopped }
    }

    /// One read. Returns how long to wait before the next: the usual interval, or longer after errors.
    @discardableResult
    func poll() async -> Duration {
        let current = generation
        do {
            let messages = try await fetch(channelID, cursor)
            guard current == generation else { return Self.interval }
            error = nil
            failures = 0
            take(messages)
            return Self.interval
        } catch {
            guard current == generation else { return Self.interval }
            self.error = error
            failures += 1
            return min(Self.interval * (1 << min(failures, 5)), Self.maxBackoff)
        }
    }

    /// Advances the cursor past `messages` and delivers the ones people wrote, oldest first.
    private func take(_ messages: [DiscordMessage]) {
        let ascending = messages.sorted { (UInt64($0.id) ?? 0) < (UInt64($1.id) ?? 0) }
        if let last = ascending.last, (UInt64(last.id) ?? 0) > (UInt64(cursor) ?? 0) { cursor = last.id }
        let chat = ascending.filter { $0.author.bot != true && [0, 19].contains($0.type ?? 0) }
        messagesRead += chat.count
        emptyMessages += chat.count { $0.content.isEmpty && ($0.stickerItems ?? []).isEmpty }
        let votes = chat.map { message in
            ChatMessage(id: message.id, authorID: message.author.id,
                        authorName: message.member?.nick ?? message.author.displayName,
                        content: message.content, date: Snowflake.date(from: message.id) ?? .now)
        }
        if !votes.isEmpty { deliver(votes) }
    }

    // MARK: Status

    /// What to do when messages arrive without text. Nil when none have.
    static func messageContentNote(emptyMessages: Int) -> String? {
        emptyMessages == 0 ? nil
            : "\(emptyMessages) \(emptyMessages == 1 ? "message" : "messages") came through with no text. Turn on Message Content Intent for the bot in the Discord Developer Portal (Bot → Privileged Gateway Intents)."
    }

    var status: Status {
        let channel = "#\(channelName)"
        let note = Self.messageContentNote(emptyMessages: emptyMessages)
        guard let error else {
            return Status(text: "Listening in \(channel) · \(messagesRead) \(messagesRead == 1 ? "message" : "messages") read",
                          isProblem: false, note: note)
        }
        let text = switch error {
        case DiscordError.http(403, _): "Can't read \(channel) — the bot needs View Channel + Read Message History there"
        case DiscordError.http(404, _): "Can't find \(channel) — pick the vote channel again"
        case DiscordError.http(401, _): "Discord rejected the bot token — check it on the scan page"
        case is URLError: "Can't reach Discord — trying again"
        default: "\(error.localizedDescription) — trying again"
        }
        return Status(text: text, isProblem: true, note: note)
    }
}
