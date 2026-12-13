import Foundation

extension Award {
    /// A themed column on the awards show grid. Every award belongs to exactly one.
    nonisolated enum Column: String, CaseIterable, Sendable {
        case volumeAndTiming, crowdFavorites, style, accidental, pairs, leastOfUs, houseRules, afterHours

        var title: String {
            switch self {
            case .volumeAndTiming: "Volume & Timing"
            case .crowdFavorites: "Crowd Favorites"
            case .style: "Style"
            case .accidental: "Accidental"
            case .pairs: "Pairs"
            case .leastOfUs: "The Least Of Us"
            case .houseRules: "House Rules"
            case .afterHours: "🔞 After Hours"
            }
        }

        /// Built-in award IDs in this column, top to bottom. House Rules holds the host's custom awards instead.
        var awardIDs: [String] {
            switch self {
            case .volumeAndTiming:
                ["yapper", "novelist", "night_owl", "early_bird", "hard_at_work", "weekend", "streak", "main_character", "make_a_wish"]
            case .crowdFavorites: ["crowd_pleaser", "most_liked", "hit_rate", "pins", "most_wanted", "starter", "reviver", "killer", "monologue"]
            case .style: ["meme_lord", "gif", "links", "caps", "questions", "laughs", "emojis", "editor", "pinger", "tourist"]
            case .accidental:
                ["accidental_poet", "pangram", "palindrome", "keyboard_smash", "nice", "talking_to_myself", "trendsetter", "emoji_trendsetter"]
            case .pairs: ["duo", "jinx"]
            case .leastOfUs: ["few_words", "tough_crowd", "ghost"]
            case .houseRules: []
            case .afterHours: Award.afterHours.map(\.id)
            }
        }
    }

    nonisolated var column: Column? {
        if isCustom { return .houseRules }
        return Column.allCases.first { $0.awardIDs.contains(id) }
    }
}

extension Award.Column {
    /// The built-in awards in this column, top to bottom.
    nonisolated var awards: [Award] { awards(from: Award.all + Award.afterHours) }

    /// This column's awards out of a server's full set (renamed built-ins plus custom awards), top to bottom.
    /// Custom awards keep the order the host made them in.
    nonisolated func awards(from catalog: [Award]) -> [Award] {
        if self == .houseRules { return catalog.filter(\.isCustom) }
        return awardIDs.compactMap { id in catalog.first { $0.id == id } }
    }
}

