import Foundation

/// How the show scores the rate-able awards (see `RateBoard`). Saved per server.
///
/// - Totals (the default): every award goes to the biggest count, as always.
/// - Per message: rate-able awards go to the best rate among people with at least `minMessages` messages.
/// - Both: each rate-able award has two winners, most overall and best per message.
/// Volume, rare, After Hours, and custom awards always stay counts. The max-awards cap is a separate setting.
nonisolated struct ScoringSettings: Hashable, Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case totals, perMessage, both

        var title: String {
            switch self {
            case .totals: "Totals"
            case .perMessage: "Per message"
            case .both: "Both"
            }
        }

        /// Whether rate-able awards have a most-overall winner.
        var usesTotals: Bool { self != .perMessage }
        /// Whether rate-able awards have a per-message winner.
        var usesRates: Bool { self != .totals }
    }

    static let defaultMinMessages = 100

    var mode = Mode.totals
    /// The fewest messages someone needs to be on a per-message board. Kept while Totals is picked.
    var minMessages = ScoringSettings.defaultMinMessages
    /// Whether per-message wins count toward the max awards per person.
    var perMessageWinsCountTowardCap = true
    /// Both mode's spotlight threshold: someone who'd win more than this many awards most overall keeps the big spot
    /// only on their most deserved ones (see `Spotlight`). Nil is Off. Kept while another mode is picked.
    var spotlight: Int? = nil

    static let spotlightRange = 1...20

    /// The spotlight threshold when it has an effect: only in Both.
    var activeSpotlight: Int? { mode == .both ? spotlight : nil }
}

extension ScoringSettings {
    /// The rate-able awards' per-message boards by award ID, when this mode uses rates. `boards` should have hidden
    /// people taken out and include Messages sent.
    func rateBoards(for awards: [Award], boards: [Leaderboard]) -> [String: RateBoard] {
        guard mode.usesRates else { return [:] }
        var rateBoards: [String: RateBoard] = [:]
        for award in awards where rateBoards[award.id] == nil {
            rateBoards[award.id] = RateBoard.board(awardID: award.id, boards: boards, minMessages: minMessages)
        }
        return rateBoards
    }

    /// How one award is scored: this mode for a rate-able award with a per-message board, Totals for every other award.
    func mode(of awardID: String, rateBoards: [String: RateBoard]) -> Mode {
        rateBoards[awardID] == nil ? .totals : mode
    }

    /// The `AwardCap` contests for these awards, in the order given: each award's count slot unless it's scored per
    /// message only, and a rate-able award's per-message slot when the mode uses rates.
    func contests(for awards: [Award], boards: [Leaderboard], rateBoards: [String: RateBoard]) -> [AwardCap.Contest] {
        awards.flatMap { award -> [AwardCap.Contest] in
            let mode = mode(of: award.id, rateBoards: rateBoards)
            var contests: [AwardCap.Contest] = []
            if mode.usesTotals, let board = boards.first(where: { $0.id == award.boardID }) {
                contests.append(AwardCap.Contest(awardID: award.id, pick: award.pick, entries: board.entries))
            }
            if mode.usesRates, let rate = rateBoards[award.id] {
                contests.append(AwardCap.Contest(awardID: award.id, slot: .perMessage, pick: .most, entries: rate.leaderboard.entries,
                                                 countsTowardCap: perMessageWinsCountTowardCap))
            }
            return contests
        }
    }
}

extension ArchiveStore {
    private func scoringURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-scoring.txt")
    }

    /// This server's scoring mode, saved as e.g. "both 100 cap", plus the spotlight threshold when it's on ("both 100 cap 3"). The defaults when nothing (or nothing readable) is saved.
    func scoringSettings(guildID: String) -> ScoringSettings {
        guard let text = try? String(contentsOf: scoringURL(guildID: guildID), encoding: .utf8) else { return ScoringSettings() }
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let mode = parts.first.flatMap(ScoringSettings.Mode.init(rawValue:)) else { return ScoringSettings() }
        var settings = ScoringSettings(mode: mode)
        if let minimum = parts.dropFirst().first.flatMap({ Int($0) }), minimum > 0 { settings.minMessages = minimum }
        if parts.count > 2 { settings.perMessageWinsCountTowardCap = parts[2] != "nocap" }
        if let spotlight = parts.dropFirst(3).first.flatMap({ Int($0) }), ScoringSettings.spotlightRange.contains(spotlight) {
            settings.spotlight = spotlight
        }
        return settings
    }

    /// The defaults delete the file.
    func saveScoringSettings(_ settings: ScoringSettings, guildID: String) throws {
        let file = scoringURL(guildID: guildID)
        if settings == ScoringSettings() {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var text = "\(settings.mode.rawValue) \(settings.minMessages) \(settings.perMessageWinsCountTowardCap ? "cap" : "nocap")"
        if let spotlight = settings.spotlight { text += " \(spotlight)" }
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
}
