import Testing
@testable import DiscordRecapBot

/// Settings → Music → Choose… remembers which part of the show the file picker is choosing a song for.
struct SongPickTests {

    @Test func nothingChosenMeansThePickerIsClosed() {
        let pick = SongPick()
        #expect(!pick.isPresented)
    }

    @Test func choosingOpensThePicker() {
        var pick = SongPick()
        pick.choose(.voting)
        #expect(pick.isPresented)
    }

    /// The bug: SwiftUI closes the picker (setting `isPresented` to false) before it hands over the file,
    /// so the section must outlive the picker closing or the song is silently dropped.
    @Test func theSectionSurvivesThePickerClosingBeforeTheFileArrives() {
        var pick = SongPick()
        pick.choose(.voting)
        pick.isPresented = false
        #expect(pick.finish() == .voting)
    }

    @Test func finishingForgetsTheSection() {
        var pick = SongPick()
        pick.choose(.reveal)
        _ = pick.finish()
        #expect(pick.finish() == nil)
    }

    @Test func choosingAgainSwitchesSection() {
        var pick = SongPick()
        pick.choose(.grid)
        pick.isPresented = false
        pick.choose(.finale)
        #expect(pick.finish() == .finale)
    }
}
