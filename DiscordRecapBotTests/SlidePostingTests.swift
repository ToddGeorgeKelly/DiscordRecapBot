import Foundation
import Testing
@testable import DiscordRecapBot

/// Which stage moments become posted slides, the per-server posting setting, and the host's Ask-each-time queue.
struct SlidePostingTests {

    let game = AwardShowTests()
    let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    func haiku(_ id: String, by author: String = "Alice") -> Haiku.Found {
        Haiku.Found(messageID: id, lines: ["a", "b", "c"], author: author, authorID: "alice", channel: "#general", date: .now)
    }

    func session(haikus: [Haiku.Found] = []) -> ShowSession {
        ShowSession(show: game.show(), haikus: haikus)
    }

    /// The slides `change` puts up, starting from `session`.
    func slides(_ session: inout ShowSession, _ change: (inout ShowSession) -> Void) -> [Slide] {
        let before = session
        change(&session)
        return Slide.changes(from: before, to: session)
    }

    // MARK: Setting

    @Test func postingPolicyIsSavedPerServerAndDefaultsToAsk() throws {
        try store.save(ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .now, rangeEnd: .now))
        #expect(store.postingPolicy(guildID: "g1") == .ask)

        try store.savePostingPolicy(.always, guildID: "g1")
        #expect(store.postingPolicy(guildID: "g1") == .always)
        #expect(store.postingPolicy(guildID: "g2") == .ask)
        try store.savePostingPolicy(.never, guildID: "g2")
        #expect(store.postingPolicy(guildID: "g2") == .never)

