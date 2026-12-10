import Foundation

/// The host's per-server choices about which awards make the cut.
nonisolated struct AwardSettings: Codable, Hashable, Sendable {
    enum Override: String, Codable, Hashable, Sendable {
        /// Show even below the minimum (still not when nobody qualifies).
        case show
        /// Never show.
        case hide
    }

    /// An award needs at least this many people (or pairs) on its board to be shown.
    var minimumPeople = 1
    /// Award ID → the host's pick. Missing means automatic.
    var overrides: [String: Override] = [:]

    init(minimumPeople: Int = 1, overrides: [String: Override] = [:]) {
        self.minimumPeople = minimumPeople
        self.overrides = overrides
    }

    /// Missing keys fall back to the defaults.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minimumPeople = try container.decodeIfPresent(Int.self, forKey: .minimumPeople) ?? 1
        overrides = try container.decodeIfPresent([String: Override].self, forKey: .overrides) ?? [:]
    }
}

/// Decides which awards are shown in the sidebar and on the show grid.
nonisolated enum AwardFilter {
    enum Visibility: Hashable, Sendable {
        case shown
        /// Fewer people than the host's minimum; holds how many there are.
        case cutTooFewPeople(Int)
        /// Nobody qualifies, so there's no winner. Always cut.
        case cutNoData
        /// The host chose Always hide.
        case hiddenByHost

        var isShown: Bool { self == .shown }
    }

    /// People (or pairs, for pair awards) on the award's board with a value above zero.
    /// Awards where zero can win count everyone on the board, since it only lists people who qualify.
    static func peopleCount(for award: Award, in boards: [Leaderboard]) -> Int {
        guard let board = boards.first(where: { $0.id == award.boardID }) else { return 0 }
        return award.pick == .leastAllowingZero ? board.entries.count : board.entries.count { $0.value > 0 }
    }

    /// `boards` should already have omitted people taken out, and include the After Hours boards.
    static func visibility(for award: Award, boards: [Leaderboard], settings: AwardSettings) -> Visibility {
        let override = settings.overrides[award.id]
        if override == .hide { return .hiddenByHost }
        let count = peopleCount(for: award, in: boards)
        if count == 0 { return .cutNoData }
        if override == .show || count >= settings.minimumPeople { return .shown }
        return .cutTooFewPeople(count)
    }

    /// "Shown", "Cut: only 2 people", "Cut: no data", or "Hidden by you".
    static func status(_ visibility: Visibility, for award: Award) -> String {
        switch visibility {
        case .shown: "Shown"
        case .cutTooFewPeople(let count): "Cut: only \(count) \(noun(for: award, count: count))"
        case .cutNoData: "Cut: no data"
        case .hiddenByHost: "Hidden by you"
        }
    }

    /// "person"/"people", or "pair"/"pairs" for pair awards.
    static func noun(for award: Award, count: Int) -> String {
        award.column == .pairs ? (count == 1 ? "pair" : "pairs") : (count == 1 ? "person" : "people")
    }
}
