import Foundation

/// Which servers have results being built in the background.
/// One load per server at a time, and only the newest load's results get kept.
nonisolated struct LoadTracker: Sendable {
    /// Identifies one load so a stale one can be told apart from its replacement.
    typealias Ticket = Int

    private var running: [String: Ticket] = [:]
    private var nextTicket: Ticket = 0

    func isLoading(_ guildID: String) -> Bool { running[guildID] != nil }

    /// Starts a load and returns its ticket, or nil when one is already running for this server.
    /// `replacing` starts anyway and makes the running one stale, e.g. when a scan finishes with newer messages.
    mutating func start(_ guildID: String, replacing: Bool = false) -> Ticket? {
        guard replacing || running[guildID] == nil else { return nil }
        nextTicket += 1
        running[guildID] = nextTicket
        return nextTicket
    }

    /// Ends a load. Returns whether its results should be kept: false when it was replaced or cancelled.
    mutating func finish(_ ticket: Ticket, guildID: String) -> Bool {
        guard running[guildID] == ticket else { return false }
        running[guildID] = nil
        return true
    }

    /// Makes the running load stale, e.g. when its archive was deleted.
    mutating func cancel(_ guildID: String) {
        running[guildID] = nil
    }
}
