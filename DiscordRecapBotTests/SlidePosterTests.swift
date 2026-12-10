import Foundation
import Testing
@testable import DiscordRecapBot

/// Records what the poster drew, waited for, and uploaded, in the order it happened.
@MainActor
final class PosterLog {
    var events: [String] = []
    var failUploads: [Error] = []
    /// Runs as each upload starts, e.g. to press Pause mid-post.
    var onUpload: (() -> Void)?

    var render: SlidePoster.Render {
        { [self] post in
            events.append("render \(post.filename)")
            return Data(post.filename.utf8)
        }
    }

    var upload: SlidePoster.Upload {
        { [self] channelID, png, filename, content in
            try await MainActor.run {
                events.append("upload \(filename) to \(channelID) (\(png.count) bytes)")
                onUpload?()
                if !failUploads.isEmpty { throw failUploads.removeFirst() }
            }
        }
    }

    var sleep: SlidePoster.Sleep {
        { [self] duration in
            await MainActor.run { events.append("wait \(Int((duration / .seconds(1)).rounded()))s") }
        }
    }
}

@MainActor
struct SlidePosterTests {

    let log = PosterLog()
    let game = AwardShowTests()

    func poster() -> SlidePoster {
        SlidePoster(render: log.render, upload: log.upload, sleep: log.sleep)
    }

    func add(_ slide: Slide, to poster: SlidePoster, policy: PostingPolicy) {
        poster.add(slide, session: ShowSession(show: game.show(), haikus: []), channelID: "c1", channelName: "general", policy: policy)
    }

