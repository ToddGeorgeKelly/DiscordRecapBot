import Foundation

/// Whether the bot posts each stage slide to the post channel. Saved per server.
nonisolated enum PostingPolicy: String, CaseIterable, Sendable {
    case ask, always, never

    var title: String {
        switch self {
        case .ask: "Ask each time"
        case .always: "Always post"
        case .never: "Never post"
        }
    }
}

/// A stage moment worth posting to the post channel as an image.
nonisolated enum Slide: Hashable, Sendable {
    /// An award opens for predictions.
    case awardOpened(String)
    /// An award's winner, runners-up, and who called it.
    case awardRevealed(String)
    /// A finale haiku, by its ID.
    case haiku(String)
    /// The closing prediction scoreboard.
    case scoreboard
    /// A revealed award's full chart.
    case chart(String)

    /// The slides a change to the show put on stage, in order.
    static func changes(from before: ShowSession, to after: ShowSession) -> [Slide] {
        var slides: [Slide] = []
        if let awardID = before.show.predicting, after.show.tile(awardID)?.state == .revealed {
            slides.append(.awardRevealed(awardID))
        }
        if let awardID = after.show.votingAward,
           before.show.votingAward != awardID || before.show.reannouncements != after.show.reannouncements {
            slides.append(.awardOpened(awardID))
        }
        // A Server Mosts tile is never predicting: it's revealed the moment it's opened.
        if let tile = after.currentTile, tile.isMosts, tile.state == .revealed, before.show.tile(tile.id)?.state != .revealed {
            slides.append(.awardRevealed(tile.id))
        }
        if after.isShowingChart, !before.isShowingChart || before.screen != after.screen, let tile = after.currentTile {
            slides.append(.chart(tile.id))
        }
        if after.screen != before.screen {
            if let haiku = after.currentHaiku {
                slides.append(.haiku(haiku.id))
            } else if after.screen == .scoreboard, !after.isWrapScreen {
                slides.append(.scoreboard)
            }
        }
        return slides
    }

    /// The award this slide belongs to, if any.
    var awardID: String? {
        switch self {
        case .awardOpened(let id), .awardRevealed(let id), .chart(let id): id
        case .haiku, .scoreboard: nil
        }
    }

    /// How long to let the live stage finish animating before drawing this slide, so the render doesn't stutter it.
    /// A reveal plays a drumroll, the winners, the runners-up, and confetti; a Server Mosts reveal just appears.
    var settle: Duration {
        switch self {
        case .awardRevealed(let id): AwardShow.isMostsID(id) ? .seconds(1) : .seconds(8)
        case .awardOpened, .haiku, .scoreboard, .chart: .seconds(1)
        }
    }
}

