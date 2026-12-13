import Foundation
import Observation

/// Answers `!recap` in the channel the host picked while recaps are released: reads the channel every couple of seconds,
/// and replies to each request with the person's slide, or a short note when they have none. Replies go one at a time,
/// in order. A failed reply is logged and the next one still goes; a failed read backs off and tries again.
/// Stopping drops any reply not yet on its way.
@Observable
final class RecapResponder {
    typealias Fetch = VotePoller.Fetch
    typealias Sleep = VotePoller.Sleep
    /// Sends a reply to the message `replyTo` in `channelID`.
    typealias Send = @MainActor (_ channelID: String, _ replyTo: String, _ answer: Answer) async throws -> Void

    enum Answer: Equatable, Sendable {
        case slide(PersonalRecap)
        case text(String)
    }

    /// One request on the Recaps page's log.
    struct LogEntry: Identifiable, Equatable {
        enum Outcome: Equatable {
            case sent
            /// They got the no-recap note.
            case noRecap
            /// Asked again within the cooldown; not answered.
            case cooldown
            /// Why the reply didn't go.
            case failed(String)
        }
        var id: String { messageID }
        var messageID: String
        var name: String
        var date: Date
        var outcome: Outcome
    }

    struct Status: Equatable {
        var text: String
        var isProblem: Bool
        var note: String?
    }

    /// How many requests the log keeps.
    static let logLimit = 20

    let channelID: String
    let channelName: String
    /// False once stopped.
    private(set) var isRunning = true
    /// The latest requests, newest first.
    private(set) var log: [LogEntry] = []
    /// Requests answered with a slide or the no-recap note.
    private(set) var answered = 0
    /// Why the last read failed. Nil once a read succeeds.
    private(set) var error: Error?

    private var inbox: RecapInbox
    private var failures = 0
    /// Bumped on stop, so a read or replies still in flight from before are thrown away.
    private var generation = 0
    private var task: Task<Void, Never>?
    private let fetch: Fetch
    private let recap: (String) -> PersonalRecap?
    private let send: Send
    private let saveCursor: (String) -> Void
    private let sleep: Sleep

    /// `recap` looks up a person's slide at the moment they ask; `saveCursor` keeps where reading left off.
    init(channelID: String, channelName: String, cursor: String, selfID: String? = nil, fetch: @escaping Fetch,
         recap: @escaping (String) -> PersonalRecap?, send: @escaping Send, saveCursor: @escaping (String) -> Void,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.channelID = channelID
        self.channelName = channelName
        inbox = RecapInbox(cursor: cursor, selfID: selfID)
        self.fetch = fetch
        self.recap = recap
        self.send = send
        self.saveCursor = saveCursor
        self.sleep = sleep
    }

    // MARK: Running

    /// Starts reading in the background until stopped.
    func start() {
        task = Task { await run() }
    }

    /// Reads, answers, waits, and reads again until stopped or cancelled.
    func run() async {
        while isRunning, !Task.isCancelled {
            let wait = await poll()
            guard isRunning else { return }
            do { try await sleep(wait) } catch { return }
        }
    }

    /// Stops reading and answering. A read in flight and replies not yet sent are dropped.
    func stop() {
        isRunning = false
        generation += 1
        task?.cancel()
        task = nil
    }

    /// One read, then a reply to each new request. Returns how long to wait before the next read.
    @discardableResult
    func poll() async -> Duration {
        let current = generation
        let messages: [DiscordMessage]
        do {
            messages = try await fetch(channelID, inbox.cursor)
        } catch {
            guard current == generation else { return VotePoller.interval }
            self.error = error
            failures += 1
            return min(VotePoller.interval * (1 << min(failures, 5)), VotePoller.maxBackoff)
        }
        guard current == generation else { return VotePoller.interval }
        error = nil
        failures = 0
        let before = inbox.cursor
        let requests = inbox.take(messages)
        if inbox.cursor != before { saveCursor(inbox.cursor) }
        for request in requests {
            guard current == generation else { break }
            await answer(request)
        }
        return VotePoller.interval
    }

    private func answer(_ request: RecapRequest) async {
        guard inbox.allow(request) else {
            record(request, .cooldown)
            return
        }
        let answer: Answer = recap(request.userID).map(Answer.slide) ?? .text(RecapCommand.noRecapReply)
        do {
            try await send(channelID, request.messageID, answer)
            answered += 1
            if case .slide = answer { record(request, .sent) } else { record(request, .noRecap) }
        } catch {
            record(request, .failed(SlidePoster.problem(error, channelName: channelName)))
        }
    }

    private func record(_ request: RecapRequest, _ outcome: LogEntry.Outcome) {
        log.insert(LogEntry(messageID: request.messageID, name: request.name, date: request.date, outcome: outcome), at: 0)
        if log.count > Self.logLimit { log.removeLast(log.count - Self.logLimit) }
    }

    // MARK: Status

    var status: Status {
        let channel = "#\(channelName)"
        let note = VotePoller.messageContentNote(emptyMessages: inbox.emptyMessages)
        guard isRunning else { return Status(text: "Stopped", isProblem: false, note: note) }
        guard let error else {
            return Status(text: "Listening in \(channel) · \(answered) \(answered == 1 ? "request" : "requests") answered",
                          isProblem: false, note: note)
        }
        let text = switch error {
        case DiscordError.http(403, _): "Can't read \(channel) — the bot needs View Channel + Read Message History there"
        case DiscordError.http(404, _): "Can't find \(channel) — pick the recap channel again"
        case DiscordError.http(401, _): "Discord rejected the bot token — check it on the scan page"
        case is URLError: "Can't reach Discord — trying again"
        default: "\(error.localizedDescription) — trying again"
        }
        return Status(text: text, isProblem: true, note: note)
    }
}
