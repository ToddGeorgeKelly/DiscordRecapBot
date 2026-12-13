import Foundation

/// How far along one batch download is (a server's profiles, a show's GIFs), for the progress bars.
/// Failures count toward `done` too, so the bar always reaches the end.
nonisolated struct DownloadProgress: Hashable, Sendable {
    enum Job: String, Hashable, Sendable, Comparable {
        case profiles
        case showGIFs

        /// What's being downloaded, in a label.
        var noun: String {
            switch self {
            case .profiles: "profiles"
            case .showGIFs: "show GIFs"
            }
        }

        static func < (lhs: Job, rhs: Job) -> Bool { lhs.order < rhs.order }

        private var order: Int {
            switch self {
            case .profiles: 0
            case .showGIFs: 1
            }
        }
    }

    let job: Job
    let total: Int
    private(set) var done = 0
    private(set) var failed = 0
    /// Set when the download ends, whether or not everything came through.
    private(set) var isFinished = false

    init(job: Job, total: Int) {
        self.job = job
        self.total = total
    }

    /// 0...1 for a determinate bar.
    var fraction: Double { isFinished || total == 0 ? 1 : Double(done) / Double(total) }

    /// "Downloading profiles 12 / 40" while running; once finished, how it went.
    var label: String {
        guard isFinished else { return "Downloading \(job.noun) \(done) / \(total)" }
        return failed == 0 ? "Downloaded \(total) \(job.noun)" : "\(failed) of \(total) \(job.noun) couldn't load"
    }

    /// Counts one result, up to the total. Ignored once finished.
    mutating func record(succeeded: Bool) {
        guard !isFinished, done < total else { return }
        done += 1
        if !succeeded { failed += 1 }
    }

    mutating func finish() {
        isFinished = true
    }
}

/// What a batch downloader reports: how many it has to fetch (what's already on disk left out), then each result.
nonisolated enum DownloadEvent: Hashable, Sendable {
    case started(total: Int)
    case item(succeeded: Bool)
}

/// Every server's running (and just-finished) batch downloads, at most one per job per server.
/// A newer download of the same job replaces the older one, whose late updates are then ignored.
nonisolated struct DownloadTracker: Sendable {
    /// Identifies one download so a replaced one can be told apart from its replacement.
    struct Ticket: Hashable, Sendable {
        fileprivate let key: Key
        fileprivate let id: Int
    }

    fileprivate struct Key: Hashable, Sendable {
        var guildID: String
        var job: DownloadProgress.Job
    }

    struct Entry: Hashable, Sendable {
        var guildID: String
        var progress: DownloadProgress
    }

    private struct Running: Sendable {
        var id: Int
        /// Nil until the downloader knows how many it needs.
        var progress: DownloadProgress?
    }

    private var running: [Key: Running] = [:]
    private var nextID = 0

    /// Starts tracking a download whose size isn't known yet, replacing any of the same job for this server.
    mutating func start(_ job: DownloadProgress.Job, guildID: String) -> Ticket {
        nextID += 1
        let key = Key(guildID: guildID, job: job)
        running[key] = Running(id: nextID)
        return Ticket(key: key, id: nextID)
    }

    mutating func setTotal(_ total: Int, for ticket: Ticket) {
        guard running[ticket.key]?.id == ticket.id else { return }
        running[ticket.key]?.progress = DownloadProgress(job: ticket.key.job, total: total)
    }

    mutating func record(succeeded: Bool, for ticket: Ticket) {
        guard running[ticket.key]?.id == ticket.id else { return }
        running[ticket.key]?.progress?.record(succeeded: succeeded)
    }

    /// Marks the download finished. Returns true when it stays on screen to say how it went (then `dismiss` it later);
    /// false when it had nothing to download or was replaced.
    mutating func finish(_ ticket: Ticket) -> Bool {
        guard running[ticket.key]?.id == ticket.id else { return false }
        guard let progress = running[ticket.key]?.progress, progress.total > 0 else {
            running[ticket.key] = nil
            return false
        }
        running[ticket.key]?.progress?.finish()
        return true
    }

    /// Takes a finished download off screen, unless a newer one has replaced it.
    mutating func dismiss(_ ticket: Ticket) {
        guard running[ticket.key]?.id == ticket.id else { return }
        running[ticket.key] = nil
    }

    /// This download's progress, unless it was replaced or dismissed.
    func progress(for ticket: Ticket) -> DownloadProgress? {
        running[ticket.key].flatMap { $0.id == ticket.id ? $0.progress : nil }
    }

    func progress(of job: DownloadProgress.Job, guildID: String) -> DownloadProgress? {
        running[Key(guildID: guildID, job: job)]?.progress.flatMap { $0.total > 0 ? $0 : nil }
    }

    /// The downloads to show, by server then job: those with something to download.
    func visible() -> [Entry] {
        running.compactMap { key, value in
            value.progress.flatMap { $0.total > 0 ? Entry(guildID: key.guildID, progress: $0) : nil }
        }
        .sorted { ($0.guildID, $0.progress.job) < ($1.guildID, $1.progress.job) }
    }
}