    @Test func postsClearedSlidesInOrderAfterTheStageSettles() async {
        let poster = poster()
        add(.awardOpened("yapper"), to: poster, policy: .always)
        add(.awardRevealed("yapper"), to: poster, policy: .always)

        await poster.drain()

        #expect(log.events == [
            "wait 1s", "render yapper-announcement.png", "upload yapper-announcement.png to c1 (23 bytes)",
            "wait 8s", "render yapper-winner.png", "upload yapper-winner.png to c1 (17 bytes)",
        ])
        #expect(poster.status == .init(text: "Posted the “Certified Yapper” winner slide to #general", isProblem: false))
    }

    @Test func askedSlidesWaitForTheHost() async {
        let poster = poster()
        add(.awardOpened("yapper"), to: poster, policy: .ask)
        await poster.drain()
        #expect(log.events.isEmpty)
        #expect(poster.prompt?.prompt == "Post the “Certified Yapper” announcement slide to #general?")

        #expect(poster.decide(.post) == nil)
        await poster.drain()
        #expect(log.events.last == "upload yapper-announcement.png to c1 (23 bytes)")
        #expect(poster.prompt == nil)
    }

    @Test func alwaysPostFromThePromptChangesTheSetting() {
        let poster = poster()
        add(.awardOpened("yapper"), to: poster, policy: .ask)
        #expect(poster.decide(.alwaysPost) == .always)
        #expect(poster.prompt == nil)
    }

    @Test func aFailedPostIsReportedAndTheNextStillGoes() async {
        let poster = poster()
        log.failUploads = [DiscordError.http(status: 403, message: "Missing Permissions")]
        add(.awardOpened("yapper"), to: poster, policy: .always)
        await poster.drain()
        #expect(poster.status == .init(text: "Couldn't post the “Certified Yapper” announcement slide — the bot needs Send Messages + Attach Files in #general",
                                       isProblem: true))

        add(.awardRevealed("yapper"), to: poster, policy: .always)
        await poster.drain()
        #expect(log.events.last == "upload yapper-winner.png to c1 (17 bytes)")
        #expect(poster.status?.isProblem == false)
    }

    @Test func explainsWhyAPostFailed() {
        func problem(_ error: Error) -> String { SlidePoster.problem(error, channelName: "general") }
        #expect(problem(DiscordError.http(status: 403, message: "Missing Permissions")) == "the bot needs Send Messages + Attach Files in #general")
        #expect(problem(DiscordError.http(status: 413, message: "Request entity too large")) == "the image is too big for Discord")
        #expect(problem(DiscordError.http(status: 400, message: "Request entity too large")) == "the image is too big for Discord")
        #expect(problem(DiscordError.http(status: 404, message: "Unknown Channel")) == "can't find #general — pick the post channel again")
        #expect(problem(DiscordError.http(status: 401, message: "401: Unauthorized")) == "Discord rejected the bot token — check it on the scan page")
        #expect(problem(URLError(.notConnectedToInternet)) == "can't reach Discord")
        #expect(problem(DiscordError.http(status: 502, message: "Bad Gateway")) == "Discord had a hiccup")
        #expect(problem(DiscordError.http(status: 400, message: "Oops")) == "Discord returned 400: Oops")
    }

    @Test func aSlideThatCantBeDrawnIsSkipped() async {
        let poster = SlidePoster(render: { _ in nil }, upload: log.upload, sleep: log.sleep)
        add(.scoreboard, to: poster, policy: .always)
        await poster.drain()
        #expect(!log.events.contains { $0.hasPrefix("upload") })
        #expect(poster.status == .init(text: "Couldn't draw the final scoreboard slide", isProblem: true))
    }

    @Test func aServerErrorOffersRetryWhichPostsThatSlideOnceMore() async {
        let poster = poster()
        log.failUploads = [DiscordError.http(status: 502, message: "Bad Gateway")]
        add(.awardOpened("yapper"), to: poster, policy: .always)
        await poster.drain()
        #expect(poster.status == .init(text: "Couldn't post the “Certified Yapper” announcement slide — Discord had a hiccup",
                                       isProblem: true, canRetry: true))

        // The queue keeps moving.
        add(.awardRevealed("yapper"), to: poster, policy: .always)
        await poster.drain()
        #expect(log.events.last == "upload yapper-winner.png to c1 (17 bytes)")

        poster.retry()
        await poster.drain()
        let uploads = log.events.filter { $0.hasPrefix("upload") }
        #expect(uploads == ["upload yapper-announcement.png to c1 (23 bytes)", "upload yapper-winner.png to c1 (17 bytes)",
                            "upload yapper-announcement.png to c1 (23 bytes)"])
        #expect(poster.status == .init(text: "Posted the “Certified Yapper” announcement slide to #general", isProblem: false))

        // Nothing left to retry.
        poster.retry()
        await poster.drain()
        #expect(log.events.filter { $0.hasPrefix("upload") }.count == 3)
    }

    @Test func otherFailuresDontOfferRetry() async {
        let poster = poster()
        log.failUploads = [DiscordError.http(status: 403, message: "Missing Permissions")]
        add(.awardOpened("yapper"), to: poster, policy: .always)
        await poster.drain()
        #expect(poster.status?.canRetry == false)
    }

    @Test func pausedPostsWaitAndGoInOrderOnResume() async {
        let poster = poster()
        poster.pause()
        add(.awardOpened("yapper"), to: poster, policy: .always)
        add(.awardOpened("weekend"), to: poster, policy: .ask)
        await poster.drain()
        #expect(log.events.isEmpty)
        #expect(poster.prompt == nil)
        #expect(poster.isPaused)
        #expect(poster.status == .init(text: "Paused · 2 waiting", isProblem: false))

        poster.resume()
        #expect(poster.prompt?.slide == .awardOpened("weekend"))
        await poster.drain()
        #expect(log.events.filter { $0.hasPrefix("upload") } == ["upload yapper-announcement.png to c1 (23 bytes)"])
        #expect(!poster.isPaused)
    }

    @Test func aPostInFlightWhenPausedFinishesAndTheRestWait() async {
        let poster = poster()
        log.onUpload = { [poster] in poster.pause() }
        add(.awardOpened("yapper"), to: poster, policy: .always)
        add(.awardOpened("weekend"), to: poster, policy: .always)
        await poster.drain()
        #expect(log.events.filter { $0.hasPrefix("upload") } == ["upload yapper-announcement.png to c1 (23 bytes)"])
        #expect(poster.status == .init(text: "Paused · 1 waiting", isProblem: false))

        log.onUpload = nil
        poster.resume()
        await poster.drain()
        #expect(log.events.last == "upload weekend-announcement.png to c1 (24 bytes)")
    }

    @Test func aNewPostChannelAppliesToSlidesNotYetSent() async {
        let poster = poster()
        poster.pause()
        add(.awardOpened("yapper"), to: poster, policy: .always)
        poster.setChannel(id: "c2", name: "announcements")
        poster.resume()
        await poster.drain()
        #expect(log.events.last == "upload yapper-announcement.png to c2 (23 bytes)")
        #expect(poster.status == .init(text: "Posted the “Certified Yapper” announcement slide to #announcements", isProblem: false))
    }
}
