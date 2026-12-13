import Foundation
import Testing
@testable import DiscordRecapBot

/// The progress bars for background downloads (profiles, show GIFs): counting, labels, and when a job shows and goes.
struct DownloadProgressTests {

    // MARK: One job

    @Test func countsEachResultAndLabelsTheRunningJob() {
        var progress = DownloadProgress(job: .profiles, total: 40)
        #expect(progress.label == "Downloading profiles 0 / 40")
        #expect(progress.fraction == 0)

        for _ in 0..<12 { progress.record(succeeded: true) }
        progress.record(succeeded: false)

        #expect(progress.done == 13, "a failure still counts toward the bar")
        #expect(progress.failed == 1)
        #expect(progress.label == "Downloading profiles 13 / 40")
        #expect(progress.fraction == 13.0 / 40)
        #expect(!progress.isFinished)
    }

    @Test func saysDoneOrHowManyFailedOnceFinished() {
        var clean = DownloadProgress(job: .showGIFs, total: 2)
        clean.record(succeeded: true)
        clean.record(succeeded: true)
        clean.finish()
        #expect(clean.isFinished)
        #expect(clean.label == "Downloaded 2 show GIFs")

        var rough = DownloadProgress(job: .profiles, total: 5)
        for succeeded in [true, false, false, true, false] { rough.record(succeeded: succeeded) }
        rough.finish()
        #expect(rough.label == "3 of 5 profiles couldn't load")
        #expect(rough.fraction == 1)
    }

    @Test func neverCountsPastTheTotalOrAfterFinishing() {
        var progress = DownloadProgress(job: .profiles, total: 1)
        progress.record(succeeded: true)
        progress.record(succeeded: true)
        #expect(progress.done == 1)

        progress.finish()
        progress.record(succeeded: false)
        #expect(progress.failed == 0)
    }

    // MARK: The tracker

    @Test func aJobShowsOnceItsTotalIsKnownAndOnlyForItsServer() {
        var tracker = DownloadTracker()
        let ticket = tracker.start(.profiles, guildID: "g1")
        #expect(tracker.visible().isEmpty, "nothing to show until the fetcher knows how many it needs")

        tracker.setTotal(3, for: ticket)
        tracker.record(succeeded: true, for: ticket)

        #expect(tracker.visible().map(\.progress.done) == [1])
        #expect(tracker.visible().map(\.guildID) == ["g1"])
        #expect(tracker.progress(of: .profiles, guildID: "g1")?.total == 3)
        #expect(tracker.progress(of: .profiles, guildID: "g2") == nil)
    }

    @Test func aJobWithNothingToDownloadIsDroppedRightAway() {
        var tracker = DownloadTracker()
        let ticket = tracker.start(.profiles, guildID: "g1")
        tracker.setTotal(0, for: ticket)

        let lingers = tracker.finish(ticket)
        #expect(!lingers, "nothing to linger on")
        #expect(tracker.progress(of: .profiles, guildID: "g1") == nil)
    }

    @Test func aFinishedJobLingersUntilDismissed() {
        var tracker = DownloadTracker()
        let ticket = tracker.start(.showGIFs, guildID: "g1")
        tracker.setTotal(1, for: ticket)
        tracker.record(succeeded: false, for: ticket)

        let lingers = tracker.finish(ticket)
        #expect(lingers)
        #expect(tracker.progress(of: .showGIFs, guildID: "g1")?.isFinished == true)

        tracker.dismiss(ticket)
        #expect(tracker.visible().isEmpty)
    }

    @Test func aReplacedJobsLateUpdatesAreIgnored() {
        var tracker = DownloadTracker()
        let old = tracker.start(.showGIFs, guildID: "g1")
        tracker.setTotal(5, for: old)
        let new = tracker.start(.showGIFs, guildID: "g1")
        tracker.setTotal(2, for: new)

        tracker.record(succeeded: true, for: old)
        let oldLingers = tracker.finish(old)
        #expect(!oldLingers)
        tracker.dismiss(old)

        #expect(tracker.progress(for: old) == nil)
        let progress = tracker.progress(of: .showGIFs, guildID: "g1")
        #expect(tracker.progress(for: new) == progress)
        #expect(progress?.total == 2)
        #expect(progress?.done == 0)
        #expect(progress?.isFinished == false)
    }

    @Test func showsEveryServersJobsInAStableOrder() {
        var tracker = DownloadTracker()
        for (job, guildID) in [(DownloadProgress.Job.showGIFs, "g2"), (.profiles, "g2"), (.profiles, "g1")] {
            let ticket = tracker.start(job, guildID: guildID)
            tracker.setTotal(1, for: ticket)
        }
        #expect(tracker.visible().map { "\($0.guildID) \($0.progress.job)" } == ["g1 profiles", "g2 profiles", "g2 showGIFs"])
    }
}
