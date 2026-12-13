import Foundation
import Testing
@testable import DiscordRecapBot

/// Hands out scripted replies to the poller's channel reads and records where each read started.
final class FakeChannel: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<[DiscordMessage], Error>]
    private var _afters: [String] = []
    /// Runs before each reply, e.g. to stop the poller mid-read.
    var onFetch: @Sendable @MainActor () -> Void = {}
    /// Holds every read open this long, to test the final read's time limit.
    var delay: Duration = .zero

    var afters: [String] { lock.withLock { _afters } }

    init(_ replies: [Result<[DiscordMessage], Error>]) {
        self.replies = replies
    }

    var fetch: VotePoller.Fetch {
        { [self] _, after in
            let reply: Result<[DiscordMessage], Error> = lock.withLock {
                _afters.append(after)
                return replies.isEmpty ? .success([]) : replies.removeFirst()
            }
            if delay > .zero { try await Task.sleep(for: delay) }
            await onFetch()
            return try reply.get()
        }
    }
}

@MainActor
struct VotePollerTests {

    let opened = Date(timeIntervalSince1970: 1_767_225_600)

    func id(_ seconds: UInt64) -> String { snowflake(opened, plus: seconds << 22) }

    func message(_ id: String, by author: String = "bob", _ content: String = "alice", bot: Bool = false, type: Int = 0,
                 extra: [String: Any] = [:]) throws -> DiscordMessage {
        var json = messageJSON(id: id, author: author, content: content, extra: extra)
        json["type"] = type
        if bot { json["author"] = ["id": author, "username": author, "bot": true] }
        return try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// A poller whose deliveries land in `delivered`.
    func poller(_ channel: FakeChannel, sleep: @escaping VotePoller.Sleep = { _ in },
                delivered: @escaping ([ChatMessage]) -> Void = { _ in }) -> VotePoller {
        VotePoller(channelID: "c1", channelName: "general", awardID: "yapper", since: opened,
                   fetch: channel.fetch, sleep: sleep, deliver: delivered)
    }

    @Test func readsFromWhenTheTileOpenedAndDeliversOldestFirst() async throws {
        let channel = FakeChannel([.success([try message(id(3), by: "carl"), try message(id(1), by: "bob")])])
        var delivered: [ChatMessage] = []
        let poller = poller(channel) { delivered += $0 }

        let wait = await poller.poll()

        #expect(channel.afters == [Snowflake.id(for: opened)])
        #expect(delivered.map(\.authorID) == ["bob", "carl"])
        #expect(delivered.first?.date == Snowflake.date(from: id(1)))
        #expect(wait == VotePoller.interval)
        #expect(poller.messagesRead == 2)
    }

    @Test func eachReadStartsAfterTheNewestMessageSeen() async throws {
        let channel = FakeChannel([.success([try message(id(5)), try message(id(2))]), .success([])])
        let poller = poller(channel)

        await poller.poll()
        await poller.poll()

        #expect(channel.afters == [Snowflake.id(for: opened), id(5)])
    }

    @Test func botsAndSystemMessagesAreSkippedButStillMoveTheCursor() async throws {
        let channel = FakeChannel([
            .success([try message(id(1), by: "robo", bot: true), try message(id(2), by: "sys", type: 7), try message(id(3), type: 19)]),
            .success([]),
        ])
        var delivered: [ChatMessage] = []
        let poller = poller(channel) { delivered += $0 }

        await poller.poll()
        await poller.poll()

        #expect(delivered.map(\.id) == [id(3)])
        #expect(poller.messagesRead == 1)
        #expect(channel.afters.last == id(3))
    }

    @Test func voterNamesPreferServerNicknameThenDisplayName() async throws {
        let channel = FakeChannel([.success([
            try message(id(1), by: "a", extra: ["author": ["id": "a", "username": "a_1", "global_name": "Ann"], "member": ["nick": "Annie"]]),
            try message(id(2), by: "b", extra: ["author": ["id": "b", "username": "b_1", "global_name": "Bea"]]),
            try message(id(3), by: "c", extra: ["author": ["id": "c", "username": "c_1"]]),
        ])])
        var delivered: [ChatMessage] = []
        let poller = poller(channel) { delivered += $0 }

        await poller.poll()

        #expect(delivered.map(\.authorName) == ["Annie", "Bea", "c_1"])
    }

    @Test func aFailedReadBacksOffAndKeepsTheCursor() async throws {
        let channel = FakeChannel([
            .failure(DiscordError.http(status: 429, message: "slow down")),
            .failure(URLError(.notConnectedToInternet)),
            .success([try message(id(1))]),
        ])
        let poller = poller(channel)

        let first = await poller.poll()
        let second = await poller.poll()
        #expect(poller.error != nil)
        let third = await poller.poll()

        #expect(first == .seconds(4))
        #expect(second == .seconds(8))
        #expect(third == VotePoller.interval)
        #expect(poller.error == nil)
        #expect(channel.afters == [Snowflake.id(for: opened), Snowflake.id(for: opened), Snowflake.id(for: opened)])
    }

    @Test func backOffTopsOutAtThirtySeconds() async {
        let channel = FakeChannel((0..<6).map { _ in .failure(URLError(.timedOut)) })
        let poller = poller(channel)
        var waits: [Duration] = []
        for _ in 0..<6 { waits.append(await poller.poll()) }
        #expect(waits.last == .seconds(30))
    }

    @Test func theLoopSleepsBetweenReadsAndSurvivesErrors() async throws {
        let channel = FakeChannel([.failure(URLError(.timedOut)), .success([try message(id(1))]), .success([])])
        let sleeps = SleepLog(cancelAfter: 3)
        var delivered: [ChatMessage] = []
        let poller = poller(channel, sleep: sleeps.sleep) { delivered += $0 }

        await poller.run()

        #expect(sleeps.durations == [.seconds(4), VotePoller.interval, VotePoller.interval])
        #expect(delivered.count == 1)
        #expect(channel.afters.count == 3)
    }

    @Test func stoppingDropsAReadThatWasInFlightAndEndsTheLoop() async throws {
        let channel = FakeChannel([.success([try message(id(1))])])
        var delivered: [ChatMessage] = []
        let poller = poller(channel) { delivered += $0 }
        channel.onFetch = { poller.stop() }

        await poller.run()

        #expect(delivered.isEmpty)
        #expect(poller.state == .stopped)
        #expect(channel.afters.count == 1)
    }

    @Test func finishingReadsOnceMoreSoLastSecondVotesCount() async throws {
        let channel = FakeChannel([.success([try message(id(1))]), .success([try message(id(9), by: "carl")])])
        var delivered: [ChatMessage] = []
        let poller = poller(channel, sleep: { _ in try await Task.sleep(for: .seconds(60)) }) { delivered += $0 }
        await poller.poll()

        await poller.finish()

        #expect(delivered.map(\.authorID) == ["bob", "carl"])
        #expect(channel.afters.last == id(1))
        #expect(poller.state == .stopped)
    }

    @Test func finishingShowsWhileTheLastReadIsInFlightSoTheStageCanSayRevealing() async throws {
        let channel = FakeChannel([.success([])])
        let poller = poller(channel, sleep: { _ in try await Task.sleep(for: .seconds(60)) })
        var stateDuringRead: VotePoller.State?
        channel.onFetch = { stateDuringRead = poller.state }

        await poller.finish()

        #expect(stateDuringRead == .finishing)
        #expect(poller.state == .stopped)
    }

    @Test func finishingGivesUpOnASlowReadSoTheRevealIsntHeldUp() async throws {
        let channel = FakeChannel([.success([try message(id(1))])])
        channel.delay = .seconds(60)
        var delivered: [ChatMessage] = []
        let poller = poller(channel, sleep: { _ in }) { delivered += $0 }

        await poller.finish()

        #expect(delivered.isEmpty)
        #expect(poller.state == .stopped)
    }

    // MARK: Status line

    @Test func statusCountsMessagesRead() async throws {
        let channel = FakeChannel([.success([try message(id(1))])])
        let poller = poller(channel)
        #expect(poller.status.text == "Listening in #general · 0 messages read")
        await poller.poll()
        #expect(poller.status.text == "Listening in #general · 1 message read")
        #expect(poller.status.isProblem == false)
        #expect(poller.status.note == nil)
    }

    @Test func statusExplainsMissingPermissions() async {
        let channel = FakeChannel([.failure(DiscordError.http(status: 403, message: "Missing Access"))])
        let poller = poller(channel)
        await poller.poll()
        #expect(poller.status.text == "Can't read #general — the bot needs View Channel + Read Message History there")
        #expect(poller.status.isProblem)
    }

    @Test func statusSaysWhenDiscordCantBeReached() async {
        let channel = FakeChannel([.failure(URLError(.notConnectedToInternet))])
        let poller = poller(channel)
        await poller.poll()
        #expect(poller.status.text == "Can't reach Discord — trying again")
        #expect(poller.status.isProblem)
    }

    @Test func emptyMessagesMeanTheMessageContentIntentIsOff() async throws {
        let channel = FakeChannel([.success([try message(id(1), ""), try message(id(2), "alice")])])
        let poller = poller(channel)
        await poller.poll()
        #expect(poller.status.note?.contains("Message Content Intent") == true)
    }
}

/// Records the poller's sleeps without waiting, and cancels the loop after a set number.
final class SleepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _durations: [Duration] = []
    private let cancelAfter: Int
    var durations: [Duration] { lock.withLock { _durations } }

