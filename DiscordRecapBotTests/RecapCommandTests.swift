import Foundation
import Testing
@testable import DiscordRecapBot

/// The `!recap` command: which messages ask for a recap, the Release recaps switch, and the bot answering in the channel.
@MainActor
struct RecapCommandTests {

    let released = Date(timeIntervalSince1970: 1_797_000_000)

    func id(_ seconds: UInt64) -> String { snowflake(released, plus: (seconds * 1000) << 22) }

    func message(_ id: String, by author: String = "alice", _ content: String = "!recap", bot: Bool = false,
                 type: Int = 0) throws -> DiscordMessage {
        var json = messageJSON(id: id, author: author, content: content)
        json["type"] = type
        json["author"] = ["id": author, "username": author, "global_name": author.capitalized, "bot": bot]
        return try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    // MARK: Matching

    @Test func matchesBangRecapAloneIgnoringCaseAndSpaces() {
        #expect(RecapCommand.matches("!recap"))
        #expect(RecapCommand.matches("  !Recap \n"))
        #expect(RecapCommand.matches("!RECAP"))
        #expect(!RecapCommand.matches("!recap please"))
        #expect(!RecapCommand.matches("recap"))
        #expect(!RecapCommand.matches("show me !recap"))
        #expect(!RecapCommand.matches("!recaps"))
        #expect(!RecapCommand.matches(""))
    }

    // MARK: The Release switch

    @Test func offByDefaultAndNeedsAChannelToPoll() {
        var release = RecapRelease()
        #expect(release.isReleased == false)
        #expect(release.pollingChannelID == nil)

        release.setReleased(true, now: released)
        #expect(release.pollingChannelID == nil) // No channel picked yet.

        release.setChannel("c1", now: released)
        #expect(release.pollingChannelID == "c1")

        release.setReleased(false, now: released)
        #expect(release.pollingChannelID == nil)
    }

    @Test func releasingStartsTheCursorNowSoOldRequestsArentAnswered() {
        var release = RecapRelease()
        release.setChannel("c1", now: released)
        #expect(release.cursor == nil)

        release.setReleased(true, now: released)
        #expect(release.cursor == Snowflake.id(for: released))

        // Picking another channel while released starts afresh there.
        release.setChannel("c2", now: released.addingTimeInterval(30))
        #expect(release.cursor == Snowflake.id(for: released.addingTimeInterval(30)))
    }

    @Test func resumingPicksUpFromTheSavedCursorButNotTooFarBack() {
        var release = RecapRelease(isReleased: true, channelID: "c1", cursor: id(5))
        // Reopened ten minutes later: answers what was asked while the app was closed.
        #expect(release.startCursor(now: released.addingTimeInterval(600)) == id(5))
        // Reopened a day later: only the last hour.
        let dayLater = released.addingTimeInterval(86_400)
        #expect(release.startCursor(now: dayLater) == Snowflake.id(for: dayLater.addingTimeInterval(-RecapCommand.resumeWindow)))
        release.cursor = nil
        #expect(release.startCursor(now: dayLater) == Snowflake.id(for: dayLater))
    }

    @Test func releaseSettingsAreSavedPerServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.recapRelease(guildID: "g1") == RecapRelease())
        let release = RecapRelease(isReleased: true, channelID: "c1", cursor: "123")
        try store.saveRecapRelease(release, guildID: "g1")
        #expect(store.recapRelease(guildID: "g1") == release)
        #expect(store.recapRelease(guildID: "g2") == RecapRelease())
    }

    // MARK: Reading requests

    @Test func takesOnlyRecapRequestsFromPeopleOldestFirst() throws {
        var inbox = RecapInbox(cursor: id(0))
        let requests = inbox.take([
            try message(id(4), by: "bob"),
            try message(id(1), by: "alice"),
            try message(id(2), by: "carl", "lol"),
            try message(id(3), by: "robo", bot: true),
            try message(id(5), by: "sys", type: 7),
            try message(id(6), by: "dana", type: 19),
        ])
        #expect(requests.map(\.userID) == ["alice", "bob", "dana"])
        #expect(requests.first?.messageID == id(1))
        #expect(requests.first?.name == "Alice")
        #expect(requests.first?.date == Snowflake.date(from: id(1)))
        #expect(inbox.cursor == id(6))
    }

    @Test func theBotsOwnRepliesAreIgnored() throws {
        var inbox = RecapInbox(cursor: id(0), selfID: "me")
        let requests = inbox.take([try message(id(1), by: "me", "!recap", bot: true), try message(id(2), by: "me")])
        #expect(requests.isEmpty)
        #expect(inbox.cursor == id(2))
    }

    @Test func eachMessageIsTakenOnce() throws {
        var inbox = RecapInbox(cursor: id(0))
        let first = inbox.take([try message(id(1))])
        // Discord hands back a message already seen, e.g. a read that overlapped.
        let again = inbox.take([try message(id(1)), try message(id(0), by: "bob")])
        #expect(first.count == 1)
        #expect(again.isEmpty)
        #expect(inbox.cursor == id(1))
    }

    @Test func emptyMessagesAreCountedForTheMessageContentNote() throws {
        var inbox = RecapInbox(cursor: id(0))
        _ = inbox.take([try message(id(1), ""), try message(id(2), "hi")])
        #expect(inbox.emptyMessages == 1)
    }

    @Test func onePersonGetsOneReplyAMinute() throws {
        var inbox = RecapInbox(cursor: id(0))
        let first = RecapRequest(messageID: id(1), userID: "alice", name: "Alice", date: released)
        let spam = RecapRequest(messageID: id(2), userID: "alice", name: "Alice", date: released.addingTimeInterval(20))
        let other = RecapRequest(messageID: id(3), userID: "bob", name: "Bob", date: released.addingTimeInterval(21))
        let later = RecapRequest(messageID: id(4), userID: "alice", name: "Alice", date: released.addingTimeInterval(61))
        let answers = [first, spam, other, later].map { inbox.allow($0) }
        #expect(answers == [true, false, true, true])
    }

    // MARK: Answering

    func recap(_ userID: String) -> PersonalRecap? {
        userID == "alice" ? PersonalRecap(userID: "alice", name: "Alice", serverName: "Test") : nil
    }

    func responder(_ channel: FakeChannel, sent: SentAnswers, cursor: String? = nil, saved: CursorLog = CursorLog(),
                   sleep: @escaping VotePoller.Sleep = { _ in }) -> RecapResponder {
        RecapResponder(channelID: "c1", channelName: "recaps", cursor: cursor ?? id(0), fetch: channel.fetch,
                       recap: recap, send: sent.send, saveCursor: saved.save, sleep: sleep)
    }

    @Test func repliesWithTheSlideOrAFriendlyNoRecapAndLogsEach() async throws {
        let channel = FakeChannel([.success([try message(id(1), by: "alice"), try message(id(2), by: "bob")])])
        let sent = SentAnswers()
        let saved = CursorLog()
        let responder = responder(channel, sent: sent, saved: saved)

        await responder.poll()

        #expect(channel.afters == [id(0)])
        #expect(sent.answers == [
            .init(channelID: "c1", replyTo: id(1), answer: .slide(PersonalRecap(userID: "alice", name: "Alice", serverName: "Test"))),
            .init(channelID: "c1", replyTo: id(2), answer: .text(RecapCommand.noRecapReply)),
        ])
        #expect(responder.log.map(\.name) == ["Bob", "Alice"]) // Newest first.
        #expect(responder.log.map(\.outcome) == [.noRecap, .sent])
        #expect(saved.cursors == [id(2)])
    }

    @Test func theNoRecapReplyDoesntSayWhy() {
        #expect(RecapCommand.noRecapReply == "No recap for you this year — not enough activity in 2026.")
    }

    @Test func eachReadStartsAfterTheNewestMessageAndAnswersOnce() async throws {
        let channel = FakeChannel([.success([try message(id(3))]), .success([try message(id(3))]), .success([])])
        let sent = SentAnswers()
        let responder = responder(channel, sent: sent)

        await responder.poll()
        await responder.poll()
        await responder.poll()

        #expect(channel.afters == [id(0), id(3), id(3)])
        #expect(sent.answers.count == 1)
    }

    @Test func spamWithinTheCooldownIsLoggedButNotAnswered() async throws {
        let channel = FakeChannel([.success([try message(id(1)), try message(id(5)), try message(id(70))])])
        let sent = SentAnswers()
        let responder = responder(channel, sent: sent)

        await responder.poll()

        #expect(sent.answers.map(\.replyTo) == [id(1), id(70)])
        #expect(responder.log.map(\.outcome) == [.sent, .cooldown, .sent])
    }

    @Test func aFailedReplyIsLoggedAndTheNextStillGoes() async throws {
        let channel = FakeChannel([.success([try message(id(1), by: "alice"), try message(id(2), by: "bob")]), .success([])])
        let sent = SentAnswers(failing: [id(1)])
        let responder = responder(channel, sent: sent)

        await responder.poll()
        let wait = await responder.poll()

        #expect(sent.answers.map(\.replyTo) == [id(2)])
        #expect(responder.log.last?.outcome == .failed("the bot needs Send Messages + Attach Files in #recaps"))
        #expect(responder.log.first?.outcome == .noRecap)
        #expect(wait == VotePoller.interval)
        #expect(responder.isRunning)
    }

    @Test func stoppingDropsRepliesNotYetSent() async throws {
        let channel = FakeChannel([.success([try message(id(1), by: "alice"), try message(id(2), by: "bob")])])
        let sent = SentAnswers()
        let responder = responder(channel, sent: sent)
        sent.onSend = { responder.stop() }

        await responder.run()

        #expect(sent.answers.map(\.replyTo) == [id(1)])
        #expect(!responder.isRunning)
        #expect(channel.afters.count == 1)
    }

    @Test func stoppingDropsAReadInFlight() async throws {
        let channel = FakeChannel([.success([try message(id(1))])])
        let sent = SentAnswers()
        let responder = responder(channel, sent: sent)
        channel.onFetch = { responder.stop() }

        await responder.run()

        #expect(sent.answers.isEmpty)
        #expect(responder.log.isEmpty)
    }

    @Test func aFailedReadBacksOffAndTheStatusSaysWhy() async throws {
        let channel = FakeChannel([.failure(DiscordError.http(status: 403, message: "Missing Access")), .success([])])
        let responder = responder(channel, sent: SentAnswers())

        let wait = await responder.poll()

        #expect(wait == .seconds(4))
        #expect(responder.status.text == "Can't read #recaps — the bot needs View Channel + Read Message History there")
        #expect(responder.status.isProblem)
        await responder.poll()
        #expect(responder.status.text == "Listening in #recaps · 0 requests answered")
        #expect(channel.afters == [id(0), id(0)])
    }

    @Test func statusCountsAnswersAndNotesMissingMessageContent() async throws {
        let channel = FakeChannel([.success([try message(id(1)), try message(id(2), by: "bob", "")])])
        let responder = responder(channel, sent: SentAnswers())
        await responder.poll()
        #expect(responder.status.text == "Listening in #recaps · 1 request answered")
        #expect(responder.status.note?.contains("Message Content Intent") == true)
    }

    @Test func theLogKeepsTheLatestTwenty() async throws {
        let messages = try (1...25).map { try message(id(UInt64($0) * 100), by: "u\($0)") }
        let channel = FakeChannel([.success(messages)])
        let responder = responder(channel, sent: SentAnswers())
        await responder.poll()
        #expect(responder.log.count == RecapResponder.logLimit)
        #expect(responder.log.first?.name == "U25")
    }
}

/// Records the responder's replies, failing the ones asked to with a 403.
final class SentAnswers: @unchecked Sendable {
    struct Sent: Equatable {
        var channelID: String
        var replyTo: String
        var answer: RecapResponder.Answer
    }

    private let lock = NSLock()
    private var _answers: [Sent] = []
    private let failing: Set<String>
    /// Runs after each reply goes, e.g. to turn the switch off mid-batch.
    var onSend: @MainActor () -> Void = {}

    var answers: [Sent] { lock.withLock { _answers } }

    init(failing: Set<String> = []) { self.failing = failing }

    var send: RecapResponder.Send {
        { [self] channelID, replyTo, answer in
            if failing.contains(replyTo) { throw DiscordError.http(status: 403, message: "Missing Permissions") }
            lock.withLock { _answers.append(Sent(channelID: channelID, replyTo: replyTo, answer: answer)) }
            onSend()
        }
    }
}

/// Records each cursor the responder saves.
final class CursorLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _cursors: [String] = []
    var cursors: [String] { lock.withLock { _cursors } }
    var save: (String) -> Void { { [self] cursor in lock.withLock { _cursors.append(cursor) } } }
}