/// One slide on its way to the post channel, with the show as it stood when the slide went up.
nonisolated struct SlidePost: Identifiable, Sendable {
    let id: Int
    let slide: Slide
    /// The show at the moment the slide went up; this is what gets drawn.
    let session: ShowSession
    /// Where it goes; changes if the host picks another post channel before it's sent.
    var channelID: String
    var channelName: String

    private var tile: AwardShow.Tile? { slide.awardID.flatMap(session.show.tile) }
    private var haiku: Haiku.Found? {
        guard case .haiku(let id) = slide else { return nil }
        return session.haikus.first { $0.id == id }
    }

    /// The slide in a sentence: "the “Yapper” winner slide".
    var title: String {
        switch slide {
        case .awardOpened: "the “\(tile?.award.name ?? "award")” announcement slide"
        case .awardRevealed where tile?.isMosts == true: "the “\(tile?.award.name ?? "award")” slide"
        case .awardRevealed: "the “\(tile?.award.name ?? "award")” winner slide"
        case .haiku: "\(haiku?.author ?? "A")’s haiku slide"
        case .scoreboard: "the final scoreboard slide"
        case .chart: "the “\(tile?.award.name ?? "award")” full chart slide"
        }
    }

    /// The host's question in Ask each time mode.
    var prompt: String { "Post \(title) to #\(channelName)?" }

    var filename: String {
        switch slide {
        case .awardOpened(let id): "\(id)-announcement.png"
        case .awardRevealed(let id) where AwardShow.isMostsID(id): "\(id).png"
        case .awardRevealed(let id): "\(id)-winner.png"
        case .haiku(let id): "haiku-\(id).png"
        case .scoreboard: "scoreboard.png"
        case .chart(let id): "\(id)-chart.png"
        }
    }

    /// The message text posted with the image.
    var content: String {
        switch slide {
        case .awardOpened:
            guard let tile else { return "" }
            let intro = "\(tile.award.emoji) **\(tile.award.name)** — \(tile.award.goesTo)."
            if tile.guessMode == .number, let answer = tile.numberAnswer {
                return intro + " Number round: \(answer.question) Post your guess — closest three score 3, 2, and 1!"
            }
            return intro + " Who's taking it home? Post your prediction!"
        case .awardRevealed:
            guard let tile else { return "" }
            let show = session.show
            if let card = tile.mosts {
                let value = card.stat?.valueLabel(card.top.value) ?? AwardShow.format(card.top.value)
                let headline = "\(tile.award.emoji) **\(tile.award.name)**: **\(card.top.label)** (\(value))"
                // Bare links, so Discord plays each GIF under the slide.
                let links = [("", show.gif(for: card.top, on: tile)?.link)]
                    + card.runnersUp.enumerated().map { index, entry in
                        ("\(index + 2)\(MostsCard.ordinalSuffix(index + 2)): ", show.gif(for: entry, on: tile)?.link)
                    }
                return ([headline] + Self.gifLines(links.compactMap { prefix, link in link.map { (prefix, $0) } }))
                    .joined(separator: "\n")
            }
            var headline = "\(tile.award.emoji) **\(tile.award.name)**\(Self.winnersText(tile))!\n"
            if tile.guessMode == .number, let answer = tile.numberAnswer { headline += "The number: **\(answer.text)**\n" }
            headline += tile.stageGuessersLine
            let links = tile.everyWinner.map { ("\($0.label)’s go-to GIF: ", show.gif(for: $0, on: tile)?.link) }
                + (show.runnersUp(for: tile.id) + show.rateRunnersUp(for: tile.id).map(\.entry))
                    .map { ("\($0.label): ", show.gif(for: $0, on: tile)?.link) }
            return ([headline] + Self.gifLines(links.compactMap { prefix, link in link.map { (prefix, $0) } }))
                .joined(separator: "\n")
        case .haiku:
            guard let haiku else { return "" }
            return "🌸 An accidental haiku by **\(haiku.author)**"
        case .scoreboard:
            return "🔮 **Prediction Scoreboard**"
        case .chart:
            guard let tile else { return "" }
            return "📊 **\(tile.award.name)** — the full board"
        }
    }
}

nonisolated extension SlidePost {
    /// What follows the award's name on a reveal post, by how it was scored:
    /// " goes to **Alice**", " goes to **Bob** — 40% of their messages",
    /// " — most overall: **Alice** (100), per message: **Bob** (40% of their messages)" (per message first when it has
    /// the spotlight), or for a sweep
    /// " goes to **Alice** — most overall (300) and per message (60% of their messages)".
    static func winnersText(_ tile: AwardShow.Tile) -> String {
        let counted = tile.winners.map(\.label).formatted(.list(type: .and))
        let count = tile.winners.first.map { AwardShow.format($0.value) } ?? ""
        let rated = tile.rateWinners.map(\.label).formatted(.list(type: .and))
        let rate = tile.rateWinners.first.map { "\($0.valueText) \($0.captionText)" } ?? ""
        if tile.isSweep { return " goes to **\(counted)** — most overall (\(count)) and per message (\(rate))" }
        if tile.isSplit {
            let sides = tile.sides.map { $0 == .overall ? "most overall: **\(counted)** (\(count))" : "per message: **\(rated)** (\(rate))" }
            return " — " + sides.joined(separator: ", ")
        }
        if !tile.rateWinners.isEmpty { return " goes to **\(rated)** — \(rate)" }
        return " goes to **\(counted)**"
    }

    /// Discord plays at most this many link previews under one message.
    static let maxGIFLinks = 5

    /// One line per GIF link, as `prefix + link`: the first `maxGIFLinks` distinct links, in order.
    static func gifLines(_ links: [(String, String)]) -> [String] {
        var seen = Set<String>()
        return links.filter { seen.insert($0.1).inserted }.prefix(maxGIFLinks).map { $0.0 + $0.1 }
    }
}