/// The live prediction game: the host opens award tiles one at a time, chat votes on who'll win, then the winner is revealed.
/// Pure state; polling Discord and drawing the stage live elsewhere.
nonisolated struct AwardShow: Sendable {

    /// Someone chat can vote for, matched by mention or by any of their names.
    struct Candidate: Hashable, Sendable {
        var id: String
        /// Display name first, then username, Discord display name, and server nickname.
        var names: [String]

        /// Whether a typed message is one of this person's names: case- and accent-insensitive, ignoring a leading "@".
        func matches(_ typed: String) -> Bool {
            let wanted = Candidate.normalized(typed)
            return !wanted.isEmpty && names.contains { Candidate.normalized($0) == wanted }
        }

        static func normalized(_ text: String) -> String {
            var text = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("@") { text = text.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines) }
            return text.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,"))
        }
    }

    enum TileState: Hashable, Sendable {
        case notRun, predicting, revealed
    }

    struct Tile: Identifiable, Hashable, Sendable {
        /// The award, or for a Server Mosts tile a stand-in carrying the stat's emoji, title, and blurb, so
        /// everything that labels a tile works the same for both.
        var award: Award
        var state: TileState
        /// Everyone tied for the award most overall (the count). A pair award's entry holds both people. Empty for a
        /// Server Mosts tile, a tile scored per message only, and in Both when nobody has a count.
        var winners: [Leaderboard.Entry]
        /// Everyone who called it, sorted by name. Empty until revealed.
        var correctGuessers: [Person]
        /// The stat's top pick and runners-up, for a Server Mosts tile. These skip voting: opening one reveals it.
        var mosts: MostsCard? = nil
        /// How this award is scored tonight: the show's mode for a rate-able award, Totals for every other one.
        var scoring = ScoringSettings.Mode.totals
        /// Everyone tied for the best rate per message, with their "53%" / "of their messages" / "412 of 777" text.
        /// Empty unless the award is scored per message (or Both) and someone has the minimum messages.
        var rateWinners: [RateBoard.Row] = []
        /// Each correct guess and who it picked, sorted by guesser name. In Both a guess for either winner counts.
        var correctCalls: [Call] = []
        /// The spotlight threshold handed this Both award's big spot to the per-message winner (see `Spotlight`).
        var perMessageLeads = false
        /// What chat guesses on this round: who wins, or the main winner's number.
        var guessMode = GuessMode.winner
        /// A number round's points, best first then by name. Empty until revealed, and in a winner round.
        var numberScores: [NumberScore] = []
        var id: String { award.id }
        var isMosts: Bool { mosts != nil }
        /// "✅ Sam, Jo, +4 more", or in a number round "🎯 Sam 3 · Jo 2 · Al 1".
        var guessersLine: String {
            guessMode == .number ? AwardShow.numberScoresLine(numberScores) : AwardShow.guessersLine(correctGuessers.map(\.name))
        }

        /// Different people won most overall and per message, so the tile has two winners to show.
        var isSplit: Bool { !winners.isEmpty && !rateWinners.isEmpty && !isSweep }

        /// The same people won most overall and per message.
        var isSweep: Bool {
            !winners.isEmpty && Set(winners.map(\.id)) == Set(rateWinners.map(\.id))
        }

        /// Every winner once, the big spot's first: the count winners, then rate winners who aren't also count
        /// winners, or the other way round when the per-message winner has the spotlight. For avatars, names, and the
        /// profile backdrop.
        var everyWinner: [Leaderboard.Entry] {
            let countIDs = Set(winners.map(\.id))
            let rated = rateWinners.filter { !countIDs.contains($0.id) }.map(\.entry)
            return perMessageLeads ? rated + winners : winners + rated
        }

        /// The winners with the big spot: per message on a tile scored by rate only or handed the spotlight, most
        /// overall otherwise.
        var mainWinners: [Leaderboard.Entry] {
            switch revealLayout {
            case .rates: rateWinners.map(\.entry)
            case .split where perMessageLeads: rateWinners.map(\.entry)
            case .counts, .split, .sweep: winners
            }
        }

        /// A Both award's two ways to win.
        enum Side: Hashable, Sendable {
            case overall, perMessage
        }

        /// A two-winner tile's sides, the big spot first: per message first when it has the spotlight.
        var sides: [Side] { perMessageLeads ? [.perMessage, .overall] : [.overall, .perMessage] }

        /// One side of a two-winner tile: "Σ Alice 889" or "÷ Bob 53%".
        struct SideLine: Hashable, Sendable {
            var side: Side
            var winners: [Leaderboard.Entry]
            var stat: String
        }

        /// The grid tile's rows for two different winners, in `sides` order. Empty unless the tile is split.
        var sideLines: [SideLine] {
            guard isSplit, let count = winners.first, let rate = rateWinners.first else { return [] }
            return sides.map { side in
                switch side {
                case .overall: SideLine(side: .overall, winners: winners, stat: AwardShow.format(count.value))
                case .perMessage: SideLine(side: .perMessage, winners: rateWinners.map(\.entry), stat: rate.valueText)
                }
            }
        }

        /// "Bean (Mochi)" for each correct call, for the stage's "Called it" line.
        var callLabels: [String] { correctCalls.map { "\($0.guesser.name) (\($0.pick.name))" } }

        /// The stage's "Called it" line: who each caller picked when there are two winners, names only otherwise.
        var stageGuessersLine: String {
            isSplit && guessMode == .winner ? AwardShow.guessersLine(callLabels) : guessersLine
        }

        /// How the stage lays out the reveal.
        enum RevealLayout: Hashable, Sendable {
            /// The count winners, as always.
            case counts
            /// The per-message winners, with their rates.
            case rates
            /// Two winners side by side: most overall and per message.
            case split
            /// The same winners both ways, shown once with both stats.
            case sweep
        }

        var revealLayout: RevealLayout {
            if isSweep { return .sweep }
            if isSplit { return .split }
            return winners.isEmpty && !rateWinners.isEmpty ? .rates : .counts
        }
    }

    /// What chat guesses in a round: who wins (+1 for a right pick), or the main winner's number (3/2/1 for the closest).
    enum GuessMode: String, CaseIterable, Hashable, Sendable {
        case winner, number

        var title: String {
            switch self {
            case .winner: "Winner"
            case .number: "Number"
            }
        }
    }

    /// One scorer in a number round: their guess and the points it got.
    struct NumberScore: Hashable, Sendable {
        var guesser: Person
        var guess: Double
        var points: Int
    }

    /// A correct guess: who made it and the winner they picked.
    struct Call: Hashable, Sendable {
        var guesser: Person
        var pick: Person
    }

    /// A column on tonight's grid: an award column, the Server Mosts column, or Other, which holds the tiles of
    /// award columns with only one or two tiles tonight.
    enum GridColumn: Hashable, Sendable {
        case award(Award.Column)
        case serverMosts
        case other

        var title: String {
            switch self {
            case .award(let column): column.title
            case .serverMosts: "Server Mosts"
            case .other: "Other"
            }
        }
    }

    struct ColumnTiles: Identifiable, Hashable, Sendable {
        var column: GridColumn
        var tiles: [Tile]
        var id: GridColumn { column }
    }

    /// Award columns with fewer tiles than this tonight fold into Other.
    static let smallestColumn = 3
    /// Server Mosts tile IDs are the stat's ID with this in front, so they never clash with award IDs.
    static let mostsPrefix = "mosts-"

    static func isMostsID(_ id: String) -> Bool { id.hasPrefix(mostsPrefix) }

    /// Someone on the stage by name, with their user ID for their avatar.
    struct Person: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
    }

    /// The most-predicted pick so far, shown before the reveal.
    struct Tally: Hashable, Sendable {
        /// The picks with the most votes, sorted by name. More than one when tied.
        var leaders: [Person]
        /// Votes each leader got.
        var votes: Int
        /// Votes cast in all.
        var total: Int
    }

    struct Score: Identifiable, Hashable, Sendable {
        /// Ties share a rank: 1, 1, 3.
        var rank: Int
        /// The predictor's user ID.
        var id: String
        var name: String
        var points: Int
    }

    /// A guess: a person in a winner round, a number in a number round.
    private enum Guess: Hashable, Sendable {
        case person(String)
        case number(Double)

        var person: String? { if case .person(let id) = self { id } else { nil } }
        var number: Double? { if case .number(let value) = self { value } else { nil } }
    }

    private struct Vote: Sendable {
        var guess: Guess
        var at: Date
    }

    /// A round's guesses and what kind they are: one award's, kept when the host leaves it or once it's revealed.
    private struct Round: Sendable {
        var mode = GuessMode.winner
        var votes: [String: Vote] = [:]
        /// The mode voting last opened in; nil when voting never opened.
        var announcedMode: GuessMode?
    }

    /// Show these columns' After Hours tiles. Off by default.
    var includesAfterHours = false { didSet { applyCap() } }
    /// Which awards the host cuts or forces; the same settings as the sidebar.
    var awardSettings = AwardSettings() { didSet { applyCap() } }
    /// The host's max awards per person in the show; nil or zero is no limit. See `AwardCap` for who keeps what.
    var maxAwardsPerPerson: Int? { didSet { applyCap() } }
    /// How the rate-able awards are scored: Totals, Per message, or Both. Set when the show is made; changing it
    /// takes a restart.
    let scoring: ScoringSettings
    /// Show the Server Mosts column. On by default; the host can leave it out.
    var includesServerMosts = true
    /// The award in play: opened and not yet revealed. Its votes may not be open yet (see `isVotingOpen`).
    private(set) var predicting: String?
    /// Whether the award in play is taking guesses. Opening a tile leaves this off until the host presses Open Voting.
    private(set) var isVotingOpen = false
    /// What the award in play guesses. The host picks it before voting opens, or while it's stopped.
    private(set) var guessMode = GuessMode.winner
    /// The award in play had its voting restarted and is taking fresh guesses. Off again once voting stops.
    private(set) var isVotingRestarted = false
    /// Goes up each time an announcement is due again for an award that already had one: a restart, or a reopen in
    /// a different mode. `SlideQueue` reads it to offer the announcement slide afresh.
    private(set) var reannouncements = 0

    private let awards: [Award]
    /// Every board, After Hours included, for judging which awards are cut.
    private let boards: [Leaderboard]
    /// The rate-able awards' per-message boards by award ID, when the mode uses rates.
    private let rateBoards: [String: RateBoard]
    /// The show's winners after the limit, by `AwardCap.key` (award ID, or its per-message slot); awards not on the
    /// grid are missing.
    private var winners: [String: [Leaderboard.Entry]] = [:]
    /// Slot key → people the limit leaves out of it: not winners, not runners-up.
    private var leftOut: [String: Set<String>] = [:]
    /// People the limit kicked in for, in the order they were capped.
    private var capped: [AwardCap.Capped] = []
    /// Both awards whose big spot the spotlight threshold handed to the per-message winner.
    private var spotlit: Set<String> = []
    /// Server Mosts stats with data, one tile each.
    private let mostsBoards: [Leaderboard]
    /// The GIFs the GIF slides play.
    private let gifs: ShowGIFs
    /// Who pinged whom, for Most Wanted's reveal.
    private let mentioners: Mentioners
    /// Liked messages under the host's rule, for Certified Banger's quotes.
    private let mostLiked: MostLiked
    /// The matching messages behind the message awards, to quote one under the winner.
    private let examples: AwardExamples
    /// Server-wide totals for each row's "17% of all messages". The host can change the rare-award rule mid-show.
    var shares: ShareOfTotal
    private let candidates: [Candidate]
    private let hostID: String
    private let botIDs: Set<String>
    /// People left out of the results; they can't win or vote.
    private let hidden: Set<String>
    private var names: [String: String]
    /// Every guess held for the award in play, of either kind. Only the ones of the current mode count (`openVotes`).
    private var heldVotes: [String: Vote] = [:]
    /// The mode the award in play's voting last opened in; nil until it first opens.
    private var announcedMode: GuessMode?
    /// Guesses sent before this (the last restart) don't count.
    private var acceptsGuessesFrom = Date.distantPast
    /// Guesses (and their mode) for awards the host left before revealing, picked back up when they reopen.
    private var leftVotes: [String: Round] = [:]
    /// Each revealed award's final guesses. A revealed Server Mosts tile has none, so it adds nobody to the scoreboard.
    private var revealed: [String: Round] = [:]

    /// `hidden` is everyone left out of the results (omitted, and former members if the host hides them); they can't win.
    /// `awards` is the server's full set: built-ins with the host's renames, custom awards, and After Hours.
    /// `serverMosts` is `ServerMosts.stats`: one Server Mosts tile per board.
    init(boards: [Leaderboard], afterHoursBoards: [Leaderboard], users: [String: ArchivedUser], hidden: Set<String>, hostID: String,
         awardSettings: AwardSettings = AwardSettings(), awards: [Award] = Award.all + Award.afterHours, maxAwardsPerPerson: Int? = nil,
         serverMosts: [Leaderboard] = [], gifs: ShowGIFs = ShowGIFs(), mentioners: Mentioners = Mentioners(),
         mostLiked: MostLiked = MostLiked(), shares: ShareOfTotal = ShareOfTotal(), scoring: ScoringSettings = ScoringSettings(),
         examples: AwardExamples = AwardExamples()) {
        self.boards = boards + afterHoursBoards
        self.scoring = scoring
        rateBoards = scoring.rateBoards(for: awards, boards: boards)
        self.shares = shares
        self.gifs = gifs
        self.mentioners = mentioners
        self.mostLiked = mostLiked
        self.examples = examples
        mostsBoards = serverMosts.filter { !$0.entries.isEmpty }
        self.awardSettings = awardSettings
        self.maxAwardsPerPerson = maxAwardsPerPerson
        self.awards = awards
        candidates = users.values
            .filter { !$0.isBot && !hidden.contains($0.id) }
            .sorted { $0.id < $1.id }
            .map { Candidate(id: $0.id, names: $0.names) }
        self.hostID = hostID
        botIDs = Set(users.values.filter(\.isBot).map(\.id))
        self.hidden = hidden
        names = users.mapValues(\.displayName)
        applyCap()
    }

    /// Works out the winners of the awards that could be on the grid, with the host's limit.
    private mutating func applyCap() {
        let allowed = Award.Column.allCases.flatMap { $0.awards(from: awards) }.filter(isAllowed)
        let contests = scoring.contests(for: allowed, boards: boards, rateBoards: rateBoards)
        let outcome = AwardCap.apply(to: contests, limit: maxAwardsPerPerson)
        winners = outcome.winners
        leftOut = outcome.leftOut
        capped = outcome.capped
        spotlit = Spotlight.swapped(spotlightContests(allowed), limit: scoring.activeSpotlight)
    }

    /// The awards on the grid as `Spotlight` sees them, after the cap: count winners, the next count, and the share.
    private func spotlightContests(_ allowed: [Award]) -> [Spotlight.Contest] {
        guard scoring.activeSpotlight != nil else { return [] }
        return allowed.compactMap { award in
            guard let countWinners = winners[award.id], !countWinners.isEmpty else { return nil }
            let share = shares.share(value: countWinners[0].value, boardID: award.boardID).map { $0.value / $0.total } ?? 0
            return Spotlight.Contest(awardID: award.id, countWinners: countWinners,
                                     runnerUp: runnersUp(for: award.id, count: 1).first?.value, share: share,
                                     perMessageWinners: Set((winners[AwardCap.key(award.id, .perMessage)] ?? []).flatMap(\.people)))
        }
    }

    // MARK: Running the show

    /// Puts a tile that's on the grid and not yet run in play, votes closed, with any guesses (and their mode) from
    /// when it was left. A Server Mosts tile has nothing to vote on, so it's revealed straight away.
    /// Fails while another tile is in play.
    @discardableResult
    mutating func open(_ awardID: String) -> Bool {
        guard predicting == nil, revealed[awardID] == nil, isOnGrid(awardID) else { return false }
        if Self.isMostsID(awardID) {
            revealed[awardID] = Round()
            return true
        }
        let round = leftVotes.removeValue(forKey: awardID) ?? Round()
        predicting = awardID
        isVotingOpen = false
        guessMode = round.mode
        heldVotes = round.votes
        announcedMode = round.announcedMode
        return true
    }

    /// The award in play isn't taking guesses: before Open Voting, or stopped. Guesses held of the other kind stay
    /// held but don't count in the new mode; switching back brings them back.
    var canChangeGuessMode: Bool { predicting != nil && !isVotingOpen }

    /// Picks what the award in play guesses. Fails while voting is open.
    @discardableResult
    mutating func setGuessMode(_ mode: GuessMode) -> Bool {
        guard canChangeGuessMode else { return false }
        guessMode = mode
        return true
    }

    /// Starts (or, after a stop, resumes) taking guesses on the award in play, keeping any already in.
    /// Fails when nothing's in play or voting is already open.
    @discardableResult
    mutating func openVoting() -> Bool {
        guard predicting != nil, !isVotingOpen else { return false }
        if let announcedMode, announcedMode != guessMode { reannouncements += 1 }
        announcedMode = guessMode
        isVotingOpen = true
        return true
    }

    /// Voting opened on the award in play and is closed again, not revealed. Its guesses are kept.
    var isVotingStopped: Bool { predicting != nil && !isVotingOpen && announcedMode != nil }

    /// Stops taking guesses without revealing; the guesses in are kept. Fails unless voting is open.
    @discardableResult
    mutating func stopVoting() -> Bool {
        guard isVotingOpen else { return false }
        isVotingOpen = false
        isVotingRestarted = false
        return true
    }

    /// Wipes the award in play's guesses and opens voting again, open or stopped; guesses sent before `date` don't
    /// count. Fails before voting has ever opened (that's Open Voting).
    @discardableResult
    mutating func restartVoting(at date: Date = .now) -> Bool {
        guard predicting != nil, announcedMode != nil else { return false }
        heldVotes = [:]
        acceptsGuessesFrom = date
        announcedMode = guessMode
        isVotingOpen = true
        isVotingRestarted = true
        reannouncements += 1
        return true
    }

    /// The award taking guesses right now, if any.
    var votingAward: String? { isVotingOpen ? predicting : nil }

    /// Takes the award out of play without revealing; the tile goes back to not-yet-run and keeps its guesses for later.
    mutating func close() {
        guard let awardID = predicting else { return }
        leftVotes[awardID] = Round(mode: guessMode, votes: heldVotes, announcedMode: announcedMode)
        endRound()
    }

    /// Reads a chat message as a guess. Returns whether it counted. The newest guess per person wins.
    /// Only while voting is open. A winner round reads a mention or a name, a number round the first number.
    /// Bots, the host, and hidden people can't vote.
    @discardableResult
    mutating func receive(authorID: String, authorName: String? = nil, content: String, at date: Date) -> Bool {
        guard isVotingOpen, date >= acceptsGuessesFrom, authorID != hostID, !botIDs.contains(authorID), !hidden.contains(authorID)
        else { return false }
        let guess: Guess? = switch guessMode {
        case .winner: candidate(in: content).map(Guess.person)
        case .number: Self.numberGuess(in: content).map(Guess.number)
        }
        guard let guess else { return false }
        if let earlier = heldVotes[authorID], earlier.at > date { return false }
        heldVotes[authorID] = Vote(guess: guess, at: date)
        if let authorName, names[authorID] == nil { names[authorID] = authorName }
        return true
    }

    /// Closes votes on the award in play and scores it.
    mutating func reveal() {
        guard let awardID = predicting else { return }
        revealed[awardID] = Round(mode: guessMode, votes: openVotes)
        endRound()
    }

    /// Puts a revealed (or in-play) tile back to not-yet-run and takes back its points.
    mutating func runAgain(_ awardID: String) {
        revealed[awardID] = nil
        leftVotes[awardID] = nil
        if predicting == awardID { endRound() }
    }

    private mutating func endRound() {
        predicting = nil
        isVotingOpen = false
        isVotingRestarted = false
        guessMode = .winner
        heldVotes = [:]
        announcedMode = nil
        acceptsGuessesFrom = .distantPast
    }

    /// The award in play's guesses that count: the ones of its current mode.
    private var openVotes: [String: Vote] {
        heldVotes.filter { vote in
            switch guessMode {
            case .winner: vote.value.guess.person != nil
            case .number: vote.value.guess.number != nil
            }
        }
    }

    // MARK: Reading the state

    /// Current winner picks for the award in play: voter → pick. Empty in a number round.
    var votes: [String: String] { openVotes.compactMapValues(\.guess.person) }

    /// Current number guesses for the award in play: voter → guess. Empty in a winner round.
    var numberGuesses: [String: Double] { openVotes.compactMapValues(\.guess.number) }

    /// Everyone whose vote is in on the predicting tile, in the order their current votes came in (newest last),
    /// so voters can see theirs land. Empty when no tile is predicting.
    var votesIn: [Person] {
        openVotes.map { (person: person($0.key), at: $0.value.at) }
            .sorted { ($0.at, $0.person.name) < ($1.at, $1.person.name) }
            .map(\.person)
    }

    /// The newest `limit` voters for the stage, and how many earlier ones are left off ("+N more").
    static func newestVotesIn<Voter>(_ names: [Voter], limit: Int) -> (shown: [Voter], earlier: Int) {
        (Array(names.suffix(limit)), max(0, names.count - limit))
    }

    var tally: Tally? {
        let picks = openVotes.values.compactMap(\.guess.person)
        guard predicting != nil, !picks.isEmpty else { return nil }
        let counts = Dictionary(grouping: picks, by: { $0 }).mapValues(\.count)
        let top = counts.values.max() ?? 0
        let leaders = counts.filter { $0.value == top }.keys.map(person).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        return Tally(leaders: leaders, votes: top, total: picks.count)
    }

    /// The grid: the award columns in show order, then Server Mosts, then Other, then After Hours. Empty columns are
    /// left out. An award column with only one or two tiles tonight folds into Other, keeping show order then tile
    /// order; After Hours and Server Mosts never fold.
    var tiles: [ColumnTiles] {
        var columns: [ColumnTiles] = []
        var other: [Tile] = []
        var afterHours: ColumnTiles?
        for column in Award.Column.allCases {
            let tiles = column.awards(from: awards).compactMap { award -> Tile? in
                let id = award.id
                guard isOnGrid(id) else { return nil }
                let calls = correctGuessers(for: id).map { Call(guesser: person($0.guesser), pick: person($0.pick)) }
                    .sorted { ($0.guesser.name, $0.guesser.id) < ($1.guesser.name, $1.guesser.id) }
                let rateRows = rateBoards[id]?.rows ?? []
                let rateWinners = (winners[AwardCap.key(id, .perMessage)] ?? []).compactMap { entry in rateRows.first { $0.id == entry.id } }
                var tile = Tile(award: award, state: state(of: id), winners: winners[id] ?? [], correctGuessers: calls.map(\.guesser),
                                scoring: scoring.mode(of: id, rateBoards: rateBoards), rateWinners: rateWinners, correctCalls: calls,
                                perMessageLeads: spotlit.contains(id), guessMode: guessMode(of: id))
                if tile.guessMode == .number, let round = revealed[id], let answer = tile.numberAnswer {
                    tile.numberScores = numberScores(round.votes.compactMapValues(\.guess.number), answer: answer.value)
                    tile.correctGuessers = tile.numberScores.map(\.guesser)
                    tile.correctCalls = []
                }
                return tile
            }
            if tiles.isEmpty { continue }
            if column == .afterHours {
                afterHours = ColumnTiles(column: .award(column), tiles: tiles)
            } else if tiles.count < Self.smallestColumn {
                other += tiles
            } else {
                columns.append(ColumnTiles(column: .award(column), tiles: tiles))
            }
        }
        let mosts = mostsTiles
        if !mosts.isEmpty { columns.append(ColumnTiles(column: .serverMosts, tiles: mosts)) }
        if !other.isEmpty { columns.append(ColumnTiles(column: .other, tiles: other)) }
        if let afterHours { columns.append(afterHours) }
        return columns
    }

    /// One tile per Server Mosts stat, in stat order, when the host has the column on.
    private var mostsTiles: [Tile] {
        guard includesServerMosts else { return [] }
        return mostsBoards.compactMap { board in
            guard let card = MostsCard(board: board) else { return nil }
            let id = Self.mostsPrefix + board.id
            let award = Award(id: id, emoji: card.stat?.emoji ?? "🏆", name: board.title, goesTo: board.blurb, boardID: board.id)
            return Tile(award: award, state: state(of: id), winners: [], correctGuessers: [], mosts: card)
        }
    }

    /// The mode of the round in play, revealed, or left with guesses; Winner for a fresh tile.
    private func guessMode(of id: String) -> GuessMode {
        if predicting == id { return guessMode }
        return (revealed[id] ?? leftVotes[id])?.mode ?? .winner
    }

    /// A number round's scorers, best first then by name.
    private func numberScores(_ guesses: [String: Double], answer: Double) -> [NumberScore] {
        Self.numberPoints(guesses, target: answer)
            .map { NumberScore(guesser: person($0.key), guess: guesses[$0.key] ?? 0, points: $0.value) }
            .sorted { ($1.points, $0.guesser.name, $0.guesser.id) < ($0.points, $1.guesser.name, $1.guesser.id) }
    }

    private func state(of id: String) -> TileState {
        predicting == id ? .predicting : revealed[id] != nil ? .revealed : .notRun
    }

    /// The line under the grid's title, counting only tiles on the grid:
    /// "41 awards tonight", "12 of 41 awards revealed", "All 41 awards revealed".
    var progress: String {
        let onGrid = tiles.flatMap(\.tiles)
        let total = onGrid.count
        let done = onGrid.filter { $0.state == .revealed }.count
        switch done {
        case 0: return "\(total) \(total == 1 ? "award" : "awards") tonight"
        case total: return total == 1 ? "The award is revealed" : "All \(total) awards revealed"
        default: return "\(done) of \(total) awards revealed"
        }
    }

    /// The tile for this award, if it's on the grid.
    func tile(_ awardID: String) -> Tile? {
        tiles.lazy.flatMap(\.tiles).first { $0.id == awardID }
    }

    /// Everyone who can predict: not a bot, not hidden, not the host. Sorted by name, for the host's voter picker.
    var voters: [Candidate] {
        candidates.filter { $0.id != hostID }.sorted { ($0.names.first ?? $0.id, $0.id) < ($1.names.first ?? $1.id, $1.id) }
    }

    /// The next people below the count winners, best first. "Least" awards count up from the bottom; nobody with zero
    /// is a runner-up unless zero can win. Certified Banger's are the next two messages, which can be the winner's own.
    /// None on an award scored per message only (see `rateRunnersUp`).
    func runnersUp(for awardID: String, count: Int? = nil) -> [Leaderboard.Entry] {
        guard scoring.mode(of: awardID, rateBoards: rateBoards).usesTotals, let award = awards.first(where: { $0.id == awardID }),
              let board = boards.first(where: { $0.id == award.boardID }) else { return [] }
        let count = count ?? (award.boardID == MostLiked.boardID ? Self.likedRunnersUp : 4)
        let winnerIDs = Set((winners[awardID] ?? []).map(\.id))
        let out = leftOut[awardID] ?? []
        let ordered: [Leaderboard.Entry] = switch award.pick {
        case .most: board.entries.filter { $0.value > 0 }
        case .least: board.entries.reversed().filter { $0.value > 0 }
        case .leastAllowingZero: board.entries.reversed()
        }
        return Array(ordered.filter { !winnerIDs.contains($0.id) && out.isDisjoint(with: $0.people) }.prefix(count))
    }

    /// The next people below the per-message winners, best rate first, nobody at 0%. Empty unless the award is
    /// scored per message (or Both).
    func rateRunnersUp(for awardID: String, count: Int = 4) -> [RateBoard.Row] {
        guard let board = rateBoards[awardID] else { return [] }
        let key = AwardCap.key(awardID, .perMessage)
        let winnerIDs = Set((winners[key] ?? []).map(\.id))
        let out = leftOut[key] ?? []
        return Array(board.rows.filter { $0.rate > 0 && !winnerIDs.contains($0.id) && out.isDisjoint(with: $0.people) }.prefix(count))
    }

    /// The stage's pill under a rate-able award's name: "Two ways to win" with both winners, "Per message · 100+
    /// messages" with only per-message ones. Nil for a tile shown as counts.
    func scoringLabel(for tile: Tile) -> String? {
        switch tile.revealLayout {
        case .counts: nil
        case .rates: "Per message · \(scoring.minMessages.formatted())+ messages"
        case .split, .sweep: "Two ways to win"
        }
    }

    /// A rate-able award's whole per-message board (everyone with the minimum messages), when it's scored per message.
    func rateBoard(for awardID: String) -> RateBoard? { rateBoards[awardID] }

    /// The people who'd get a revealed tile's winner role: every tied winner on both sides and both halves of a
    /// pair, never a bot or a hidden person. Empty for a Server Mosts tile.
    func roleWinners(of tile: Tile) -> Set<String> {
        Set(tile.everyWinner.flatMap(\.people)).subtracting(botIDs).subtracting(hidden)
    }

    // MARK: Most Wanted

    /// The board behind Most Wanted (and any renamed copy of it).
    static let mentionsReceivedBoardID = "mentionsReceived"

    /// Who pinged a Most Wanted winner the most: the top three, hidden people left out. Empty on other tiles.
    func topMentioners(of winner: Leaderboard.Entry, on tile: Tile) -> [Leaderboard.Entry] {
        guard tile.award.boardID == Self.mentionsReceivedBoardID, !tile.isMosts, winner.people.count == 1 else { return [] }
        return mentioners.top(for: winner.people[0], hiding: hidden)
    }

    // MARK: Certified Banger

    /// How many messages follow Certified Banger's winning one.
    static let likedRunnersUp = 2

    /// The message behind a Certified Banger row (winner or runner-up), to quote. Nil on other tiles.
    func likedMessage(for entry: Leaderboard.Entry, on tile: Tile) -> LikedMessage? {
        guard tile.award.boardID == MostLiked.boardID, !tile.isMosts else { return nil }
        return mostLiked.message(id: entry.id)
    }

    /// The Certified Banger messages the stage quotes (winners and runners-up) that may have a picture, to download
    /// before the reveal.
    var likedMessagesToPrefetch: [LikedMessage] {
        tiles.flatMap(\.tiles).filter { $0.award.boardID == MostLiked.boardID && !$0.isMosts }.flatMap { tile in
            (tile.everyWinner + runnersUp(for: tile.id)).compactMap { likedMessage(for: $0, on: tile) }.filter(\.mayHaveImage)
        }
    }

    /// A like count in the host's unit, e.g. "312 reactions".
    func likeCountLabel(_ count: Int) -> String {
        mostLiked.rule.countLabel(count)
    }

    // MARK: Message awards

    /// One of the row's matching messages to quote under them on a message award (Accidental Pangram, Nice., Jinx!…).
    /// Nil on other tiles, or when none of their matches can be quoted.
    func example(for entry: Leaderboard.Entry, on tile: Tile) -> AwardExamples.Example? {
        guard !tile.isMosts else { return nil }
        return examples.quote(boardID: tile.award.boardID, for: entry)
    }

    // MARK: Share of total

    /// A count row's share of the award's server-wide total, e.g. "17% of all messages". Nil for a Server Mosts
    /// tile, a pair, an award that isn't a slice of a total, or a tile scored per message only. Per-message rows
    /// never have one: show their `RateBoard.Row` text instead.
    func share(for entry: Leaderboard.Entry, on tile: Tile) -> ShareOfTotal.Share? {
        guard !tile.isMosts, tile.scoring.usesTotals, entry.people == [entry.id] else { return nil }
        return shares.share(value: entry.value, boardID: tile.award.boardID)
    }

    // MARK: GIFs

    /// Reaction GIF Dispenser, whose reveal plays each person's go-to GIF.
    static let gifAwardID = "gif"

    /// Whether a tile's reveal plays GIFs: Most-posted GIF, and Reaction GIF Dispenser.
    func playsGIFs(_ tile: Tile) -> Bool {
        tile.mosts?.stat == .topGIFs || tile.id == Self.gifAwardID
    }

    /// The GIF to play next to a row on a GIF slide: the row's own GIF on Most-posted GIF, the person's go-to GIF
    /// on Reaction GIF Dispenser. Nil on other tiles, or when there's none.
    func gif(for entry: Leaderboard.Entry, on tile: Tile) -> GIFRef? {
        if tile.mosts?.stat == .topGIFs { return gifs.byKey[entry.id] }
        guard tile.id == Self.gifAwardID else { return nil }
        return gifs.byPerson[entry.people.first ?? entry.id]
    }

    /// Every GIF tonight's GIF slides could play, in grid order without repeats, so they can be downloaded before
    /// they're revealed.
    var gifsToPrefetch: [GIFRef] {
        var refs: [GIFRef] = []
        for tile in tiles.flatMap(\.tiles) where playsGIFs(tile) {
            let entries = tile.mosts.map { [$0.top] + $0.runnersUp }
                ?? tile.everyWinner + runnersUp(for: tile.id) + rateRunnersUp(for: tile.id).map(\.entry)
            for entry in entries {
                if let ref = gif(for: entry, on: tile), !refs.contains(where: { $0.key == ref.key }) { refs.append(ref) }
            }
        }
        return refs
    }

    /// Who the limit kicked in for, as "Alice: kept 3 of 5", in the order they were capped.
    var cappedPeople: [String] {
        capped.map { "\(name(of: $0.id)): kept \($0.kept) of \($0.wouldWin)" }
    }

    /// Everyone who voted on a revealed award, ranked by points.
    var scoreboard: [Score] {
        var points: [String: Int] = [:]
        let revealedTiles = revealed.values.contains { $0.mode == .number } ? tiles.flatMap(\.tiles) : []
        for (awardID, round) in revealed {
            for voter in round.votes.keys where points[voter] == nil { points[voter] = 0 }
            switch round.mode {
            case .winner:
                for call in correctGuessers(for: awardID) { points[call.guesser, default: 0] += 1 }
            case .number:
                for score in revealedTiles.first(where: { $0.id == awardID })?.numberScores ?? [] {
                    points[score.guesser.id, default: 0] += score.points
                }
            }
        }
        let sorted = points.map { (id: $0.key, name: name(of: $0.key), points: $0.value) }
            .sorted { ($1.points, $0.name, $0.id) < ($0.points, $1.name, $1.id) }
        return sorted.enumerated().map { index, row in
            let rank = (sorted.firstIndex { $0.points == row.points } ?? index) + 1
            return Score(rank: rank, id: row.id, name: row.name, points: row.points)
        }
    }

    /// "✅ Sam, Jo, Al" for up to three names; past that, the first two and "+N more".
    static func guessersLine(_ names: [String]) -> String {
        guard !names.isEmpty else { return "Nobody saw it coming" }
        let shown = names.count <= 3 ? names : Array(names.prefix(2)) + ["+\(names.count - 2) more"]
        return "✅ " + shown.joined(separator: ", ")
    }

    // MARK: Helpers

    /// On the grid: allowed, and someone wins it after the limit. A Server Mosts tile: the column is on and the stat has data.
    private func isOnGrid(_ awardID: String) -> Bool {
        if Self.isMostsID(awardID) {
            return includesServerMosts && mostsBoards.contains { Self.mostsPrefix + $0.id == awardID }
        }
        guard winners[awardID] != nil || winners[AwardCap.key(awardID, .perMessage)] != nil, let award = awards.first(where: { $0.id == awardID }) else { return false }
        return isAllowed(award)
    }

    /// Not cut or hidden by the host's award settings, and not an After Hours award when those are off.
    private func isAllowed(_ award: Award) -> Bool {
        AwardFilter.visibility(for: award, boards: boards, settings: awardSettings).isShown
            && (includesAfterHours || award.column != .afterHours)
    }

    /// Each voter who picked a winner on either side, with their pick.
    private func correctGuessers(for awardID: String) -> [(guesser: String, pick: String)] {
        guard let round = revealed[awardID], round.mode == .winner else { return [] }
        let votes = round.votes.compactMapValues(\.guess.person)
        let winningPeople = Set(((winners[awardID] ?? []) + (winners[AwardCap.key(awardID, .perMessage)] ?? [])).flatMap(\.people))
        return votes.filter { winningPeople.contains($0.value) }.map { ($0.key, $0.value) }
    }

    /// A user's display name, or the ID when they're unknown.
    func name(of userID: String) -> String { names[userID] ?? userID }

    private func person(_ userID: String) -> Person { Person(id: userID, name: name(of: userID)) }

    /// The first mentioned candidate, else the candidate the whole message names. Nil when nobody (or more than one) matches.
    private func candidate(in content: String) -> String? {
        let ids = Set(candidates.map(\.id))
        for match in content.matches(of: /<@!?([^>\s]+)>/) where ids.contains(String(match.1)) {
            return String(match.1)
        }
        let named = candidates.filter { $0.matches(content) }
        return named.count == 1 ? named[0].id : nil
    }
}
