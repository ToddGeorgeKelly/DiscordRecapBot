import Foundation
import Observation

/// Posts stage slides to the post channel, one at a time in the order they went up. In Ask each time mode each slide
/// waits for the host's say-so first. Each slide is drawn only once the live stage has settled, so drawing it never
/// stutters an animation. A failed post is reported and skipped; the next one still goes. A post that may or may not
/// have gone through (a Discord server error or a dropped connection) is never re-sent by itself; the host can Retry it.
/// The host can pause posting: slides keep queueing, unasked and unsent, until they resume. A post already on its way finishes.
@Observable
final class SlidePoster {
    /// Draws a post's slide as PNG bytes; nil when it can't be drawn.
    typealias Render = (SlidePost) async -> Data?
    typealias Upload = @Sendable (_ channelID: String, _ png: Data, _ filename: String, _ content: String) async throws -> Void
    typealias Sleep = @Sendable (Duration) async throws -> Void

    /// The host page's line about posting.
    struct Status: Equatable {
        var text: String
        var isProblem: Bool
        var canRetry = false
    }

    private(set) var queue = SlideQueue()
    /// What happened to the latest post. Nil until one is tried.
    private var latest: Status?
    /// The latest post that failed in a way worth retrying, with its drawn slide and why it failed.
    private var retryable: (post: SlidePost, png: Data, text: String)?
    /// Posts the host asked to retry, sent before the rest of the queue.
    private var retries: [(post: SlidePost, png: Data)] = []

    /// When each queued post's slide went up on stage, by post ID.
    private var shownAt: [Int: ContinuousClock.Instant] = [:]
    private var task: Task<Void, Never>?
    private let render: Render
    private let upload: Upload
    private let sleep: Sleep

    init(render: @escaping Render, upload: @escaping Upload, sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.render = render
        self.upload = upload
        self.sleep = sleep
    }

    /// The post the host is being asked about.
    var prompt: SlidePost? { queue.prompt }

    /// Whether posting is paused.
    var isPaused: Bool { queue.isPaused }

    /// The host page's line: the latest post (or the pause), plus a failed one waiting for Retry.
    var status: Status? {
        let current = isPaused ? Status(text: "Paused · \(queue.unsent + retries.count) waiting", isProblem: false) : latest
        guard let retryable else { return current }
        guard let current, !current.isProblem || current.text != retryable.text else {
            return Status(text: retryable.text, isProblem: true, canRetry: true)
        }
        return Status(text: "\(current.text). \(retryable.text)", isProblem: true, canRetry: true)
    }

    /// A slide just went up on stage; it's posted to `channelID`.
    func add(_ slide: Slide, session: ShowSession, channelID: String, channelName: String, policy: PostingPolicy) {
        queue.add(slide, session: session, channelID: channelID, channelName: channelName, policy: policy)
        for post in queue.waiting + queue.ready where shownAt[post.id] == nil { shownAt[post.id] = .now }
        startIfNeeded()
    }

    /// The host's answer to the prompt. Returns the new setting when they chose Always or Never post.
    @discardableResult
    func decide(_ decision: SlideQueue.Decision) -> PostingPolicy? {
        defer { startIfNeeded() }
        return queue.decide(decision)
    }

    /// The setting changed on the host page.
    func apply(_ policy: PostingPolicy) {
        queue.apply(policy)
        startIfNeeded()
    }

    /// Holds every slide until `resume()`. A post already on its way finishes.
    func pause() {
        queue.isPaused = true
    }

    /// Posts (or asks about) everything held by the pause, in order.
    func resume() {
        queue.isPaused = false
        startIfNeeded()
    }

    /// The host picked another post channel: slides not yet sent go there. Nil (None) drops them.
    /// A failed post offered for Retry stays with the channel it may already have reached.
    func setChannel(id: String?, name: String) {
        queue.retarget(channelID: id, channelName: name)
    }

    /// Sends the post that failed with a server error once more, using the slide already drawn.
    func retry() {
        guard let retryable else { return }
        retries.append((retryable.post, retryable.png))
        self.retryable = nil
        startIfNeeded()
    }

    /// Stops posting and forgets everything queued, e.g. when the show restarts.
    func stop() {
        task?.cancel()
        task = nil
        queue = SlideQueue()
        shownAt = [:]
        retries = []
        retryable = nil
    }

    /// Waits until every post cleared so far has been tried.
    func drain() async {
        while let task { await task.value }
    }

    private func startIfNeeded() {
        guard task == nil, !isPaused, !queue.ready.isEmpty || !retries.isEmpty else { return }
        task = Task { await run() }
    }

    private func run() async {
        defer { task = nil }
        while !Task.isCancelled {
            if !isPaused, !retries.isEmpty {
                let (post, png) = retries.removeFirst()
                await upload(post, png: png)
                continue
            }
            guard let post = queue.takeReady() else { return }
            let shown = shownAt.removeValue(forKey: post.id) ?? .now
            let wait = post.slide.settle - shown.duration(to: .now)
            if wait > .zero {
                do { try await sleep(wait) } catch { return }
            }
            await send(post)
        }
    }

    private func send(_ post: SlidePost) async {
        latest = Status(text: "Posting \(post.title)…", isProblem: false)
        guard let png = await render(post) else {
            latest = Status(text: "Couldn't draw \(post.title)", isProblem: true)
            return
        }
        await upload(post, png: png)
    }

    private func upload(_ post: SlidePost, png: Data) async {
        latest = Status(text: "Posting \(post.title)…", isProblem: false)
        do {
            try await upload(post.channelID, png, post.filename, post.content)
            latest = Status(text: "Posted \(post.title) to #\(post.channelName)", isProblem: false)
        } catch {
            let text = "Couldn't post \(post.title) — \(Self.problem(error, channelName: post.channelName))"
            latest = Status(text: text, isProblem: true)
            if Self.mayHavePosted(error) { retryable = (post, png, text) }
        }
    }

    /// Whether a failed post might have gone through anyway, so it's left for the host to retry.
    private static func mayHavePosted(_ error: Error) -> Bool {
        switch error {
        case DiscordError.http(500..<600, _), is URLError: true
        default: false
        }
    }

    /// Why a post failed, in a phrase.
    static func problem(_ error: Error, channelName: String) -> String {
        switch error {
        case DiscordError.http(403, _): "the bot needs Send Messages + Attach Files in #\(channelName)"
        case DiscordError.http(413, _): "the image is too big for Discord"
        case DiscordError.http(_, let message) where message.localizedCaseInsensitiveContains("entity too large"):
            "the image is too big for Discord"
        case DiscordError.http(404, _): "can't find #\(channelName) — pick the post channel again"
        case DiscordError.http(401, _): "Discord rejected the bot token — check it on the scan page"
        case DiscordError.http(500..<600, _): "Discord had a hiccup"
        case is URLError: "can't reach Discord"
        default: error.localizedDescription
        }
    }
}
