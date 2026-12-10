import Foundation
import Observation

/// Posts stage slides to the show channel, one at a time in the order they went up. In Ask each time mode each slide
/// waits for the host's say-so first. Each slide is drawn only once the live stage has settled, so drawing it never
/// stutters an animation. A failed post is reported and skipped; the next one still goes.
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
    }

    private(set) var queue = SlideQueue()
    /// What happened to the latest post. Nil until one is tried.
    private(set) var status: Status?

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

    /// A slide just went up on stage in `channelID`.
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

    /// Stops posting and forgets everything queued, e.g. when the show restarts.
    func stop() {
        task?.cancel()
        task = nil
        queue = SlideQueue()
        shownAt = [:]
    }

    /// Waits until every post cleared so far has been tried.
    func drain() async {
        while let task { await task.value }
    }

    private func startIfNeeded() {
        guard task == nil, !queue.ready.isEmpty else { return }
        task = Task { await run() }
    }

    private func run() async {
        defer { task = nil }
        while !Task.isCancelled, let post = queue.takeReady() {
            let shown = shownAt.removeValue(forKey: post.id) ?? .now
            let wait = post.slide.settle - shown.duration(to: .now)
            if wait > .zero {
                do { try await sleep(wait) } catch { return }
            }
            await send(post)
        }
    }

    private func send(_ post: SlidePost) async {
        status = Status(text: "Posting \(post.title)…", isProblem: false)
        guard let png = await render(post) else {
            status = Status(text: "Couldn't draw \(post.title)", isProblem: true)
            return
        }
        do {
            try await upload(post.channelID, png, post.filename, post.content)
            status = Status(text: "Posted \(post.title) to #\(post.channelName)", isProblem: false)
        } catch {
            status = Status(text: "Couldn't post \(post.title) — \(Self.problem(error, channelName: post.channelName))", isProblem: true)
        }
    }

    /// Why a post failed, in a phrase.
    static func problem(_ error: Error, channelName: String) -> String {
        switch error {
        case DiscordError.http(403, _): "the bot needs Send Messages + Attach Files in #\(channelName)"
        case DiscordError.http(413, _): "the image is too big for Discord"
        case DiscordError.http(_, let message) where message.localizedCaseInsensitiveContains("entity too large"):
            "the image is too big for Discord"
        case DiscordError.http(404, _): "can't find #\(channelName) — pick the show channel again"
        case DiscordError.http(401, _): "Discord rejected the bot token — check it on the scan page"
        case is URLError: "can't reach Discord"
        default: error.localizedDescription
        }
    }
}