        try store.savePostingPolicy(.ask, guildID: "g1")
        #expect(store.postingPolicy(guildID: "g1") == .ask)
        #expect(store.savedServers().map(\.guildID) == ["g1"])
    }

    @Test func postingAnimatedImagesIsSavedPerServerAndDefaultsToOff() throws {
        #expect(!store.postsAnimatedImages(guildID: "g1"))
        try store.savePostsAnimatedImages(true, guildID: "g1")
        #expect(store.postsAnimatedImages(guildID: "g1"))
        #expect(!store.postsAnimatedImages(guildID: "g2"))
        try store.savePostsAnimatedImages(false, guildID: "g1")
        #expect(!store.postsAnimatedImages(guildID: "g1"))
    }

    // MARK: Which slides

    @Test func openingAnAwardPostsItsAnnouncementAndRevealingPostsTheWinner() {
        var session = session()
        #expect(slides(&session) { $0.selectAndOpenVoting("yapper") } == [.awardOpened("yapper")])
        #expect(slides(&session) { _ = $0.enterPrediction(voterID: "bob", text: "alice") } == [])
        #expect(slides(&session) { $0.reveal() } == [.awardRevealed("yapper")])
        #expect(slides(&session) { $0.backToGrid() } == [])
        // Zooming back into a revealed award isn't a new slide.
        #expect(slides(&session) { $0.selectAndOpenVoting("yapper") } == [])
    }

    @Test func runningAnAwardAgainOnItsScreenAnnouncesItAgainWhenVotingOpens() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.reveal()
        #expect(slides(&session) { $0.runAgain("yapper") } == [], "votes are closed until Open Voting")
        #expect(slides(&session) { $0.openVoting() } == [.awardOpened("yapper")])
    }

    @Test func finalePostsEachHaikuThenTheScoreboard() {
        var session = session(haikus: [haiku("h1"), haiku("h2")])
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        session.backToGrid()
        session.toggleHaiku("h2")
        session.toggleHaiku("h1")
        #expect(slides(&session) { $0.startFinale() } == [.haiku("h2")])
        #expect(slides(&session) { $0.advance() } == [.haiku("h1")])
        #expect(slides(&session) { $0.advance() } == [.scoreboard])
        #expect(slides(&session) { $0.advance() } == [])
    }

    @Test func aFinaleWithNoHaikusGoesStraightToTheScoreboardSlide() {
        var session = session()
        session.selectAndOpenVoting("yapper")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        #expect(slides(&session) { $0.startFinale() } == [.scoreboard])
    }

    @Test func withNoVotesTheFinaleOffersNoScoreboardSlide() {
        var session = session(haikus: [haiku("h1")])
        session.toggleHaiku("h1")
        #expect(slides(&session) { $0.startFinale() } == [.haiku("h1")])
        #expect(slides(&session) { $0.advance() } == [])

        var empty = self.session()
        #expect(slides(&empty) { $0.startFinale() } == [], "the wrap screen isn't posted")
        #expect(empty.isWrapScreen)
    }

    @Test func postsDescribeTheirSlide() {
        var session = session(haikus: [haiku("h1", by: "Dana")])
        session.selectAndOpenVoting("yapper")
        let opened = SlidePost(id: 0, slide: .awardOpened("yapper"), session: session, channelID: "c1", channelName: "general")
        #expect(opened.title == "the “Certified Yapper” announcement slide")
        #expect(opened.prompt == "Post the “Certified Yapper” announcement slide to #general?")
        #expect(opened.filename == "yapper-announcement.png")
        #expect(opened.content.contains("Certified Yapper"))

        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        let winner = SlidePost(id: 1, slide: .awardRevealed("yapper"), session: session, channelID: "c1", channelName: "general")
        #expect(winner.title == "the “Certified Yapper” winner slide")
        #expect(winner.filename == "yapper-winner.png")
        #expect(winner.content.contains("Alice"))
        #expect(winner.content.contains("Bob"))

        let haiku = SlidePost(id: 2, slide: .haiku("h1"), session: session, channelID: "c1", channelName: "general")
        #expect(haiku.title == "Dana’s haiku slide")
        #expect(haiku.filename == "haiku-h1.png")
        let scores = SlidePost(id: 3, slide: .scoreboard, session: session, channelID: "c1", channelName: "general")
        #expect(scores.title == "the final scoreboard slide")
        #expect(scores.filename == "scoreboard.png")
    }

    // MARK: Queue

    func add(_ slide: Slide, to queue: inout SlideQueue, policy: PostingPolicy = .ask) {
        queue.add(slide, session: session(), channelID: "c1", channelName: "general", policy: policy)
    }

    @Test func askingHoldsEachPostForTheHostInOrder() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.awardOpened("weekend"), to: &queue)
        #expect(queue.prompt?.slide == .awardOpened("yapper"))
        #expect(queue.waiting.count == 2)
        #expect(queue.takeReady() == nil)

        #expect(queue.decide(.post) == nil)
        #expect(queue.prompt?.slide == .awardOpened("weekend"))
        #expect(queue.decide(.skip) == nil)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady()?.slide == .awardOpened("yapper"))
        #expect(queue.takeReady() == nil)
    }

    @Test func alwaysAndNeverSkipTheQuestion() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue, policy: .never)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady() == nil)
        add(.awardRevealed("yapper"), to: &queue, policy: .always)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady()?.slide == .awardRevealed("yapper"))
    }

    @Test func alwaysPostSendsThisAndEveryWaitingPostAndChangesTheSetting() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.awardOpened("weekend"), to: &queue)
        #expect(queue.decide(.alwaysPost) == .always)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady()?.slide == .awardOpened("yapper"))
        #expect(queue.takeReady()?.slide == .awardOpened("weekend"))
    }

    @Test func neverPostDropsThisAndEveryWaitingPostAndChangesTheSetting() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.awardOpened("weekend"), to: &queue)
        #expect(queue.decide(.neverPost) == .never)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady() == nil)
    }

    @Test func switchingTheSettingSettlesWhatsWaiting() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        queue.apply(.ask)
        #expect(queue.prompt != nil)
        queue.apply(.always)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady()?.slide == .awardOpened("yapper"))
        add(.awardOpened("weekend"), to: &queue)
        queue.apply(.never)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady() == nil)
    }

    @Test func anAnnouncementStillWaitingIsDroppedOnceThatAwardIsRevealed() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.awardRevealed("yapper"), to: &queue)
        #expect(queue.waiting.map(\.slide) == [.awardRevealed("yapper")])
    }

    @Test func eachSlideIsOfferedOnceUntilItsAwardRunsAgain() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        queue.decide(.skip)
        // Left early and reopened: same announcement, not asked again.
        add(.awardOpened("yapper"), to: &queue)
        #expect(queue.prompt == nil)
        add(.haiku("h1"), to: &queue)
        queue.decide(.skip)
        add(.haiku("h1"), to: &queue)
        #expect(queue.prompt == nil)

        add(.awardRevealed("yapper"), to: &queue)
        queue.decide(.skip)
        // Run again after the reveal: both slides are new again.
        add(.awardOpened("yapper"), to: &queue)
        #expect(queue.prompt?.slide == .awardOpened("yapper"))
        queue.decide(.skip)
        add(.awardRevealed("yapper"), to: &queue)
        #expect(queue.prompt?.slide == .awardRevealed("yapper"))
    }

    @Test func aRunAgainRevealedWithoutOpeningVotingIsOfferedAgain() {
        var queue = SlideQueue()
        add(.awardRevealed("yapper"), to: &queue)
        queue.decide(.skip)
        // Run again, then revealed straight away: no announcement in between, but it's a new reveal.
        add(.awardRevealed("yapper"), to: &queue)
        #expect(queue.prompt?.slide == .awardRevealed("yapper"))
    }

    @Test func aNumberRoundsPostsAskForTheNumberAndShowTheScores() {
        var session = session()
        session.selectAndOpenVoting("yapper", mode: .number)
        let opened = SlidePost(id: 0, slide: .awardOpened("yapper"), session: session, channelID: "c1", channelName: "general")
        #expect(opened.content == "🗣️ **Certified Yapper** — Most messages sent. Number round: How many messages did the winner send? "
            + "Post your guess — closest three score 3, 2, and 1!")
        session.enterPrediction(voterID: "bob", text: "45")
        session.reveal()
        let winner = SlidePost(id: 1, slide: .awardRevealed("yapper"), session: session, channelID: "c1", channelName: "general")
        #expect(winner.content == "🗣️ **Certified Yapper** goes to **Alice**!\nThe number: **50**\n🎯 Bob 3")
    }

    @Test func theScoreboardIsOfferedAgainAfterMoreAwardsAreRevealed() {
        var queue = SlideQueue()
        add(.scoreboard, to: &queue)
        queue.decide(.skip)
        add(.scoreboard, to: &queue)
        #expect(queue.prompt == nil)
        add(.awardRevealed("weekend"), to: &queue)
        queue.decide(.skip)
        add(.scoreboard, to: &queue)
        #expect(queue.prompt?.slide == .scoreboard)
    }

    // MARK: Pause

    @Test func pausingHidesThePromptAndHoldsClearedPosts() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        queue.isPaused = true
        #expect(queue.prompt == nil)
        add(.awardOpened("weekend"), to: &queue)
        add(.haiku("h1"), to: &queue, policy: .always)
        #expect(queue.prompt == nil)
        #expect(queue.takeReady() == nil)
        #expect(queue.unsent == 3)

        queue.isPaused = false
        #expect(queue.prompt?.slide == .awardOpened("yapper"))
        #expect(queue.takeReady()?.slide == .haiku("h1"))
        queue.decide(.post)
        queue.decide(.post)
        #expect(queue.takeReady()?.slide == .awardOpened("yapper"))
        #expect(queue.takeReady()?.slide == .awardOpened("weekend"))
        #expect(queue.unsent == 0)
    }

    @Test func aRevealDropsItsHeldAnnouncementWhilePaused() {
        var queue = SlideQueue()
        queue.isPaused = true
        add(.awardOpened("yapper"), to: &queue, policy: .always)
        add(.awardRevealed("yapper"), to: &queue, policy: .always)
        queue.isPaused = false
        #expect(queue.takeReady()?.slide == .awardRevealed("yapper"))
        #expect(queue.takeReady() == nil)
    }

    @Test func switchingToAskWhilePausedAsksAboutEverythingUnsentInOrder() {
        var queue = SlideQueue()
        queue.isPaused = true
        add(.awardOpened("yapper"), to: &queue, policy: .always)
        add(.awardOpened("weekend"), to: &queue, policy: .ask)
        queue.apply(.ask)
        queue.isPaused = false
        #expect(queue.takeReady() == nil)
        #expect(queue.waiting.map(\.slide) == [.awardOpened("yapper"), .awardOpened("weekend")])
    }

    // MARK: Post channel

    @Test func changingThePostChannelMovesEveryUnsentPost() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.haiku("h1"), to: &queue, policy: .always)
        queue.retarget(channelID: "c2", channelName: "announcements")
        #expect(queue.prompt?.prompt == "Post the “Certified Yapper” announcement slide to #announcements?")
        let ready = queue.takeReady()
        #expect(ready?.channelID == "c2")
        #expect(ready?.channelName == "announcements")
    }

    @Test func clearingThePostChannelDropsEveryUnsentPost() {
        var queue = SlideQueue()
        add(.awardOpened("yapper"), to: &queue)
        add(.haiku("h1"), to: &queue, policy: .always)
        queue.retarget(channelID: nil, channelName: "")
        #expect(queue.prompt == nil)
        #expect(queue.takeReady() == nil)
    }

    // MARK: Server Mosts

    func mostsSession() -> ShowSession {
        ShowSession(show: game.show(mosts: game.twoMosts), haikus: [])
    }

    @Test func openingAServerMostsTilePostsOnlyItsReveal() {
        var session = mostsSession()
        #expect(slides(&session) { $0.selectAndOpenVoting("mosts-busiestDay") } == [.awardRevealed("mosts-busiestDay")])
        #expect(slides(&session) { $0.backToGrid() } == [])
        #expect(slides(&session) { $0.selectAndOpenVoting("mosts-busiestDay") } == [], "zooming back in isn't a new slide")
        #expect(slides(&session) { $0.runAgain("mosts-busiestDay") } == [], "it's still up on stage")
        session.backToGrid()
        session.runAgain("mosts-busiestDay")
        #expect(slides(&session) { $0.selectAndOpenVoting("mosts-busiestDay") } == [.awardRevealed("mosts-busiestDay")])
    }

    @Test func aServerMostsPostDescribesItsSlide() {
        var session = mostsSession()
        session.selectAndOpenVoting("mosts-busiestDay")
        let post = SlidePost(id: 0, slide: .awardRevealed("mosts-busiestDay"), session: session, channelID: "c1", channelName: "general")
        #expect(post.title == "the “Busiest day” slide")
        #expect(post.prompt == "Post the “Busiest day” slide to #general?")
        #expect(post.filename == "mosts-busiestDay.png")
        #expect(post.content == "\(ServerMosts.Stat.busiestDay.emoji) **Busiest day**: **2026-03-03** (900 messages)")
        #expect(Slide.awardRevealed("mosts-busiestDay").settle == .seconds(1), "no drumroll to wait out")
        #expect(Slide.awardRevealed("yapper").settle == .seconds(8))
    }

    @Test func aServerMostsRevealIsOfferedAgainAfterARunAgainAndLeavesTheScoreboardAlone() {
        var queue = SlideQueue()
        add(.scoreboard, to: &queue)
        queue.decide(.skip)
        add(.awardRevealed("mosts-topWords"), to: &queue)
        queue.decide(.skip)
        // There's no announcement to mark a new round, so each reveal is new.
        add(.awardRevealed("mosts-topWords"), to: &queue)
        #expect(queue.prompt?.slide == .awardRevealed("mosts-topWords"))
        queue.decide(.skip)
        add(.scoreboard, to: &queue)
        #expect(queue.prompt == nil, "nobody scored, so the scoreboard hasn't changed")
    }
}