    init(cancelAfter: Int) { self.cancelAfter = cancelAfter }

    var sleep: VotePoller.Sleep {
        { [self] duration in
            let count = lock.withLock { _durations.append(duration); return _durations.count }
            if count >= cancelAfter { throw CancellationError() }
        }
    }
}

/// Chat votes reaching the show.
struct ShowChatTests {

    let game = AwardShowTests()

    func chat(_ author: String, _ content: String, at seconds: Double) -> ChatMessage {
        ChatMessage(id: "\(Int(seconds))", authorID: author, authorName: author.capitalized, content: content, date: game.at(seconds))
    }

    @Test func chatVotesCountOnlyForTheAwardTheyWereReadFor() {
        var session = ShowSession(show: game.show(), haikus: [])
        session.selectAndOpenVoting("yapper")

        let counted = session.receive([chat("bob", "alice", at: 0), chat("carl", "<@!bob>", at: 1), chat("eve", "lol", at: 2)],
                                      for: "yapper")
        let stale = session.receive([chat("dana", "alice", at: 3)], for: "weekend")

        #expect(counted == 2)
        #expect(stale == 0)
        #expect(session.show.votes == ["bob": "alice", "carl": "bob"])
    }

    @Test func knowsWhichChangesRevealTheAwardTakingPredictions() {
        var session = ShowSession(show: game.show(), haikus: [])
        #expect(session.reveals { $0.advance() } == false)
        session.selectAndOpenVoting("yapper")
        #expect(session.reveals { $0.advance() })
        #expect(session.reveals { $0.reveal() })
        #expect(session.reveals { $0.backToGrid() } == false)
        #expect(session.reveals { $0.startFinale() } == false)
        session.reveal()
        #expect(session.reveals { $0.advance() } == false)
    }
}
