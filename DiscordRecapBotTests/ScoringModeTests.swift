import Foundation
import Testing
@testable import DiscordRecapBot

/// The show-wide scoring mode: Totals, Per message, or Both, with a message minimum for the per-message boards.
struct ScoringModeTests {

    func store() -> ArchiveStore {
        ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }

    @Test func theDefaultIsTotalsWithAHundredMessagesAndPerMessageWinsCountingTowardTheCap() {
        let settings = ScoringSettings()
        #expect(settings.mode == .totals)
        #expect(settings.minMessages == 100)
        #expect(settings.perMessageWinsCountTowardCap)
    }

    @Test func onlyPerMessageAndBothUseRates() {
        #expect(!ScoringSettings.Mode.totals.usesRates)
        #expect(ScoringSettings.Mode.perMessage.usesRates)
        #expect(ScoringSettings.Mode.both.usesRates)
        #expect(ScoringSettings.Mode.both.usesTotals)
        #expect(ScoringSettings.Mode.totals.usesTotals)
        #expect(!ScoringSettings.Mode.perMessage.usesTotals)
    }

    @Test func theSettingsAreSavedPerServerAndTheDefaultDeletesTheFile() throws {
        let store = store()
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings())
        let custom = ScoringSettings(mode: .both, minMessages: 250, perMessageWinsCountTowardCap: false)
        try store.saveScoringSettings(custom, guildID: "g1")
        #expect(store.scoringSettings(guildID: "g1") == custom)
        #expect(store.scoringSettings(guildID: "g2") == ScoringSettings())
        try store.saveScoringSettings(ScoringSettings(mode: .perMessage), guildID: "g1")
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings(mode: .perMessage))
        try store.saveScoringSettings(ScoringSettings(), guildID: "g1")
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings())
        #expect(!FileManager.default.fileExists(atPath: store.directory.appending(path: "g1-scoring.txt").path))
    }

    @Test func aGarbledFileFallsBackToTheDefaults() throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try "sideways nope".write(to: store.directory.appending(path: "g1-scoring.txt"), atomically: true, encoding: .utf8)
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings())
        try "perMessage -5".write(to: store.directory.appending(path: "g1-scoring.txt"), atomically: true, encoding: .utf8)
        #expect(store.scoringSettings(guildID: "g1") == ScoringSettings(mode: .perMessage))
    }
}
