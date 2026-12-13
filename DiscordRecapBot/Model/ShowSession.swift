import Foundation

/// One server's show as it runs on stage: the prediction game plus which screen is up and the finale's haikus.
/// Pure state shared by the stage window and the host's control page.
nonisolated struct ShowSession: Sendable {

    enum Screen: Hashable, Sendable {
        /// Every column of award tiles.
        case grid
        /// Zoomed into one award: predictions, then the reveal.
        case award(String)
        /// The finale's haiku slides, by index into `finaleHaikus`.
        case haiku(Int)
        /// The prediction scoreboard that closes the show, when anyone voted on a revealed award.
        case scoreboard
    }

    private(set) var show: AwardShow
    private(set) var screen: Screen = .grid
    /// Every haiku the host can pick for the finale.
    let haikus: [Haiku.Found]
    /// Picked haiku IDs, in the order they were picked.
    private var pickedHaikuIDs: [String] = []
    /// The award on screen shows its full chart instead of the winners. Only after its reveal.
    private(set) var isShowingChart = false

    init(show: AwardShow, haikus: [Haiku.Found]) {
        self.show = show
        self.haikus = haikus
    }

    // MARK: Grid and awards

    /// The award on screen, if the stage is zoomed into one.
    var currentTile: AwardShow.Tile? {
        guard case .award(let id) = screen else { return nil }
        return show.tile(id)
    }

    /// Zooms into a tile. An unrun tile goes into play first with votes closed, which fails while another tile is
    /// still in play. Revealed and in-play tiles just zoom in.
    @discardableResult
    mutating func select(_ awardID: String) -> Bool {
        guard let tile = show.tile(awardID) else { return false }
        if tile.state == .notRun, !show.open(awardID) { return false }
        screen = .award(awardID)
        isShowingChart = false
        return true
    }

    /// Whether the award on screen is revealed and has a chart to show.
    var canShowChart: Bool {
        guard let tile = currentTile, tile.state == .revealed else { return false }
        return show.chart(for: tile.id) != nil
    }

    /// The chart on screen, if the award on screen shows it.
    var currentChart: AwardShow.Chart? {
        guard isShowingChart, let tile = currentTile else { return nil }
        return show.chart(for: tile.id)
    }

    /// Swaps the revealed award's winners for its full chart.
    mutating func showChart() {
        guard canShowChart else { return }
        isShowingChart = true
    }

    /// Back from the chart to the winners.
    mutating func hideChart() {
        isShowingChart = false
    }

    /// Picks Winner or Number for the award in play, while its voting isn't open.
    @discardableResult
    mutating func setGuessMode(_ mode: AwardShow.GuessMode) -> Bool { show.setGuessMode(mode) }

    /// Starts taking guesses on the award in play; the announcement slide goes up now. After a stop it resumes,
    /// keeping the guesses in (announced again only if the mode changed).
    @discardableResult
    mutating func openVoting() -> Bool { show.openVoting() }

    /// Stops taking guesses without revealing; the guesses in are kept.
    @discardableResult
    mutating func stopVoting() -> Bool { show.stopVoting() }

    /// Wipes the award in play's guesses and opens voting again; the announcement goes up again.
    @discardableResult
    mutating func restartVoting(at date: Date = .now) -> Bool { show.restartVoting(at: date) }

    /// Reveals the winner of the award on screen, if it's in play. Voting closes, open or not.
    mutating func reveal() {
        guard currentTile?.state == .predicting else { return }
        show.reveal()
    }

    /// Back to the grid. An unrevealed award's votes close; its guesses come back if it's reopened.
    mutating func backToGrid() {
        show.close()
        screen = .grid
        isShowingChart = false
    }

    /// Resets a tile and takes back its points. On that award's own screen, votes reopen right away.
    mutating func runAgain(_ awardID: String) {
        show.runAgain(awardID)
        if screen == .award(awardID) {
            show.open(awardID)
            isShowingChart = false
        }
    }

    /// Shows or leaves out the Server Mosts column. Leaving it out while one of its tiles is on stage goes back to the grid.
    /// Revealed Mosts tiles stay revealed for when the column comes back.
    mutating func setIncludesServerMosts(_ includes: Bool) {
        show.includesServerMosts = includes
        if case .award(let id) = screen, show.tile(id) == nil { screen = .grid }
    }

    /// When the rare awards show their share of the total. Takes effect on the stage right away.
    mutating func setRareShares(_ rule: ShareOfTotal.RareRule) {
        show.shares.rareRule = rule
    }

    /// The stage's Space key: reveal, then back to the grid; in the finale, the next slide.
    mutating func advance() {
        switch screen {
        case .grid, .scoreboard: break
        case .award:
            if currentTile?.state == .predicting { reveal() } else { backToGrid() }
        case .haiku(let index):
            if index + 1 < finaleHaikus.count {
                screen = .haiku(index + 1)
            } else if hasScoreboard {
                screen = .scoreboard
            }
        }
    }

    /// The previous finale slide.
    mutating func previous() {
        switch screen {
        case .haiku(let index) where index > 0: screen = .haiku(index - 1)
        case .scoreboard where !finaleHaikus.isEmpty: screen = .haiku(finaleHaikus.count - 1)
        default: break
        }
    }

    // MARK: Predictions

    /// A prediction the host typed in for someone, read the same way as a chat message.
    /// Returns who it now counts for (a winner round) or the number read (a number round), or nil when it didn't count.
    @discardableResult
    mutating func enterPrediction(voterID: String, text: String, at date: Date = .now) -> String? {
        guard show.receive(authorID: voterID, content: text, at: date) else { return nil }
        if let pick = show.votes[voterID] { return show.name(of: pick) }
        return show.numberGuesses[voterID].map(AwardShow.format)
    }

    /// Chat messages read from the vote channel for `awardID`, oldest first. Ignored unless that award is still taking
    /// predictions. Returns how many counted.
    @discardableResult
    mutating func receive(_ messages: [ChatMessage], for awardID: String) -> Int {
        guard show.votingAward == awardID else { return 0 }
        return messages.count { show.receive(authorID: $0.authorID, authorName: $0.authorName, content: $0.content, at: $0.date) }
    }

    /// Whether `change` would reveal the award taking predictions, so the channel can be read one last time first.
    func reveals(_ change: (inout ShowSession) -> Void) -> Bool {
        guard let awardID = show.predicting else { return false }
        var after = self
        change(&after)
        return after.show.tile(awardID)?.state == .revealed
    }

    // MARK: Finale

    /// The picked haikus in the order they'll play.
    var finaleHaikus: [Haiku.Found] {
        pickedHaikuIDs.compactMap { id in haikus.first { $0.id == id } }
    }

    var currentHaiku: Haiku.Found? {
        guard case .haiku(let index) = screen, finaleHaikus.indices.contains(index) else { return nil }
        return finaleHaikus[index]
    }

    func isPicked(_ haikuID: String) -> Bool { pickedHaikuIDs.contains(haikuID) }

    mutating func toggleHaiku(_ haikuID: String) {
        if let index = pickedHaikuIDs.firstIndex(of: haikuID) {
            pickedHaikuIDs.remove(at: index)
        } else {
            pickedHaikuIDs.append(haikuID)
        }
    }

    /// Whether anyone voted on a revealed award. With no votes the whole show, the finale skips the empty scoreboard.
    var hasScoreboard: Bool { !show.scoreboard.isEmpty }

    /// Whether the scoreboard screen is up with nothing to score, so the stage shows "That's a wrap!" instead.
    /// Only reached by starting a finale with no picked haikus and no votes; it isn't posted as a slide.
    var isWrapScreen: Bool { screen == .scoreboard && !hasScoreboard }

    /// What the host's Finale button will play, for its help text.
    var finalePlan: String {
        let count = finaleHaikus.count
        let haikus = "Plays \(count) \(count == 1 ? "haiku" : "haikus")"
        switch (count > 0, hasScoreboard) {
        case (true, true): return "\(haikus), then the prediction scoreboard."
        case (true, false): return "\(haikus), then ends the show."
        case (false, true): return "Shows the prediction scoreboard."
        case (false, false):
            return "Ends the show on a “That's a wrap!” screen. Pick haikus below, or get votes on a revealed award, to show more."
        }
    }

    /// Whether the stage is on the finale's last slide, so there's no Next.
    var isLastSlide: Bool {
        switch screen {
        case .scoreboard: true
        case .haiku(let index): index + 1 >= finaleHaikus.count && !hasScoreboard
        case .grid, .award: false
        }
    }

    /// Closes votes and starts the finale: the first haiku slide, or the scoreboard when none are picked.
    /// With no haikus and no votes, the scoreboard screen shows "That's a wrap!" instead of an empty table.
    mutating func startFinale() {
        show.close()
        screen = finaleHaikus.isEmpty ? .scoreboard : .haiku(0)
    }

    // MARK: Status

    /// What's on stage, for the host's control page.
    var status: String {
        switch screen {
        case .grid: return "The grid"
        case .award:
            guard let tile = currentTile else { return "The grid" }
            let title = "\(tile.award.emoji) \(tile.award.name)"
            switch tile.state {
            case .predicting where show.isVotingStopped:
                let kept = show.guessMode == .number ? show.numberGuesses.count : show.votes.count
                let noun = show.guessMode == .number ? (kept == 1 ? "guess" : "guesses") : (kept == 1 ? "vote" : "votes")
                return "\(title): voting stopped (\(kept) \(noun) kept)"
            case .predicting where !show.isVotingOpen:
                return "\(title): voting not open yet"
            case .predicting where show.guessMode == .number:
                let guesses = show.numberGuesses.count
                return "\(title): taking number guesses (\(guesses) \(guesses == 1 ? "guess" : "guesses"))"
            case .predicting:
                let votes = show.votes.count
                return "\(title): taking predictions (\(votes) \(votes == 1 ? "vote" : "votes"))"
            case .revealed: return "\(title): revealed"
            case .notRun: return title
            }
        case .haiku(let index): return "Finale: haiku \(index + 1) of \(finaleHaikus.count)"
        case .scoreboard: return isWrapScreen ? "Finale: that's a wrap" : "Finale: scoreboard"
        }
    }
}

extension AwardShow {
    /// Up to two initials for an avatar circle: "Alice Smith" → "AS", "ally_cat" → "AC".
    /// Falls back to the first character (e.g. an emoji name), or "?" when blank.
    static func initials(_ name: String) -> String {
        let words = name.split { $0.isWhitespace || "_-.&".contains($0) }
        let letters = words.compactMap { $0.first { $0.isLetter || $0.isNumber } }
        if !letters.isEmpty { return letters.prefix(2).map { String($0).uppercased() }.joined() }
        return words.first?.first.map(String.init) ?? "?"
    }

    /// A board value for the stage: whole numbers plain, others to one decimal place.
    static func format(_ value: Double) -> String {
        value == value.rounded() ? Int(value).formatted() : value.formatted(.number.precision(.fractionLength(1)))
    }
}