/// The slides waiting on the host (in Ask each time mode) and the ones cleared to post, in the order they went up.
/// Each slide is offered once; running an award again makes its slides new, and a new reveal makes the scoreboard new.
/// While paused, nothing is asked about or handed out to send; slides keep queueing and go in order on resume.
nonisolated struct SlideQueue: Sendable {
    enum Decision: Sendable {
        case post, skip, alwaysPost, neverPost
    }

    /// Posts waiting for the host to say yes or no, oldest first.
    private(set) var waiting: [SlidePost] = []
    /// Posts cleared to go, oldest first.
    private(set) var ready: [SlidePost] = []
    /// Slides already offered, so they aren't offered twice.
    private var offered: Set<Slide> = []
    /// The show's `reannouncements` when each award's announcement was last offered. A change means it's due again.
    private var announcedAt: [String: Int] = [:]
    private var nextID = 0
    /// Holds every post until the host resumes.
    var isPaused = false

    /// The post the host is being asked about. Nil while paused.
    var prompt: SlidePost? { isPaused ? nil : waiting.first }

    /// Posts not yet sent, asked about or cleared.
    var unsent: Int { waiting.count + ready.count }

    /// A slide just went up on stage. The setting decides whether it's dropped, posted, or asked about.
    mutating func add(_ slide: Slide, session: ShowSession, channelID: String, channelName: String, policy: PostingPolicy) {
        if case .awardOpened(let id) = slide {
            let round = session.show.reannouncements
            if let last = announcedAt[id], last != round {
                // Restarted, or reopened in another mode: a fresh announcement replaces any not yet sent.
                offered.remove(slide)
                waiting.removeAll { $0.slide == slide }
                ready.removeAll { $0.slide == slide }
            }
            announcedAt[id] = round
        }
        switch slide {
        case .awardOpened(let id) where offered.contains(.awardRevealed(id)):
            // Run again after its reveal: a fresh round.
            offered.subtract([.awardOpened(id), .awardRevealed(id)])
        case .awardRevealed(let id) where AwardShow.isMostsID(id):
            // A Server Mosts tile has no announcement to start a new round, and a slide only comes up when it's
            // revealed afresh, so each one is new. No votes, so the scoreboard hasn't changed.
            offered.remove(slide)
        case .awardRevealed(let id):
            // A reveal only comes up once a round, so a repeat is a run again revealed without opening voting: new.
            offered.subtract([slide, .chart(id)])
            // An announcement nobody answered, or one held by a pause, is pointless now, and the scoreboard has changed.
            waiting.removeAll { $0.slide == .awardOpened(id) }
            if isPaused { ready.removeAll { $0.slide == .awardOpened(id) } }
            offered.remove(.scoreboard)
        default: break
        }
        guard offered.insert(slide).inserted else { return }
        let post = SlidePost(id: nextID, slide: slide, session: session, channelID: channelID, channelName: channelName)
        nextID += 1
        switch policy {
        case .ask: waiting.append(post)
        case .always: ready.append(post)
        case .never: break
        }
    }

    /// The host's answer to the prompt. Returns the new setting when they chose Always or Never post.
    @discardableResult
    mutating func decide(_ decision: Decision) -> PostingPolicy? {
        guard !waiting.isEmpty else { return nil }
        switch decision {
        case .post:
            ready.append(waiting.removeFirst())
            return nil
        case .skip:
            waiting.removeFirst()
            return nil
        case .alwaysPost:
            apply(.always)
            return .always
        case .neverPost:
            apply(.never)
            return .never
        }
    }

    /// The setting changed: Always posts everything waiting, Never drops it, Ask leaves it waiting.
    /// Ask while paused also asks about the posts held by the pause.
    mutating func apply(_ policy: PostingPolicy) {
        switch policy {
        case .ask:
            if isPaused {
                waiting = ready + waiting
                ready = []
            }
            return
        case .always: ready += waiting
        case .never: break
        }
        waiting = []
    }

    /// The next post to send, oldest first. Nil while paused.
    mutating func takeReady() -> SlidePost? {
        isPaused || ready.isEmpty ? nil : ready.removeFirst()
    }

    /// The host picked another post channel: every unsent post goes there instead. Nil (None) drops them.
    mutating func retarget(channelID: String?, channelName: String) {
        guard let channelID else {
            waiting = []
            ready = []
            return
        }
        for index in waiting.indices {
            waiting[index].channelID = channelID
            waiting[index].channelName = channelName
        }
        for index in ready.indices {
            ready[index].channelID = channelID
            ready[index].channelName = channelName
        }
    }
}
