import Foundation
import Testing
@testable import DiscordRecapBot

/// The full chart after a reveal: every person with a number on the award's board, as bars.
struct FullChartTests {

    let game = AwardShowTests()

    @Test func barsAreTheWinnersThenEveryoneElseBestFirst() {
        let show = AwardShow(boards: [
            game.board("messages", [("alice", 50), ("bob", 30), ("carl", 30), ("dana", 4), ("eve", 0)]),
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host")
        let chart = show.chart(for: "yapper")
        #expect(chart?.bars.map(\.id) == ["alice", "bob", "carl", "dana"], "nobody at zero")
        #expect(chart?.bars.map(\.isWinner) == [true, false, false, false])
        #expect(chart?.bars.map(\.valueText) == ["50", "30", "30", "4"])
        #expect(chart?.bars.first?.label == "Alice")
        #expect(chart?.more == 0)
        #expect(chart?.caption == "Most messages sent")
    }

    @Test func tiedWinnersAreAllHighlighted() {
        let chart = game.show().chart(for: "weekend")
        #expect(chart?.bars.map(\.id) == ["bob", "carl", "alice"])
        #expect(chart?.bars.map(\.isWinner) == [true, true, false])
    }

    @Test func leastAwardsGoFromTheBottomUp() {
        let chart = game.show().chart(for: "few_words")
        // Bob and Carl tie at 3 for shortest; Dana's 0 doesn't count on a "least" board.
        #expect(chart?.bars.map(\.id) == ["bob", "carl", "alice"])
        #expect(chart?.bars.map(\.isWinner) == [true, true, false])
    }

    @Test func hiddenAndCappedPeopleAreLeftOut() {
        let boards = [
            game.board("messages", [("alice", 50), ("bob", 30), ("carl", 20)]),
            game.board("weekend", [("alice", 9), ("bob", 5), ("carl", 1)]),
        ]
        // Alice can win only one award; she keeps Weekend (the bigger lead), so Yapper passes to Bob without her.
        let capped = AwardShow(boards: boards, afterHoursBoards: [], users: game.users, hidden: ["dana"], hostID: "host",
                               maxAwardsPerPerson: 1)
        #expect(capped.chart(for: "yapper")?.bars.map(\.id) == ["bob", "carl"])
        #expect(capped.chart(for: "weekend")?.bars.map(\.id) == ["alice", "bob", "carl"])
    }

    @Test func longBoardsShowTheTop25AndHowManyMore() {
        var users = game.users
        var entries: [(String, Double)] = []
        for index in 0..<30 {
            users["p\(index)"] = ArchivedUser(id: "p\(index)", displayName: "P\(index)", isBot: false)
            entries.append(("p\(index)", Double(100 - index)))
        }
        let show = AwardShow(boards: [game.board("messages", entries)], afterHoursBoards: [], users: users, hidden: [],
                             hostID: "host")
        let chart = show.chart(for: "yapper")
        #expect(chart?.bars.count == 25)
        #expect(chart?.bars.last?.id == "p24")
        #expect(chart?.more == 5)
        #expect(chart?.maxValue == 100)
    }

    @Test func aRateAwardChartsTheRates() {
        let scoring = ScoringSettings(mode: .perMessage, minMessages: 10)
        let show = AwardShow(boards: [
            game.board("messages", [("alice", 100), ("bob", 10), ("carl", 20), ("dana", 50)]),
            game.board("nightOwl", [("alice", 10), ("bob", 5), ("carl", 0), ("dana", 25)]),
        ], afterHoursBoards: [], users: game.users, hidden: [], hostID: "host", scoring: scoring)
        let chart = show.chart(for: "night_owl")
        #expect(chart?.bars.map(\.id) == ["bob", "dana", "alice"], "nobody at 0%")
        #expect(chart?.bars.map(\.valueText) == ["50%", "50%", "10%"])
        #expect(chart?.bars.map(\.isWinner) == [true, true, false])
        #expect(chart?.caption == "Per message · 10+ messages")
    }

    @Test func noChartForServerMostsOrUnknownAwards() {
        let show = game.show(mosts: game.twoMosts)
        #expect(show.chart(for: "mosts-busiestDay") == nil)
        #expect(show.chart(for: "nope") == nil)
    }

    // MARK: On stage

    func revealedSession() -> ShowSession {
        var session = ShowSession(show: game.show(), haikus: [])
        session.select("yapper")
        session.reveal()
        return session
    }

    @Test func showFullChartOnlyAfterTheReveal() {
        var session = ShowSession(show: game.show(), haikus: [])
        #expect(!session.canShowChart)
        session.select("yapper")
        #expect(!session.canShowChart)
        session.showChart()
        #expect(!session.isShowingChart)
        session.reveal()
        #expect(session.canShowChart)
        session.showChart()
        #expect(session.isShowingChart)
        #expect(session.currentChart?.bars.first?.id == "alice")
        session.hideChart()
        #expect(!session.isShowingChart)
        #expect(session.screen == .award("yapper"))
    }

    @Test func leavingTheAwardPutsTheChartAway() {
        var session = revealedSession()
        session.showChart()
        session.backToGrid()
        #expect(!session.isShowingChart)
        session.select("yapper")
        #expect(!session.isShowingChart, "the winner view comes back first")

        session.showChart()
        session.runAgain("yapper")
        #expect(!session.isShowingChart)
    }

    @Test func spaceOnTheChartGoesBackToTheGrid() {
        var session = revealedSession()
        session.showChart()
        session.advance()
        #expect(session.screen == .grid)
        #expect(!session.isShowingChart)
    }

    @Test func showingTheChartPostsItAsItsOwnSlide() {
        var session = revealedSession()
        let before = session
        session.showChart()
        #expect(Slide.changes(from: before, to: session) == [.chart("yapper")])
        let back = session
        session.hideChart()
        #expect(Slide.changes(from: back, to: session) == [])

        let post = SlidePost(id: 0, slide: .chart("yapper"), session: before, channelID: "c1", channelName: "general")
        #expect(post.title == "the “Certified Yapper” full chart slide")
        #expect(post.filename == "yapper-chart.png")
        #expect(post.content == "📊 **Certified Yapper** — the full board")
        #expect(Slide.chart("yapper").awardID == "yapper")
    }

    @Test func theChartSlideIsOfferedOnceARound() {
        var queue = SlideQueue()
        let session = revealedSession()
        func add(_ slide: Slide) { queue.add(slide, session: session, channelID: "c1", channelName: "general", policy: .ask) }
        add(.awardRevealed("yapper"))
        queue.decide(.skip)
        add(.chart("yapper"))
        queue.decide(.skip)
        add(.chart("yapper"))
        #expect(queue.prompt == nil, "back to the winner and to the chart again")
        // Run again and revealed again: a new chart.
        add(.awardRevealed("yapper"))
        queue.decide(.skip)
        add(.chart("yapper"))
        #expect(queue.prompt?.slide == .chart("yapper"))
    }
}
