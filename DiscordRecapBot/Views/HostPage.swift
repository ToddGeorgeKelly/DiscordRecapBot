/// The Award show host page's layout rules: which pane shows, and which settings wait for Restart Show.
enum HostPage {
    /// The header's Live | Settings switch.
    enum Pane: String, CaseIterable {
        case live = "Live"
        case settings = "Settings"

        /// Before the show starts there's nothing live to drive, so only Settings shows.
        static func shown(picked: Pane, showRunning: Bool) -> Pane {
            showRunning ? picked : .settings
        }
    }

    /// The Settings pane's sections.
    enum SettingsSection {
        case host, channels, scoring, winnerRoles, music

        /// The host, max awards, and scoring are baked into the show by `RecapModel.startShow`. Channels and posting
        /// retarget the running vote poller and slide poster, winner roles are read at each reveal, and music settings
        /// reach the playing song, so they apply right away. (Rare shares, in the scoring section, also apply right away; its help says so.)
        var appliesOnRestart: Bool {
            switch self {
            case .host, .scoring: true
            case .channels, .winnerRoles, .music: false
            }
        }

        /// The orange "Applies on Restart Show" badge, only while a show is running.
        func showsRestartBadge(showRunning: Bool) -> Bool {
            showRunning && appliesOnRestart
        }
    }
}
