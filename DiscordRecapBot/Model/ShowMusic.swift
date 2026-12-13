import Foundation

/// The show's music rules: which section's song plays for what's on stage, how quickly songs switch, and how loud.
nonisolated enum ShowMusic {

    /// The four parts of the show that can each have their own song.
    enum Section: String, CaseIterable, Codable, Hashable, Sendable {
        /// While the grid is up, and on an award before its voting opens, and through the finale.
        case grid
        /// While voting is open on an award.
        case voting
        /// From the reveal's drumroll through the winner screen and its full chart.
        case reveal
        /// The host's "Please stand by" screen, over whatever's on stage.
        case standBy

        var title: String {
            switch self {
            case .grid: "Selection board"
            case .voting: "Voting"
            case .reveal: "Award reveal"
            case .standBy: "Stand by"
            }
        }
    }

    /// The section that plays for the stage. No show is silence, unless the host is standing by.
    static func section(for session: ShowSession?, standingBy: Bool) -> Section? {
        if standingBy { return .standBy }
        guard let session else { return nil }
        switch session.screen {
        case .grid, .haiku, .scoreboard:
            return .grid
        case .award:
            switch session.currentTile?.state {
            case .revealed: return .reveal
            case .predicting where session.show.isVotingOpen: return .voting
            default: return .grid
            }
        }
    }

    /// Seconds to crossfade from one section's song to the next. Into the reveal it's quick, to land with the drumroll.
    static func crossfade(from: Section?, to: Section?) -> TimeInterval {
        to == .reveal ? 0.3 : 1.5
    }

    /// How loud a song plays: the master volume times its section's, nothing while muted. Clamped to 0…1.
    static func volume(master: Float, section: Float, muted: Bool) -> Float {
        muted ? 0 : min(max(master * section, 0), 1)
    }
}
