import Testing
@testable import DiscordRecapBot

/// The Award show host page: which pane shows, and which settings sections wait for Restart Show.
struct HostPageTests {

    @Test func beforeTheShowOnlySettingsShows() {
        #expect(HostPage.Pane.shown(picked: .live, showRunning: false) == .settings)
        #expect(HostPage.Pane.shown(picked: .settings, showRunning: false) == .settings)
    }

    @Test func midShowThePickedPaneShows() {
        #expect(HostPage.Pane.shown(picked: .live, showRunning: true) == .live)
        #expect(HostPage.Pane.shown(picked: .settings, showRunning: true) == .settings)
    }

    /// The host and the scoring and limits are baked into the show when it starts; channels, posting, and winner
    /// roles are read live.
    @Test func onlySectionsBakedIntoTheShowWaitForRestart() {
        #expect(HostPage.SettingsSection.host.appliesOnRestart)
        #expect(HostPage.SettingsSection.scoring.appliesOnRestart)
        #expect(!HostPage.SettingsSection.channels.appliesOnRestart)
        #expect(!HostPage.SettingsSection.winnerRoles.appliesOnRestart)
        #expect(!HostPage.SettingsSection.music.appliesOnRestart)
    }

    @Test func theRestartBadgeShowsOnlyWhileTheShowRuns() {
        #expect(HostPage.SettingsSection.host.showsRestartBadge(showRunning: true))
        #expect(!HostPage.SettingsSection.host.showsRestartBadge(showRunning: false))
        #expect(!HostPage.SettingsSection.channels.showsRestartBadge(showRunning: true))
    }
}
