import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The streamable awards show: a fixed 1920×1080 dark stage, scaled to fit whatever size the window is.
/// Space reveals or moves on, Esc goes back to the grid, the arrow keys step through the finale.
struct StageView: View {
    static let windowID = "stage"
    static let size = CGSize(width: 1920, height: 1080)

    let model: RecapModel
    let guildID: String
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / Self.size.width, proxy.size.height / Self.size.height)
            StageContent(session: model.shows[guildID], serverName: serverName,
                         standingBy: model.isStandingBy(guildID: guildID), update: update)
                .frame(width: Self.size.width, height: Self.size.height)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(.black)
        .environment(\.stageAvatars, model.avatars(guildID: guildID))
        .environment(\.stageGIFs, model.gifCache())
        .environment(\.stageIsRevealing, model.isRevealing(guildID: guildID))
        .environment(\.animatesProfileArt, true)
        .navigationTitle("\(serverName) · Stage")
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.space) { update { $0.advance() }; return .handled }
        .onKeyPress(.rightArrow) { update { $0.advance() }; return .handled }
        .onKeyPress(.leftArrow) { update { $0.previous() }; return .handled }
        .onKeyPress(.escape) { update { $0.backToGrid() }; return .handled }
        .onKeyPress("m") { model.music.toggleMute(); return .handled }
        // The music follows whatever's on this stage while its window is open.
        .onChange(of: model.musicSection(guildID: guildID), initial: true) { model.music.enter($1) }
        .onDisappear { model.music.enter(nil) }
    }

    private var serverName: String {
        model.results[guildID]?.archive.guildName ?? model.savedServers.first { $0.guildID == guildID }?.guildName ?? "Server"
    }

    /// Stage keys don't move the show on behind "Please stand by"; the host takes it down first.
    private func update(_ change: (inout ShowSession) -> Void) {
        guard !model.isStandingBy(guildID: guildID) else { return }
        withAnimation(.spring(duration: 0.5)) { model.updateShow(guildID: guildID, change) }
    }
}

/// The 1920×1080 stage itself, drawn at full size.
struct StageContent: View {
    let session: ShowSession?
    let serverName: String
    /// "Please stand by" covers the stage; underneath, it stays where it was.
    var standingBy = false
    var update: (_ change: (inout ShowSession) -> Void) -> Void = { _ in }

    var body: some View {
        ZStack {
            StageBackground()
            if standingBy {
                StageStandBy(serverName: serverName)
                    .transition(.opacity)
            } else if let session {
                screen(session)
                    .id(session.screen)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))
            } else {
                VStack(spacing: 24) {
                    EmojiImage("🏆", size: 176)
                    Text("\(serverName) Awards").font(.system(size: 80, weight: .bold))
                    Text("Starting soon").font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func screen(_ session: ShowSession) -> some View {
        switch session.screen {
        case .grid:
            StageGrid(show: session.show, serverName: serverName, update: update)
        case .award:
            if let tile = session.currentTile, let card = tile.mosts {
                StageMosts(tile: tile, card: card, show: session.show, update: update)
            } else if let tile = session.currentTile, let chart = session.currentChart {
                StageChart(tile: tile, chart: chart, update: update)
                    .transition(.opacity)
            } else if let tile = session.currentTile {
                StageAward(tile: tile, show: session.show, update: update)
            }
        case .haiku(let index):
            if let haiku = session.currentHaiku {
                StageHaiku(haiku: haiku, number: index + 1, of: session.finaleHaikus.count)
            }
        case .scoreboard:
            if session.isWrapScreen {
                StageWrap(serverName: serverName)
            } else {
                StageScoreboard(scores: session.show.scoreboard)
            }
        }
    }
}

// MARK: Stand by

/// The host's "Please stand by" screen: before the show, or any time something needs fixing.
private struct StageStandBy: View {
    let serverName: String

    var body: some View {
        VStack(spacing: 28) {
            EmojiImage("📺", size: 176)
            Text("Please stand by")
                .font(.system(size: 96, weight: .heavy))
            Text("\(serverName) Awards will be right back")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

// MARK: Full chart

/// A revealed award's whole board as horizontal bars, winners in yellow. Rows shrink to fit up to 25 bars.
private struct StageChart: View {
    let tile: AwardShow.Tile
    let chart: AwardShow.Chart
    let update: (_ change: (inout ShowSession) -> Void) -> Void
    @Environment(\.stageIsSnapshot) private var isSnapshot

    /// The bars' area: the stage minus the header and footer.
    private static let barsHeight: CGFloat = 760

    var body: some View {
        let count = CGFloat(max(chart.bars.count, 1))
        let rowHeight = min(64, Self.barsHeight / count)
        let fontSize = max(14, min(30, rowHeight * 0.5))
        VStack(spacing: 16) {
            HStack(spacing: 20) {
                EmojiImage(tile.award.emoji, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(twemoji: tile.award.name, size: 52)
                        .font(.system(size: 52, weight: .heavy))
                    Text(twemoji: "Full chart · \(chart.caption)", size: 26)
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
            }
            VStack(spacing: 0) {
                ForEach(Array(chart.bars.enumerated()), id: \.element.id) { index, bar in
                    row(bar, rank: index + 1, height: rowHeight, fontSize: fontSize)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                Button("◀︎ Back to winner") { update { $0.hideChart() } }
                    .buttonStyle(.plain)
                    .opacity(isSnapshot ? 0 : 1)
                Button("Back to grid") { update { $0.backToGrid() } }
                    .buttonStyle(.plain)
                    .padding(.leading, 24)
                    .opacity(isSnapshot ? 0 : 1)
                Spacer()
                if chart.more > 0 {
                    Text("+\(chart.more) more not shown")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ bar: AwardShow.Chart.Bar, rank: Int, height: CGFloat, fontSize: CGFloat) -> some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(.system(size: fontSize * 0.8, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 44, alignment: .trailing)
            AvatarCircle(userID: bar.people.count == 1 ? bar.people[0] : nil, name: bar.label, colorID: bar.id, size: height * 0.78)
            Text(twemoji: bar.label, size: fontSize)
                .font(.system(size: fontSize, weight: bar.isWinner ? .heavy : .medium))
                .foregroundStyle(bar.isWinner ? .yellow : .white.opacity(0.9))
                .lineLimit(1)
                .frame(width: 340, alignment: .leading)
            GeometryReader { proxy in
                let labelRoom: CGFloat = fontSize * 5
                let width = max(4, (proxy.size.width - labelRoom) * bar.value / chart.maxValue)
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(bar.isWinner ? AnyShapeStyle(Color.yellow.gradient) : AnyShapeStyle(Color.white.opacity(0.32)))
                        .frame(width: width, height: height * 0.62)
                    Text(bar.valueText)
                        .font(.system(size: fontSize * 0.9, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(bar.isWinner ? .yellow : .white.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: height)
    }
}

// MARK: Grid

private struct StageGrid: View {
    let show: AwardShow
    let serverName: String
    let update: (_ change: (inout ShowSession) -> Void) -> Void
    @State private var hoveredColumn: AwardShow.GridColumn?

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 6) {
                Text(twemoji: "🏆 \(serverName) Awards", size: 56)
                    .font(.system(size: 56, weight: .heavy))
                Text(show.progress)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .contentTransition(.numericText())
            }
            HStack(alignment: .top, spacing: 16) {
                ForEach(show.tiles) { column in
                    let hovered = hoveredColumn == column.column
                    VStack(spacing: 12) {
                        Text(twemoji: column.column.title, size: 22)
                            .font(.system(size: 22, weight: .bold))
                            .textCase(.uppercase)
                            .foregroundStyle(column.column.color)
                            .brightness(hovered ? 0.3 : 0)
                            .shadow(color: column.column.color.opacity(hovered ? 0.9 : 0), radius: 10)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(height: 32)
                        ForEach(column.tiles) { tile in
                            StageTile(tile: tile, color: column.column.color)
                                .onTapGesture { update { $0.select(tile.id) } }
                                .contextMenu {
                                    if tile.state != .notRun {
                                        Button("Run Again") { update { $0.runAgain(tile.id) } }
                                    }
                                }
                        }
                    }
                    // A soft glow in the column's colour behind the column under the mouse.
                    .background {
                        RoundedRectangle(cornerRadius: 24)
                            .fill(column.column.color.opacity(0.18))
                            .padding(-10)
                            .blur(radius: 22)
                            .opacity(hovered ? 1 : 0)
                    }
                    .onHover { inside in
                        withAnimation(.easeOut(duration: 0.25)) {
                            if inside { hoveredColumn = column.column } else if hovered { hoveredColumn = nil }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .padding(48)
    }
}

private struct StageTile: View {
    let tile: AwardShow.Tile
    let color: Color
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            switch tile.state {
            case .notRun, .predicting:
                EmojiImage(tile.award.emoji, size: 46)
                Text(twemoji: tile.award.name, size: 17)
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            case .revealed:
                Text(twemoji: tile.award.name, size: 13)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                if let card = tile.mosts {
                    mostsTop(card)
                } else {
                    winners
                }
            }
        }
        .minimumScaleFactor(0.6)
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 130)
        // A revealed Both tile has an extra row, so it keeps its natural height and the column shares out the rest.
        .fixedSize(horizontal: false, vertical: tile.state == .revealed && (tile.isSplit || tile.isSweep))
        .background(background, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(tile.state == .predicting ? .yellow : color.opacity(hovering ? 0.95 : 0.5),
                              lineWidth: tile.state == .predicting ? 4 : hovering ? 2.5 : 1.5)
        }
        // Played tiles fade back so the ones still to come stand out; hovering brings one back up.
        .saturation(faded ? 0.3 : 1)
        .opacity(faded ? 0.55 : 1)
        .shadow(color: tile.state == .predicting ? .yellow.opacity(0.6) : .clear, radius: 16)
        .shadow(color: color.opacity(hovering ? 0.55 : 0), radius: 18, y: 6)
        .scaleEffect(hovering ? 1.05 : 1)
        .zIndex(hovering ? 1 : 0)
        .contentShape(.rect)
        .onHover { inside in
            withAnimation(.spring(duration: 0.3, bounce: 0.3)) { hovering = inside }
        }
        .pointerStyle(.link)
    }

    @ViewBuilder
    private var winners: some View {
        switch tile.revealLayout {
        case .counts:
            winnerNames(tile.everyWinner)
        case .rates:
            winnerNames(tile.everyWinner, stat: tile.rateWinners.first?.valueText)
        case .split:
            VStack(spacing: 2) {
                ForEach(tile.sideLines, id: \.side) { line in
                    sideRow(StageSide(line.side), line.winners, stat: line.stat)
                }
            }
        case .sweep:
            winnerNames(tile.winners)
            HStack(spacing: 8) {
                Label(AwardShow.format(tile.winners[0].value), systemImage: StageSide.overall.icon)
                    .foregroundStyle(StageSide.overall.color)
                Label(tile.rateWinners[0].valueText, systemImage: StageSide.perMessage.icon)
                    .foregroundStyle(StageSide.perMessage.color)
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
        }
                Text(twemoji: tile.guessersLine, size: 13)
                    .font(.system(size: 13))
                    .foregroundStyle(tile.correctGuessers.isEmpty ? .white.opacity(0.5) : .green)
                    .lineLimit(1)
    }

    /// Faces beside the names, not above, so a full column's short tiles keep their size. `stat` is a per-message rate.
    private func winnerNames(_ entries: [Leaderboard.Entry], stat: String? = nil) -> some View {
        HStack(spacing: 8) {
            AvatarStack(people: entries.map(AvatarStack.Face.init(entry:)), size: 26)
            Text(twemoji: entries.map(\.label).formatted(.list(type: .and)), size: 20)
                .font(.system(size: 20, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let stat {
                Text(stat)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.yellow.opacity(0.85))
            }
        }
    }

    /// One side of a Both tile: "Σ face name 889" or "÷ face name 53%".
    private func sideRow(_ side: StageSide, _ entries: [Leaderboard.Entry], stat: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: side.icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(side.color)
                .frame(width: 14)
            AvatarStack(people: entries.map(AvatarStack.Face.init(entry:)), size: 20)
            Text(twemoji: entries.map(\.label).formatted(.list(type: .and)), size: 16)
                .font(.system(size: 16, weight: .bold))
            Spacer(minLength: 2)
            Text(stat)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(side.color.opacity(0.85))
        }
        .lineLimit(1)
    }

    /// A revealed Server Mosts tile: the top pick and its value, where an award shows its winner and who called it.
    @ViewBuilder
    private func mostsTop(_ card: MostsCard) -> some View {
        if card.stat == .mostUsedEmoji {
            MostsEmoji(entry: card.top, size: 30)
        } else {
            Text(twemoji: card.top.label, size: 20)
                .font(.system(size: 20, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        Text(card.stat?.valueLabel(card.top.value) ?? AwardShow.format(card.top.value))
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
    }

    private var faded: Bool { tile.state == .revealed && !hovering }

    private var background: some ShapeStyle {
        switch tile.state {
        case .notRun: AnyShapeStyle(color.opacity(0.22).gradient)
        case .predicting: AnyShapeStyle(Color.yellow.opacity(0.25).gradient)
        case .revealed: AnyShapeStyle(Color.white.opacity(0.08))
        }
    }
}

// MARK: Award

private struct StageAward: View {
    let tile: AwardShow.Tile
    let show: AwardShow
    let update: (_ change: (inout ShowSession) -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.stageIsRevealing) private var isRevealing
    /// How far the reveal has played. An award that's already revealed when it comes on screen starts fully shown.
    @State private var phase: RevealPhase
    /// Bumped on each reveal (and each reset) so the reveal sequence restarts or cancels.
    @State private var revealRun = 0
    @State private var confettiStart: Date?
    /// Whether the winners' emoji bubbles are up: for a few seconds after the winners pop up (see `EmojiBubble`).
    @State private var bubblesUp = false

    /// The reveal's beats: a dimmed drumroll, the winners, the runners-up one by one, then who called it.
    private enum RevealPhase: Comparable {
        case drumroll, winners, runnersUp(Int), guessers
    }

    init(tile: AwardShow.Tile, show: AwardShow, update: @escaping (_ change: (inout ShowSession) -> Void) -> Void) {
        self.tile = tile
        self.show = show
        self.update = update
        _phase = State(initialValue: tile.state == .revealed ? .guessers : .drumroll)
    }

    var body: some View {
        // A per-message reveal, or one quoting a message, is tall, so its header is smaller once it's revealed.
        let compact = (layout != .counts || quotesExamples) && tile.state == .revealed
        VStack(spacing: compact ? 10 : 14) {
            EmojiImage(tile.award.emoji, size: compact ? 96 : 136)
            Text(twemoji: tile.award.name, size: compact ? 64 : 76)
                .font(.system(size: compact ? 64 : 76, weight: .heavy))
                .multilineTextAlignment(.center)
            Text(twemoji: tile.award.goesTo, size: compact ? 30 : 36)
                .font(.system(size: compact ? 30 : 36))
                .foregroundStyle(.white.opacity(0.7))
            if let label = show.scoringLabel(for: tile) {
                Text(label)
                    .font(.system(size: 20, weight: .bold))
                    .textCase(.uppercase)
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
            }
            Spacer(minLength: 8)
            if tile.state != .revealed {
                predictions
            } else if phase > .drumroll {
                reveal
                    .environment(\.showsEmojiBubbles, EmojiBubble.isShown(isSnapshot: isSnapshot, isPoppedUp: bubblesUp))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
            Spacer(minLength: 8)
            HStack {
                Button("◀︎ Back to grid") { update { $0.backToGrid() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .opacity(isSnapshot ? 0 : 1)
                Spacer()
                if tile.state == .predicting, !isSnapshot {
                    Button { update { $0.reveal() } } label: {
                        if isRevealing {
                            Text("Revealing…")
                        } else {
                            HStack(spacing: 10) {
                                Text("Reveal ✦")
                                Text("Space")
                                    .font(.system(size: 16, weight: .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.35)))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(isRevealing ? 0.3 : 0.5))
                    .disabled(isRevealing)
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if tile.state == .revealed, phase > .drumroll, let winnerID = ProfileBackdrop.soloWinnerID(tile.everyWinner) {
                StageWinnerBackdrop(userID: winnerID)
                    .transition(.opacity)
            }
        }
        .overlay {
            if tile.state == .revealed, phase == .drumroll {
                drumroll.transition(.opacity)
            }
        }
        .overlay {
            if let confettiStart, !reduceMotion {
                Confetti(start: confettiStart)
            }
        }
        .onChange(of: tile.state) { old, new in
            if new != .revealed {
                phase = .drumroll
                confettiStart = nil
                bubblesUp = false
            }
            if new != .revealed || old == .predicting { revealRun += 1 }
        }
        .task(id: revealRun) {
            guard tile.state == .revealed, phase == .drumroll else { return }
            try? await playReveal()
        }
    }

    private var drumroll: some View {
        ZStack {
            Color.black.opacity(0.65)
            Text("And it goes to…")
                .font(.system(size: 72, weight: .heavy))
                .phaseAnimator([false, true]) { text, pulse in
                    text.scaleEffect(pulse && !reduceMotion ? 1.05 : 1).opacity(pulse ? 1 : 0.6)
                } animation: { _ in .easeInOut(duration: 0.3) }
        }
        .allowsHitTesting(false)
    }

    /// Plays the reveal's beats in order. Throws when cancelled (the view left, or the award was run again).
    private func playReveal() async throws {
        try await Task.sleep(for: .seconds(1.3))
        let clock = ContinuousClock()
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.6)) { phase = .guessers }
            // The bubbles just appear and disappear.
            bubblesUp = true
            try await Task.sleep(for: .seconds(EmojiBubble.stageSeconds))
            bubblesUp = false
            return
        }
        withAnimation(.spring(duration: 0.6, bounce: 0.45)) {
            phase = .winners
            confettiStart = .now
        }
        // The bubbles pop a beat after the winners land.
        try await Task.sleep(for: .seconds(0.35))
        withAnimation(.spring(duration: 0.45, bounce: 0.5)) { bubblesUp = true }
        let bubblesDown = clock.now + .seconds(EmojiBubble.stageSeconds)
        try await Task.sleep(for: .seconds(0.55))
        for index in 0..<runnerUpSteps {
            withAnimation(.spring(duration: 0.5, bounce: 0.25)) { phase = .runnersUp(index + 1) }
            try await Task.sleep(for: .seconds(0.3))
        }
        try await Task.sleep(for: .seconds(0.3))
        withAnimation(.easeOut(duration: 0.5)) { phase = .guessers }
        let confettiDone = clock.now + .seconds(Confetti.duration)
        if bubblesDown < confettiDone {
            try await Task.sleep(until: bubblesDown, clock: clock)
        }
        withAnimation(.easeOut(duration: 0.6)) { bubblesUp = false }
        try await Task.sleep(until: confettiDone, clock: clock)
        confettiStart = nil
    }

    @ViewBuilder
    private var predictions: some View {
        if !show.isVotingOpen {
            VStack(spacing: 18) {
                Text(show.isVotingStopped ? "Voting is closed for now" : "Voting opens soon")
                    .font(.system(size: 56, weight: .bold))
                Text(show.guessMode == .number ? "Get ready to guess a number" : "Get ready to call the winner")
                    .font(.system(size: 36))
                    .foregroundStyle(.white.opacity(0.6))
                votesIn
            }
        } else {
            VStack(spacing: 18) {
                if show.isVotingRestarted {
                    Label("Voting is open again: fresh start, post your guess!", systemImage: "arrow.clockwise")
                        .font(.system(size: 28, weight: .bold))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(.yellow.opacity(0.2), in: Capsule())
                        .foregroundStyle(.yellow)
                }
                if show.guessMode == .number {
                    numberPrompt
                } else {
                    winnerPrompt
                }
            }
        }
    }

    /// A number round taking guesses: exactly what to guess, how it scores, and whose guesses are in.
    private var numberPrompt: some View {
        VStack(spacing: 18) {
            Text("🔢 Number round")
                .font(.system(size: 24, weight: .bold))
                .textCase(.uppercase)
                .tracking(1.5)
                .foregroundStyle(.yellow)
            Text(twemoji: tile.numberAnswer?.question ?? "Guess the winner's number!", size: 48)
                .font(.system(size: 48, weight: .semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1600)
            Text("Post a number. The closest three guesses score 3, 2, and 1.")
                .font(.system(size: 30))
                .foregroundStyle(.white.opacity(0.7))
            let guesses = show.numberGuesses.count
            Text(guesses == 0 ? "Waiting for guesses…" : "\(guesses) \(guesses == 1 ? "guess" : "guesses") in")
                .font(.system(size: 32))
                .foregroundStyle(.white.opacity(0.6))
                .contentTransition(.numericText())
            votesIn
        }
    }

    private var winnerPrompt: some View {
        VStack(spacing: 18) {
            Text("Who's taking it home? Post your prediction!")
                .font(.system(size: 44, weight: .semibold))
            if let tally = show.tally {
                HStack(spacing: 24) {
                    AvatarStack(people: tally.leaders.map(AvatarStack.Face.init(person:)), size: 76)
                    Text(twemoji: "Leading: \(tally.leaders.map(\.name).formatted(.list(type: .and)))", size: 56)
                        .font(.system(size: 56, weight: .bold))
                        .foregroundStyle(.yellow)
                        .contentTransition(.opacity)
                }
                Text("\(tally.votes) \(tally.votes == 1 ? "vote" : "votes")\(tally.leaders.count > 1 ? " each" : "") · \(tally.total) \(tally.total == 1 ? "prediction" : "predictions") in")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.7))
                    .contentTransition(.numericText())
            } else {
                Text("Waiting for predictions…")
                    .font(.system(size: 36))
                    .foregroundStyle(.white.opacity(0.6))
            }
            votesIn
        }
    }

    /// Everyone whose vote landed, newest last, so voters can spot theirs. Older names give way to "+N more".
    @ViewBuilder
    private var votesIn: some View {
        let voters = show.votesIn
        if !voters.isEmpty {
            let (shown, earlier) = AwardShow.newestVotesIn(voters, limit: 24)
            VStack(spacing: 10) {
                Text(show.guessMode == .number ? "Guesses in" : "Votes in")
                    .font(.system(size: 22, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.5))
                FlowLayout(spacing: 10) {
                    if earlier > 0 {
                        Text("+\(earlier) more")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                    }
                    ForEach(shown) { voter in
                        HStack(spacing: 10) {
                            AvatarCircle(userID: voter.id, name: voter.name, colorID: voter.id, size: 34)
                            Text(twemoji: "✓ \(voter.name)", size: 24)
                                .font(.system(size: 24, weight: .semibold))
                                .lineLimit(1)
                                .frame(maxWidth: 260)
                        }
                            .padding(.leading, 5)
                            .padding(.trailing, 16)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.1), in: .capsule)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(maxWidth: 1500)
            }
            .padding(.top, 12)
        }
    }

    /// Reaction GIF Dispenser shows each person's go-to GIF with them. Not in a two-sided reveal: there's no room.
    private var playsGIFs: Bool { show.playsGIFs(tile) && !isTwoSided }

    private var layout: AwardShow.Tile.RevealLayout { tile.revealLayout }

    /// Whether the one-sided reveal quotes a winner's matching message (one or two winners on a message award).
    private var quotesExamples: Bool {
        guard !isTwoSided, !playsGIFs else { return false }
        let winners = soloWinners
        return winners.count <= 2 && winners.contains { show.example(for: $0.entry, on: tile) != nil }
    }

    /// Both mode with a winner each way: the reveal has two sides, so the header is shorter.
    private var isTwoSided: Bool { layout == .split || layout == .sweep }

    /// A row on stage: a board entry, with its per-message row when it's ranked by rate.
    private struct RevealRow: Identifiable {
        var entry: Leaderboard.Entry
        var rate: RateBoard.Row?
        var id: String { entry.id }

        init(_ entry: Leaderboard.Entry) { self.entry = entry }
        init(_ rate: RateBoard.Row) { entry = rate.entry; self.rate = rate }
    }

    /// The one-sided reveal's winners: the count winners, or the per-message ones.
    private var soloWinners: [RevealRow] {
        layout == .rates ? tile.rateWinners.map(RevealRow.init) : tile.winners.map(RevealRow.init)
    }

    private var soloRunnersUp: [RevealRow] {
        layout == .rates ? show.rateRunnersUp(for: tile.id).map(RevealRow.init) : show.runnersUp(for: tile.id).map(RevealRow.init)
    }

    /// Each side of a two-sided reveal has two runners-up.
    private var countSideRunnersUp: [Leaderboard.Entry] { Array(show.runnersUp(for: tile.id).prefix(2)) }
    private var rateSideRunnersUp: [RateBoard.Row] { show.rateRunnersUp(for: tile.id, count: 2) }

    /// How many runner-up beats the reveal plays. Both sides' runners-up come in together.
    private var runnerUpSteps: Int {
        isTwoSided ? max(countSideRunnersUp.count, rateSideRunnersUp.count) : soloRunnersUp.count
    }

    /// How many runners-up are showing so far.
    private var shownRunnersUp: Int {
        switch phase {
        case .drumroll, .winners: 0
        case .runnersUp(let count): count
        case .guessers: .max
        }
    }

    @ViewBuilder
    private var reveal: some View {
        switch layout {
        case .counts, .rates: soloReveal
        case .split: splitReveal
        case .sweep: sweepReveal
        }
    }

    private var soloReveal: some View {
        VStack(spacing: 28) {
            let winners = soloWinners
            let mentioners = winners.count == 1 ? show.topMentioners(of: winners[0].entry, on: tile) : []
            // A big rate and the mentioners row don't both fit at full size.
            let tight = layout == .rates && !mentioners.isEmpty
            // Extras (a quoted message, who pinged them) go beside the winners when the row fits the stage's width,
            // else under them.
            ViewThatFits(in: .horizontal) {
                winnersRow(winners, mentioners: mentioners, tight: tight, extrasBeside: true)
                VStack(spacing: quotesExamples ? 20 : 28) {
                    winnersRow(winners, mentioners: mentioners, tight: tight, extrasBeside: false)
                    if !mentioners.isEmpty {
                        StageMentioners(entries: mentioners)
                    }
                }
            }
            let runnersUp = soloRunnersUp
            if !runnersUp.isEmpty {
                HStack(alignment: .top, spacing: 48) {
                    ForEach(Array(runnersUp.enumerated()), id: \.element.id) { index, row in
                        let entry = row.entry
                        VStack(spacing: 10) {
                            if let message = show.likedMessage(for: entry, on: tile) {
                                StageLikedRunnerUp(message: message, countLabel: show.likeCountLabel(message.likes))
                            } else {
                                StagePerson(entry: entry, size: playsGIFs || tight || quotesExamples ? 64 : 90, nameSize: 24, highlight: false,
                                            share: show.share(for: entry, on: tile), rate: row.rate)
                            }
                            if playsGIFs {
                                StageGIF(ref: show.gif(for: entry, on: tile), width: 220, height: 124)
                            }
                        }
                        .modifier(StageRunnerUpEntrance(shown: index < shownRunnersUp, reduceMotion: reduceMotion))
                    }
                }
                .opacity(0.85)
            }
            guessersRow
        }
    }

    /// The one-sided reveal's winners in a row. With `extrasBeside`, each winner's quote (and the mentioners, for a
    /// single winner) sit to their right; otherwise the quote sits under them and the caller puts the mentioners below.
    private func winnersRow(_ winners: [RevealRow], mentioners: [Leaderboard.Entry], tight: Bool, extrasBeside: Bool) -> some View {
        HStack(alignment: extrasBeside ? .center : .top, spacing: 64) {
            ForEach(winners) { row in
                let winner = row.entry
                if let message = show.likedMessage(for: winner, on: tile) {
                    StageLikedMessage(message: message, countLabel: show.likeCountLabel(message.likes),
                                      isShared: winners.count > 1)
                } else if playsGIFs {
                    // The GIF beside the winner, smaller when several share the award.
                    let isShared = winners.count > 1
                    HStack(spacing: 32) {
                        StagePerson(entry: winner, size: isShared ? 110 : 140, nameSize: isShared ? 36 : 44, highlight: true,
                                    share: show.share(for: winner, on: tile), rate: row.rate)
                            .frame(maxWidth: isShared ? 260 : 400)
                            .fixedSize(horizontal: true, vertical: false)
                        StageGIF(ref: show.gif(for: winner, on: tile), width: isShared ? 300 : 440, height: isShared ? 169 : 248)
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.yellow, lineWidth: 4) }
                            .shadow(color: .yellow.opacity(0.35), radius: 24)
                    }
                } else {
                    // A message award quotes one of the winner's matches; there's only room when one or two win.
                    let example = winners.count <= 2 ? show.example(for: winner, on: tile) : nil
                    let beside = extrasBeside && (example != nil || !mentioners.isEmpty)
                    let size: CGFloat = switch winners.count {
                    case 1: tight ? 150 : example == nil || beside ? 200 : 120
                    case 2: example == nil || beside ? 180 : 110
                    default: 140
                    }
                    let person = StagePerson(entry: winner, size: size, nameSize: tight ? 40 : 48, highlight: true,
                                             share: show.share(for: winner, on: tile), rate: row.rate)
                    if beside {
                        HStack(alignment: .center, spacing: 48) {
                            person.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 24) {
                                if let example {
                                    StageExampleQuote(example: example, isShared: winners.count > 1, isBeside: true)
                                }
                                if !mentioners.isEmpty {
                                    StageMentioners(entries: mentioners)
                                }
                            }
                        }
                    } else {
                        VStack(spacing: 16) {
                            person
                            if let example {
                                StageExampleQuote(example: example, isShared: winners.count > 1)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Both mode, different winners: most overall on the left, per message on the right, each with two runners-up.
    /// When the spotlight hands the big spot to per message, it's on the left and most overall is smaller on the right.
    private var splitReveal: some View {
        VStack(spacing: 24) {
            HStack(alignment: .top, spacing: 0) {
                let sides = tile.sides
                sideColumn(sides[0], prominent: true)
                Rectangle()
                    .fill(.white.opacity(0.15))
                    .frame(width: 2, height: 500)
                    .padding(.horizontal, 40)
                sideColumn(sides[1], prominent: !tile.perMessageLeads)
            }
            guessersRow
        }
    }

    private func sideColumn(_ side: AwardShow.Tile.Side, prominent: Bool) -> some View {
        switch side {
        case .overall:
            StageSideColumn(side: .overall, winners: tile.winners, stat: countStat(tile.winners[0]),
                            runnersUp: countSideRunnersUp.map { ($0, countRunnerUpText($0)) },
                            shownRunnersUp: shownRunnersUp, reduceMotion: reduceMotion, prominent: prominent)
        case .perMessage:
            StageSideColumn(side: .perMessage, winners: tile.rateWinners.map(\.entry), stat: rateStat(tile.rateWinners[0]),
                            runnersUp: rateSideRunnersUp.map { ($0.entry, $0.runnerUpText) },
                            shownRunnersUp: shownRunnersUp, reduceMotion: reduceMotion, prominent: prominent)
        }
    }

    /// Both mode, the same winner both ways: them once, a "Sweeps both!" badge, both stats, and each side's runners-up.
    private var sweepReveal: some View {
        VStack(spacing: 22) {
            VStack(spacing: 14) {
                StageWinnerFaces(winners: tile.winners, size: 180, nameSize: 56)
                Text("Sweeps both!")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .background(LinearGradient(colors: [.yellow, .cyan], startPoint: .leading, endPoint: .trailing), in: .capsule)
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 12) {
                        StageSidePill(side: .overall, size: 18)
                        StageStatBlock(stat: countStat(tile.winners[0]), color: StageSide.overall.color, bigSize: 56)
                    }
                    .frame(width: 440)
                    Rectangle().fill(.white.opacity(0.15)).frame(width: 2, height: 190)
                    VStack(spacing: 12) {
                        StageSidePill(side: .perMessage, size: 18)
                        StageStatBlock(stat: rateStat(tile.rateWinners[0]), color: StageSide.perMessage.color, bigSize: 56)
                    }
                    .frame(width: 440)
                }
            }
            HStack(alignment: .top, spacing: 80) {
                sweepRunnersUp("Runners-up · most overall", countSideRunnersUp.map { ($0, countRunnerUpText($0)) })
                sweepRunnersUp("Runners-up · per message", rateSideRunnersUp.map { ($0.entry, $0.runnerUpText) })
            }
            guessersRow
        }
    }

    @ViewBuilder
    private func sweepRunnersUp(_ title: String, _ entries: [(Leaderboard.Entry, String)]) -> some View {
        if !entries.isEmpty {
            VStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.45))
                StageSmallRunnersUp(entries: entries, shown: shownRunnersUp, reduceMotion: reduceMotion)
            }
        }
    }

    /// A count winner's stat: the big count, then their share of the total (or the board's detail) and "out of N".
    private func countStat(_ entry: Leaderboard.Entry) -> StageStat {
        let share = show.share(for: entry, on: tile)
        return StageStat(big: AwardShow.format(entry.value), caption: share == nil ? entry.detail : nil,
                         share: share?.percentText, faint: share?.outOfText)
    }

    private func rateStat(_ row: RateBoard.Row) -> StageStat {
        StageStat(big: row.valueText, caption: row.captionText, faint: row.detailText)
    }

    /// "412 · 11%".
    private func countRunnerUpText(_ entry: Leaderboard.Entry) -> String {
        AwardShow.format(entry.value) + (show.share(for: entry, on: tile).map { " · \($0.percentOnlyText)" } ?? "")
    }

    @ViewBuilder
    private var guessersRow: some View {
        if tile.guessMode == .number {
            numberResultRow
                .opacity(phase == .guessers ? 1 : 0)
                .offset(y: phase == .guessers || reduceMotion ? 0 : 20)
        } else {
            callersRow
        }
    }

    /// A number round's result: the real number, then the closest guesses with their points.
    private var numberResultRow: some View {
        HStack(spacing: 28) {
            if let answer = tile.numberAnswer {
                VStack(spacing: 2) {
                    Text("The number")
                        .font(.system(size: 18, weight: .bold))
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                    Text(answer.text)
                        .font(.system(size: 52, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.yellow)
                }
                Rectangle().fill(.white.opacity(0.2)).frame(width: 2, height: 70)
            }
            if tile.numberScores.isEmpty {
                Text("Nobody guessed")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                let scores = tile.numberScores
                ForEach(scores.prefix(5), id: \.guesser.id) { score in
                    HStack(spacing: 10) {
                        AvatarCircle(userID: score.guesser.id, name: score.guesser.name, colorID: score.guesser.id, size: 44)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(twemoji: score.guesser.name, size: 24)
                                .font(.system(size: 24, weight: .semibold))
                                .lineLimit(1)
                            Text("guessed \(AwardShow.format(score.guess))")
                                .font(.system(size: 20))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .frame(maxWidth: 200, alignment: .leading)
                        Text("+\(score.points)")
                            .font(.system(size: 28, weight: .heavy))
                            .foregroundStyle(.green)
                    }
                }
                if scores.count > 5 {
                    Text("+\(scores.count - 5) more")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
    }

    private var callersRow: some View {
        HStack(spacing: 16) {
            // The faces of the names the line spells out: all of up to three, else the first two.
            let guessers = tile.correctGuessers
            AvatarStack(people: guessers.prefix(guessers.count <= 3 ? 3 : 2).map(AvatarStack.Face.init(person:)), size: 48)
            Text(twemoji: tile.stageGuessersLine, size: 32)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(tile.correctGuessers.isEmpty ? .white.opacity(0.6) : .green)
        }
            .opacity(phase == .guessers ? 1 : 0)
            .offset(y: phase == .guessers || reduceMotion ? 0 : 20)
    }
}

/// A runner-up slides in from the right when their beat comes.
private struct StageRunnerUpEntrance: ViewModifier {
    let shown: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown || reduceMotion ? 0 : 80)
    }
}

/// The two ways to win in Both mode.
private enum StageSide {
    case overall, perMessage

    init(_ side: AwardShow.Tile.Side) {
        self = side == .overall ? .overall : .perMessage
    }

    var title: String { self == .overall ? "Most overall" : "Per message" }
    var icon: String { self == .overall ? "sum" : "divide" }
    var color: Color { self == .overall ? .yellow : .cyan }
}

/// "Σ MOST OVERALL" or "÷ PER MESSAGE" in its side's color.
private struct StageSidePill: View {
    let side: StageSide
    var size: CGFloat = 22

    var body: some View {
        Label(side.title, systemImage: side.icon)
            .font(.system(size: size, weight: .bold))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(side.color)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.3)
            .background(side.color.opacity(0.14), in: .capsule)
    }
}

/// Under a winner: a big number, a line under it, their share of the total, and a faint raw line, each optional.
private struct StageStat {
    var big: String
    var caption: String? = nil
    var share: String? = nil
    var faint: String? = nil
}

private struct StageStatBlock: View {
    let stat: StageStat
    let color: Color
    var bigSize: CGFloat = 64

    var body: some View {
        VStack(spacing: 4) {
            Text(stat.big)
                .font(.system(size: bigSize, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
            if let caption = stat.caption {
                Text(twemoji: caption, size: bigSize * 0.4)
                    .font(.system(size: bigSize * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            if let share = stat.share {
                Text(twemoji: share, size: bigSize * 0.34)
                    .font(.system(size: bigSize * 0.34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 4)
            }
            if let faint = stat.faint {
                Text(faint)
                    .font(.system(size: bigSize * 0.28))
                    .foregroundStyle(.white.opacity(0.38))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// The winners' faces with a yellow ring and their names under them. Tied winners sit side by side, smaller.
private struct StageWinnerFaces: View {
    let winners: [Leaderboard.Entry]
    let size: CGFloat
    let nameSize: CGFloat
    @Environment(\.stageAvatars) private var avatars

    var body: some View {
        let faceSize = winners.count > 1 ? size * 0.7 : size
        VStack(spacing: size * 0.09) {
            HStack(spacing: 24) {
                ForEach(winners) { winner in
                    AvatarCircle(userID: winner.people.count == 1 ? winner.people[0] : nil, name: winner.label,
                                 colorID: winner.id, size: faceSize)
                        .overlay { Circle().strokeBorder(.yellow, lineWidth: 6) }
                        .shadow(color: .yellow.opacity(0.5), radius: 24)
                        .emojiBubbles(avatars.emojiBubbles(for: winner), avatarSize: faceSize)
                }
            }
            Text(twemoji: winners.map(\.label).formatted(.list(type: .and)), size: nameSize)
                .font(.system(size: nameSize, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// One side of a Both reveal: the side's pill, its winners, their stat, and that side's runners-up.
private struct StageSideColumn: View {
    let side: StageSide
    let winners: [Leaderboard.Entry]
    let stat: StageStat
    let runnersUp: [(Leaderboard.Entry, String)]
    let shownRunnersUp: Int
    let reduceMotion: Bool
    /// The big spot. The spotlight's secondary side (most overall) is smaller and dimmer.
    var prominent = true

    var body: some View {
        VStack(spacing: 18) {
            StageSidePill(side: side, size: prominent ? 22 : 18)
            StageWinnerFaces(winners: winners, size: prominent ? 170 : 120, nameSize: prominent ? 52 : 38)
            StageStatBlock(stat: stat, color: side.color, bigSize: prominent ? 64 : 46)
            StageSmallRunnersUp(entries: runnersUp, shown: shownRunnersUp, reduceMotion: reduceMotion)
                .padding(.top, 14)
        }
        .opacity(prominent ? 1 : 0.85)
        .padding(.top, prominent ? 0 : 40)
        .frame(width: 720)
    }
}

/// Runners-up in a row, each a small face beside their name and stat line.
private struct StageSmallRunnersUp: View {
    let entries: [(Leaderboard.Entry, String)]
    let shown: Int
    let reduceMotion: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            ForEach(Array(entries.enumerated()), id: \.element.0.id) { index, item in
                let (entry, stat) = item
                HStack(spacing: 10) {
                    AvatarCircle(userID: entry.people.count == 1 ? entry.people[0] : nil, name: entry.label, colorID: entry.id, size: 48)
                        .overlay { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 2) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(twemoji: entry.label, size: 22)
                            .font(.system(size: 22, weight: .semibold))
                        Text(stat)
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: 260, alignment: .leading)
                    .fixedSize()
                }
                .modifier(StageRunnerUpEntrance(shown: index < shown, reduceMotion: reduceMotion))
            }
        }
        .opacity(0.85)
    }
}

/// A lone winner's banner, blurred and dimmed behind the whole reveal and brightest around them. It moves on the live
/// stage when animated (unless Reduce Motion is on) and is still in posted slides. With no banner, a soft glow in their
/// profile color, or nothing when they have neither.
private struct StageWinnerBackdrop: View {
    let userID: String
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.animatesProfileArt) private var animates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let art = avatars.art(userID: userID)
        let backdrop = ProfileBackdrop(art: art, animates: animates, isSnapshot: isSnapshot, reduceMotion: reduceMotion,
                                       isProfilePending: avatars.isProfilePending(userID: userID), postsMotion: motion != nil)
        ZStack {
            if backdrop.still != nil || backdrop.isProfilePending {
                ProfileBannerView(backdrop: backdrop)
                    .blur(radius: 24)
                    .overlay { Color.black.opacity(0.35) }
                    .mask {
                        RadialGradient(colors: [.black, .black.opacity(0.5), .clear], center: UnitPoint(x: 0.5, y: 0.55),
                                       startRadius: 100, endRadius: 1000)
                    }
            } else if art?.accentColor != nil || art?.avatarColor != nil {
                // Their profile color, else their avatar's main color, glows behind them (plain slate doesn't).
                RadialGradient(colors: [Color(backdrop.fade).opacity(0.55), .clear], center: UnitPoint(x: 0.5, y: 0.55),
                               startRadius: 0, endRadius: 800)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// Certified Banger's winning message: the author beside a quote of the message, with its likes and top reaction.
/// Long messages stop at a few lines.
/// One of a message-award winner's matching messages, quoted under their name: "the quick brown fox…", #general · Mar 4.
private struct StageExampleQuote: View {
    let example: AwardExamples.Example
    /// Narrower when two winners sit side by side.
    let isShared: Bool
    /// Beside the winner rather than under them: reads from the left.
    var isBeside = false

    var body: some View {
        let quoteSize: CGFloat = isShared ? 26 : 32
        VStack(alignment: isBeside ? .leading : .center, spacing: 8) {
            Text(twemoji: "“\(AwardExamples.truncated(example.text, limit: isShared ? 80 : 130))”", size: quoteSize)
                .font(.system(size: quoteSize, weight: .semibold))
                .multilineTextAlignment(isBeside ? .leading : .center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(example.channel) · \(example.date.formatted(.dateTime.month(.abbreviated).day()))")
                .font(.system(size: isShared ? 20 : 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 16)
        .frame(maxWidth: isShared ? 560 : 1000)
        .background(.white.opacity(0.1), in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.yellow.opacity(0.5), lineWidth: 3) }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct StageLikedMessage: View {
    let message: LikedMessage
    let countLabel: String
    /// Smaller when messages tie and sit side by side.
    let isShared: Bool

    var body: some View {
        let quoteSize: CGFloat = isShared ? 30 : 40
        HStack(alignment: .center, spacing: isShared ? 28 : 48) {
            VStack(spacing: 12) {
                AvatarCircle(userID: message.authorID, name: message.authorName, colorID: message.authorID, size: isShared ? 110 : 160)
                    .overlay { Circle().strokeBorder(.yellow, lineWidth: 6) }
                    .shadow(color: .yellow.opacity(0.5), radius: 24)
                Text(twemoji: message.authorName, size: isShared ? 32 : 44)
                    .font(.system(size: isShared ? 32 : 44, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: isShared ? 220 : 340)
            VStack(alignment: .leading, spacing: 20) {
                // A caption takes the room of two quote lines, so its picture is shorter. Sized so the runners-up still fit.
                LikedMessageContent(message: message, maxImageHeight: message.caption == nil ? (isShared ? 220 : 300) : (isShared ? 150 : 200),
                                    maxImageWidth: isShared ? 488 : 968,
                                    badgeSize: isShared ? 26 : 32,
                                    cornerRadius: 18, spacing: 18) { text, isCaption in
                    Text(twemoji: "“\(text)”", size: quoteSize)
                        .font(.system(size: quoteSize, weight: .semibold))
                        .lineLimit(isCaption ? 2 : isShared ? 5 : 4)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 28)
                    .frame(width: isShared ? 560 : 1040, alignment: .leading)
                    .background(.white.opacity(0.1), in: .rect(cornerRadius: 28))
                    .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.yellow.opacity(0.6), lineWidth: 3) }
                HStack(spacing: 14) {
                    if let top = message.topReaction {
                        EmojiImage(top, size: isShared ? 36 : 48)
                    }
                    Text(countLabel)
                        .font(.system(size: isShared ? 32 : 42, weight: .heavy, design: .rounded))
                        .foregroundStyle(.yellow)
                }
                .padding(.leading, 12)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A Certified Banger runner-up: avatar, name, a short quote, and the count.
private struct StageLikedRunnerUp: View {
    let message: LikedMessage
    let countLabel: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            AvatarCircle(userID: message.authorID, name: message.authorName, colorID: message.authorID, size: 72)
                .overlay { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 2) }
            VStack(alignment: .leading, spacing: 6) {
                Text(twemoji: message.authorName, size: 26)
                    .font(.system(size: 26, weight: .semibold))
                    .lineLimit(1)
                LikedMessageContent(message: message, maxImageHeight: 64, maxImageWidth: 440, badgeSize: 16, cornerRadius: 8, spacing: 6) { text, isCaption in
                    Text(twemoji: "“\(text)”", size: 22)
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(isCaption ? 1 : 2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if let top = message.topReaction {
                        EmojiImage(top, size: 24)
                    }
                    Text(countLabel)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundStyle(.yellow)
                }
            }
        }
        .frame(width: 560, alignment: .leading)
        .padding(18)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 20))
    }
}

/// Most Wanted's "pinged most by": the people who @mentioned the winner most, each with their count.
private struct StageMentioners: View {
    let entries: [Leaderboard.Entry]

    var body: some View {
        VStack(spacing: 12) {
            Text("Pinged most by")
                .font(.system(size: 22, weight: .bold))
                .textCase(.uppercase)
                .foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 20) {
                ForEach(entries) { entry in
                    HStack(spacing: 14) {
                        AvatarCircle(userID: entry.people.first, name: entry.label, colorID: entry.id, size: 52)
                        // Capped so three long names still fit across the stage.
                        Text(twemoji: entry.label, size: 28)
                            .font(.system(size: 28, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: 380)
                        Text(AwardShow.format(entry.value))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(.yellow)
                    }
                    .fixedSize()
                    .padding(.leading, 8)
                    .padding(.trailing, 24)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.08), in: .capsule)
                }
            }
        }
    }
}

// MARK: Server Mosts

/// A Server Mosts tile on screen: no predictions, just the stat's top pick shown big and the runners-up with their values.
private struct StageMosts: View {
    let tile: AwardShow.Tile
    let card: MostsCard
    let show: AwardShow
    let update: (_ change: (inout ShowSession) -> Void) -> Void
    @Environment(\.stageIsSnapshot) private var isSnapshot

    private var isEmoji: Bool { card.stat == .mostUsedEmoji }
    /// Most-posted GIF plays the GIFs themselves.
    private var isGIF: Bool { show.playsGIFs(tile) }

    var body: some View {
        VStack(spacing: 14) {
            EmojiImage(tile.award.emoji, size: isGIF ? 64 : 110)
            Text(twemoji: tile.award.name, size: 72)
                .font(.system(size: 72, weight: .heavy))
                .multilineTextAlignment(.center)
            Text(twemoji: tile.award.goesTo, size: 32)
                .font(.system(size: 32))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Spacer(minLength: 8)
            top
            if !card.runnersUp.isEmpty {
                HStack(alignment: .top, spacing: 28) {
                    ForEach(Array(card.runnersUp.enumerated()), id: \.element.id) { index, entry in
                        runnerUp(rank: index + 2, entry)
                    }
                }
                .padding(.top, isGIF ? 16 : 28)
            }
            Spacer(minLength: 8)
            HStack {
                Button("◀︎ Back to grid") { update { $0.backToGrid() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .opacity(isSnapshot ? 0 : 1)
                Spacer()
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The top pick: the emoji itself for Most-used emoji (with a custom emoji's `:name:`), else its label.
    private var top: some View {
        VStack(spacing: 12) {
            if isGIF {
                StageGIF(ref: show.gif(for: card.top, on: tile), width: 560, height: 315)
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.yellow, lineWidth: 5) }
                    .shadow(color: .yellow.opacity(0.4), radius: 30)
                Text(twemoji: card.top.label, size: 48)
                    .font(.system(size: 48, weight: .heavy))
                    .foregroundStyle(.yellow)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            } else if isEmoji {
                MostsEmoji(entry: card.top, size: 200)
                    .shadow(color: .yellow.opacity(0.4), radius: 30)
                if CustomEmoji(entryID: card.top.id) != nil {
                    Text(card.top.label).font(.system(size: 40, weight: .semibold))
                }
            } else {
                Text(twemoji: card.top.label, size: 96)
                    .font(.system(size: 96, weight: .heavy))
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .shadow(color: .yellow.opacity(0.35), radius: 24)
            }
            Text(valueLabel(card.top.value))
                .font(.system(size: isGIF ? 32 : 40, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func runnerUp(rank: Int, _ entry: Leaderboard.Entry) -> some View {
        VStack(spacing: 10) {
            // "2nd", not "#2", which reads like a channel name.
            Text("\(rank)" + MostsCard.ordinalSuffix(rank))
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
            if isGIF {
                StageGIF(ref: show.gif(for: entry, on: tile), width: 264, height: 150)
                Text(twemoji: entry.label, size: 22)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
            } else if isEmoji {
                MostsEmoji(entry: entry, size: 72)
                if CustomEmoji(entryID: entry.id) != nil {
                    Text(entry.label).font(.system(size: 20)).lineLimit(1)
                }
            } else {
                Text(twemoji: entry.label, size: 30)
                    .font(.system(size: 30, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
            }
            Text(valueLabel(entry.value))
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
        .padding(isGIF ? 14 : 18)
        .frame(width: 300)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 18))
    }

    private func valueLabel(_ value: Double) -> String {
        card.stat?.valueLabel(value) ?? AwardShow.format(value)
    }
}

/// A one-shot burst of confetti from behind the winners, drawn in a Canvas. Each piece flies out, slows,
/// falls and flutters, then the whole burst fades out by `duration`.
private struct Confetti: View {
    let start: Date
    static let duration: TimeInterval = 4

    private struct Piece {
        var angle = Double.random(in: -.pi * 0.85 ... -.pi * 0.15)
        var speed = Double.random(in: 900...2200)
        var spin = Double.random(in: -8...8)
        var flutter = Double.random(in: 4...12)
        var size = CGSize(width: .random(in: 10...20), height: .random(in: 6...11))
        var color = [Color.yellow, .pink, .orange, .mint, .cyan, .purple, .white].randomElement()!
    }

    private static let pieces = (0..<160).map { _ in Piece() }
    /// Air drag and gravity, in stage points per second.
    private static let drag = 1.6, gravity = 900.0

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSince(start)
            Canvas { canvas, size in
                guard time < Self.duration else { return }
                let origin = CGPoint(x: size.width / 2, y: size.height * 0.55)
                // Linear drag: the burst slows quickly, then settles into a steady fall.
                let slowed = (1 - exp(-Self.drag * time)) / Self.drag
                let fall = Self.gravity / Self.drag * (time - slowed)
                canvas.opacity = min(1, (Self.duration - time) / 1.2)
                for piece in Self.pieces {
                    var context = canvas
                    context.translateBy(x: origin.x + cos(piece.angle) * piece.speed * slowed,
                                        y: origin.y + sin(piece.angle) * piece.speed * slowed + fall)
                    context.rotate(by: .radians(piece.spin * time))
                    context.scaleBy(x: cos(piece.flutter * time), y: 1)
                    context.fill(Path(CGRect(origin: CGPoint(x: -piece.size.width / 2, y: -piece.size.height / 2), size: piece.size)),
                                 with: .color(piece.color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Who's who for the stage's avatar circles: the server's people, their fetched profiles, and where their pictures
/// (avatars, banners, decorations) are cached. No cache (as in previews) means initials only.
struct StageAvatars {
    var guildID = ""
    var users: [String: ArchivedUser] = [:]
    /// Banners and profile colors by user ID, from `ProfileCache`.
    var profiles: [String: UserProfile] = [:]
    var cache: AvatarCache?
    /// People a running profile fetch hasn't reached yet.
    var pendingProfileIDs: Set<String> = []
    /// Pictures in liked messages. Nil in previews and tests: messages show their text.
    var likedImages: LikedImageCache?
    /// Everyone's top emoji and GIF by user ID (`ServerResults.recapFavorites`), for the winners' emoji bubbles.
    var favorites: [String: PersonalRecap.Favorites] = [:]

    /// The emoji bubbles for a row's people: one for a lone winner, one each for a pair.
    func emojiBubbles(for entry: Leaderboard.Entry) -> [EmojiBubble] {
        EmojiBubble.bubbles(for: entry, favorites: favorites)
    }

    /// True while their profile (banner and color) is still on its way, so their backdrop shows it's loading rather
    /// than a plain black fill. False once it arrives or fails, and for anyone the fetch isn't getting. Someone with
    /// an older saved profile (a refresh) keeps showing that.
    func isProfilePending(userID: String?) -> Bool {
        guard let userID else { return false }
        return profiles[userID] == nil && pendingProfileIDs.contains(userID)
    }

    /// A person's banner, profile color, and decoration here. Nil for a pair or someone not in the archive.
    func art(userID: String?) -> ProfileArt? {
        guard let userID, let user = users[userID] else { return nil }
        var art = ProfileArt(userID: userID, guildID: guildID, user: user, profile: profiles[userID])
        // Without a profile color, their avatar's main color fills instead. Read from the cached avatar file, which
        // is downloaded before any posted image is drawn, so snapshots get it too.
        if art.accentColor == nil, let file = cache?.fileURL(for: user) {
            art.avatarColor = AvatarColorCache.shared.color(of: file)
        }
        return art
    }
}

extension EnvironmentValues {
    @Entry var stageAvatars = StageAvatars()
    /// True when the stage is drawn once as a still image to post, not shown live: no controls, and avatars
    /// are read straight from the cache since there's no time to load them.
    @Entry var stageIsSnapshot = false
    /// True while a reveal waits on its last read of the vote channel, so the stage's Reveal button shows it's on its way.
    @Entry var stageIsRevealing = false
    /// True on the live stage, where animated avatar decorations (and, later, banners) move. Everywhere else, and in
    /// snapshots, they're still.
    @Entry var animatesProfileArt = false
}

/// A person's avatar, loaded from the cache in the background (or right away in a snapshot). Initials on a steady color show until it loads,
/// and stay when there's no avatar, no saved profile (archives from before avatars need a rescan), or the download fails.
/// Their avatar decoration ("frame") is drawn over it, a little bigger, moving only where `animatesProfileArt` is on.
struct AvatarCircle: View {
    /// Nil for a pair, which always shows initials.
    let userID: String?
    let name: String
    let colorID: String
    let size: CGFloat
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @State private var image: NSImage?

    var body: some View {
        Text(AwardShow.initials(name))
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(StagePerson.color(for: colorID).gradient, in: .circle)
            .overlay {
                if let image = image ?? (isSnapshot ? avatars.cachedImage(userID: userID) : nil) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(.circle)
                        .transition(.opacity)
                }
            }
            .overlay { AvatarDecoration(art: avatars.art(userID: userID), size: size) }
            .task(id: user) {
                image = nil
                guard let user, let cache = avatars.cache,
                      let data = await cache.imageData(for: user, guildID: avatars.guildID) else { return }
                withAnimation(.easeIn(duration: 0.2)) { image = NSImage(data: data) }
            }
    }

    private var user: ArchivedUser? { userID.flatMap { avatars.users[$0] } }
}

/// An avatar decoration drawn centered over an avatar of `size`, at `scale` times its size (Discord's frames overhang
/// the avatar). Still unless `animatesProfileArt` is on and it's not a snapshot (or it's a moving post); nothing when
/// they wear none.
struct AvatarDecoration: View {
    static let scale: CGFloat = 1.2

    let art: ProfileArt?
    let size: CGFloat
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.animatesProfileArt) private var animates
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var still: NSImage?
    @State private var frames: GIFFrames?

    private var animated: Bool { animates && (!isSnapshot || motion != nil) }
    private var stillImage: CDNImage? { art?.decoration() }
    private var movingImage: CDNImage? { animated ? art?.decoration(animated: true) : nil }

    var body: some View {
        ZStack {
            if let frames {
                AnimatedFrames(frames: frames, isPaused: reduceMotion)
            } else if isSnapshot, movingImage?.isAnimated == true,
                      let frame = motion?.frame(for: movingImage.flatMap { avatars.cache?.fileURL(for: $0) }) {
                Image(decorative: frame, scale: 1).resizable().scaledToFit()
            } else if let image = still ?? (isSnapshot ? stillImage.flatMap(avatars.cachedImage) : nil) {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
        .frame(width: size * Self.scale, height: size * Self.scale)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: [stillImage, movingImage]) {
            still = nil
            frames = nil
            guard !isSnapshot, let cache = avatars.cache, let stillImage else { return }
            if let data = await cache.imageData(for: stillImage) { still = NSImage(data: data) }
            guard let movingImage, movingImage.isAnimated, let file = await cache.file(for: movingImage),
                  let loaded = await GIFFrames.load(file) else { return }
            frames = loaded
        }
    }
}

/// A few avatars side by side, overlapping a little, each ringed so they stay apart. Empty draws nothing.
struct AvatarStack: View {
    struct Face: Identifiable {
        /// Nil for a pair, which shows initials.
        var userID: String?
        var name: String
        var id: String

        init(entry: Leaderboard.Entry) {
            userID = entry.people.count == 1 ? entry.people[0] : nil
            name = entry.label
            id = entry.id
        }

        init(person: AwardShow.Person) {
            userID = person.id
            name = person.name
            id = person.id
        }
    }

    let people: [Face]
    let size: CGFloat

    var body: some View {
        HStack(spacing: -size * 0.22) {
            ForEach(people) { face in
                AvatarCircle(userID: face.userID, name: face.name, colorID: face.id, size: size)
                    .overlay { Circle().strokeBorder(.black.opacity(0.6), lineWidth: max(1.5, size * 0.05)) }
            }
        }
    }
}

/// Lays its children out in rows, left to right, wrapping when a row is full; each row is centered unless `centered` is off.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var centered = true

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = centered ? bounds.midX - row.width / 2 : bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// An avatar circle with a name and the board value under it, then their share of the server's total, if the award has one.
private struct StagePerson: View {
    let entry: Leaderboard.Entry
    let size: CGFloat
    let nameSize: CGFloat
    let highlight: Bool
    var share: ShareOfTotal.Share? = nil
    /// Their per-message row, when the award is scored per message: a winner shows the big rate, a runner-up its short line.
    var rate: RateBoard.Row? = nil
    @Environment(\.stageAvatars) private var avatars

    var body: some View {
        VStack(spacing: size * 0.08) {
            AvatarCircle(userID: entry.people.count == 1 ? entry.people[0] : nil, name: entry.label, colorID: entry.id, size: size)
                .overlay { Circle().strokeBorder(highlight ? .yellow : .white.opacity(0.3), lineWidth: highlight ? 6 : 2) }
                .shadow(color: highlight ? .yellow.opacity(0.5) : .clear, radius: 24)
                .emojiBubbles(highlight ? avatars.emojiBubbles(for: entry) : [], avatarSize: size)
                .zIndex(1)
            Text(twemoji: entry.label, size: nameSize)
                .font(.system(size: nameSize, weight: highlight ? .heavy : .semibold))
                .lineLimit(1)
            if let rate, highlight {
                StageStatBlock(stat: StageStat(big: rate.valueText, caption: rate.captionText, faint: rate.detailText),
                               color: .yellow, bigSize: nameSize * 1.6)
            } else {
                Text(rate?.runnerUpText ?? AwardShow.format(entry.value) + (entry.detail.map { " · \($0)" } ?? ""))
                    .font(.system(size: nameSize * 0.6))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            if let share {
                // Runners-up skip "out of": it's the same total as the winner's, right above them.
                let percentSize = nameSize * (highlight ? 0.46 : 0.55)
                VStack(spacing: 2) {
                    Text(twemoji: share.percentText, size: percentSize)
                        .font(.system(size: percentSize, weight: .semibold))
                        .foregroundStyle(highlight ? .yellow.opacity(0.85) : .white.opacity(0.6))
                    if highlight {
                        Text(share.outOfText)
                            .font(.system(size: nameSize * 0.32))
                            .foregroundStyle(.white.opacity(0.38))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: highlight ? 520 : 260)
    }

    /// A steady color per person, so the same person looks the same all show.
    static func color(for id: String) -> Color {
        let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .mint, .red, .cyan, .brown]
        let hash = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[hash % palette.count]
    }
}

// MARK: Finale

private struct StageHaiku: View {
    let haiku: Haiku.Found
    let number: Int
    let of: Int

    var body: some View {
        VStack(spacing: 48) {
            Text(twemoji: "🌸 Accidental Haikus", size: 44)
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.pink)
            VStack(spacing: 18) {
                ForEach(Array(haiku.lines.enumerated()), id: \.offset) { _, line in
                    Text(twemoji: line, size: 76)
                        .font(.system(size: 76, design: .serif))
                        .italic()
                        .multilineTextAlignment(.center)
                }
            }
            HStack(spacing: 18) {
                AvatarCircle(userID: haiku.authorID, name: haiku.author, colorID: haiku.authorID, size: 64)
                Text(twemoji: "— \(haiku.author) · \(haiku.channel) · \(haiku.date.formatted(date: .abbreviated, time: .omitted))", size: 34)
                    .font(.system(size: 34))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Text("\(number) / \(of)")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(96)
    }
}

/// The finale's closing screen when there's no scoreboard: no picked haikus and nobody voted.
private struct StageWrap: View {
    let serverName: String

    var body: some View {
        VStack(spacing: 28) {
            EmojiImage("🎬", size: 176)
            Text("That's a wrap!")
                .font(.system(size: 120, weight: .heavy))
            VStack(spacing: 10) {
                Text("Thanks for watching")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.7))
                Text(twemoji: "\(serverName) Awards", size: 52)
                    .font(.system(size: 52, weight: .bold))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(96)
    }
}

private struct StageScoreboard: View {
    let scores: [AwardShow.Score]

    var body: some View {
        VStack(spacing: 36) {
            Text(twemoji: "🔮 Prediction Scoreboard", size: 72)
                .font(.system(size: 72, weight: .heavy))
            if scores.isEmpty {
                Text("Nobody made a prediction")
                    .font(.system(size: 40))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxHeight: .infinity)
            } else {
                let columns = scores.count > 8 ? 2 : 1
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 48), count: columns), spacing: 14) {
                    ForEach(scores.prefix(columns * 8)) { score in
                        row(score)
                    }
                }
                .frame(maxWidth: columns == 1 ? 1000 : .infinity)
                Spacer(minLength: 0)
            }
        }
        .padding(64)
    }

    private func row(_ score: AwardShow.Score) -> some View {
        HStack(spacing: 24) {
            Text("\(score.rank)")
                .font(.system(size: 40, weight: .heavy, design: .rounded))
                .foregroundStyle(medal(score.rank))
                .frame(width: 70, alignment: .trailing)
            AvatarCircle(userID: score.id, name: score.name, colorID: score.id, size: 64)
            Text(twemoji: score.name, size: 38)
                .font(.system(size: 38, weight: score.rank == 1 ? .heavy : .semibold))
                .lineLimit(1)
            Spacer()
            Text("\(score.points) \(score.points == 1 ? "pt" : "pts")")
                .font(.system(size: 38, weight: .bold))
                .monospacedDigit()
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(.white.opacity(score.rank == 1 ? 0.14 : 0.06), in: .rect(cornerRadius: 16))
    }

    private func medal(_ rank: Int) -> Color {
        switch rank {
        case 1: .yellow
        case 2: Color(white: 0.8)
        case 3: .orange
        default: .white.opacity(0.6)
        }
    }
}

struct StageBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.06, green: 0.04, blue: 0.14), .black], startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [.purple.opacity(0.25), .clear], center: .top, startRadius: 0, endRadius: 900)
            }
    }
}

extension AwardShow.GridColumn {
    /// Each grid column's accent color on stage.
    var color: Color {
        switch self {
        case .award(let column): column.color
        case .serverMosts: .yellow
        case .other: .teal
        }
    }
}

extension Award.Column {
    /// Each award column's accent color on stage.
    var color: Color {
        switch self {
        case .volumeAndTiming: .blue
        case .crowdFavorites: .orange
        case .style: .purple
        case .accidental: .pink
        case .pairs: .red
        case .leastOfUs: .gray
        case .houseRules: .green
        case .afterHours: .indigo
        }
    }
}

#Preview("Grid") {
    StageContent(session: StagePreviewData.session(), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Stand by") {
    StageContent(session: StagePreviewData.session(), serverName: "The Group Chat", standingBy: true)
        .frame(width: 1920, height: 1080)
}

#Preview("Award revealed") {
    StageContent(session: StagePreviewData.session(revealing: "yapper"), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Award revealed, winner banner") {
    StageContent(session: StagePreviewData.session(revealing: "yapper"), serverName: "The Group Chat")
        .environment(\.stageAvatars, StagePreviewData.bannerAvatars)
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Accidental Pangram reveal, quoting an example, as posted") {
    StageContent(session: StagePreviewData.session(revealing: "pangram", examples: StagePreviewData.examples),
                 serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Accidental Pangram reveal, two winners quoted, as posted") {
    StageContent(session: StagePreviewData.session(revealing: "pangram", examples: StagePreviewData.examples, tiedTop: true),
                 serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Accidental Pangram reveal, narrow stage falls back to the quote below") {
    StageContent(session: StagePreviewData.session(revealing: "pangram", examples: StagePreviewData.examples),
                 serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1100, height: 1080)
}

#Preview("Most Wanted reveal") {
    StageContent(session: StagePreviewData.session(revealing: "most_wanted", mentioners: StagePreviewData.mentioners),
                 serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Most Wanted reveal, as posted") {
    StageContent(session: StagePreviewData.session(revealing: "most_wanted", mentioners: StagePreviewData.mentioners),
                 serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Certified Banger reveal") {
    StageContent(session: StagePreviewData.likedSession(), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Certified Banger reveal with pictures, as posted") {
    StageContent(session: StagePreviewData.likedSession(pictures: true), serverName: "The Group Chat")
        .environment(\.stageAvatars, StageAvatars(likedImages: LikesPreviewData.likedImages))
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Certified Banger reveal, as posted") {
    StageContent(session: StagePreviewData.likedSession(), serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Scoreboard") {
    var session = StagePreviewData.session(revealing: "yapper")
    session.startFinale()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Finale: that's a wrap") {
    // No haikus picked and nobody voted.
    var session = StagePreviewData.session()
    session.startFinale()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Grid mid-show") {
    var session = StagePreviewData.session(revealing: "yapper")
    for id in ["novelist", "night_owl", "crowd_pleaser", "meme_lord", "gif", "duo", "few_words"] {
        session.select(id)
        session.reveal()
    }
    session.backToGrid()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Grid with Server Mosts and Other") {
    // Pairs has only Duo and Jinx, so they go in Other; a few tiles are played.
    var session = StagePreviewData.session(revealing: "yapper", mosts: ServerMosts.preview.stats)
    for id in ["duo", "mosts-mostUsedEmoji", "mosts-busiestDay"] {
        session.select(id)
        session.reveal()
        session.backToGrid()
    }
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Server Mosts reveal") {
    var session = StagePreviewData.session(mosts: ServerMosts.preview.stats)
    session.select("mosts-busiestChats")
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Server Mosts emoji reveal") {
    var session = StagePreviewData.session(mosts: ServerMosts.preview.stats)
    session.select("mosts-mostUsedEmoji")
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Most-posted GIF reveal") {
    var session = StagePreviewData.session(mosts: [StagePreviewData.gifBoard], gifs: StagePreviewData.showGIFs)
    session.select("mosts-topGIFs")
    return StageContent(session: session, serverName: "The Group Chat")
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1920, height: 1080)
}

#Preview("Most-posted GIF reveal, as posted") {
    var session = StagePreviewData.session(mosts: [StagePreviewData.gifBoard], gifs: StagePreviewData.showGIFs)
    session.select("mosts-topGIFs")
    return StageContent(session: session, serverName: "The Group Chat")
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("GIF award reveal") {
    StageContent(session: StagePreviewData.session(revealing: "gif", gifs: StagePreviewData.showGIFs), serverName: "The Group Chat")
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1920, height: 1080)
}

#Preview("GIF award reveal, as posted") {
    StageContent(session: StagePreviewData.session(revealing: "gif", gifs: StagePreviewData.showGIFs), serverName: "The Group Chat")
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Predicting") {
    StageContent(session: StagePreviewData.session(predicting: "yapper", voters: 3), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Predicting, revealing") {
    StageContent(session: StagePreviewData.session(predicting: "yapper", voters: 3), serverName: "The Group Chat")
        .environment(\.stageIsRevealing, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Predicting, many votes") {
    StageContent(session: StagePreviewData.session(predicting: "yapper", voters: 30), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Voting opens soon") {
    StageContent(session: StagePreviewData.numberSession(open: false), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Voting stopped") {
    var session = StagePreviewData.numberSession()
    session.stopVoting()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Voting restarted") {
    var session = StagePreviewData.session(predicting: "yapper", voters: 0)
    session.restartVoting()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Number round, taking guesses") {
    StageContent(session: StagePreviewData.numberSession(), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Number round revealed, as posted") {
    StageContent(session: StagePreviewData.numberSession(revealed: true), serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Full chart, as posted") {
    StageContent(session: StagePreviewData.chartSession(people: 12), serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Full chart, 40 people (top 25)") {
    StageContent(session: StagePreviewData.chartSession(people: 40), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

extension StagePreviewData {
    /// Certified Yapper as a number round: Alice sent 700. Votes closed unless `open`; with `revealed`, seven guesses scored.
    static func numberSession(open: Bool = true, revealed: Bool = false) -> ShowSession {
        let names = ["alice", "bob", "carl", "dana", "eve", "fred", "gina"]
        let guessers = ["Maximilian Fairweather", "Jo", "Sam", "Priya", "Lee", "Kat", "Oscar"]
        let guesses = ["650", "~750 msgs", "1.2k", "690", "500", "710", "2000"]
        var users: [String: ArchivedUser] = [:]
        for name in names { users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false) }
        for (index, name) in guessers.enumerated() { users["v\(index)"] = ArchivedUser(id: "v\(index)", displayName: name, isBot: false) }
        let boards = Award.all.map { award in
            Leaderboard(id: award.boardID, title: award.name, blurb: "", category: .activity,
                        entries: names.enumerated().map { index, name in
                            Leaderboard.Entry(id: name, label: name.capitalized, value: Double(700 - index * 90), people: [name])
                        })
        }
        var session = ShowSession(show: AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: ""), haikus: [])
        session.select("yapper")
        session.setGuessMode(.number)
        guard open else { return session }
        session.openVoting()
        for (index, text) in guesses.enumerated() {
            session.enterPrediction(voterID: "v\(index)", text: text, at: Date(timeIntervalSince1970: Double(index)))
        }
        if revealed { session.reveal() }
        return session
    }

    /// Certified Yapper revealed with its full chart up, `people` on the board.
    static func chartSession(people: Int) -> ShowSession {
        let pool = "Alice,Bob,Maximilian Fairweather,Jo,Sam,Priya,Lee,Kat,Oscar,Bea,Ty,Mo,Ana,Rufus,Zed,Ivy,Hal,Uma,Gus,Nell,Otto,Wren,Cy,Dot,Eli,Fay,Ike,Jules,Kit,Liv,Max,Ned,Pip,Quin,Ros,Tam,Val,Wes,Xan,Yul"
            .split(separator: ",").map(String.init)
        var users: [String: ArchivedUser] = [:]
        var entries: [Leaderboard.Entry] = []
        for index in 0..<min(people, pool.count) {
            let id = "p\(index)"
            users[id] = ArchivedUser(id: id, displayName: pool[index], isBot: false)
            entries.append(Leaderboard.Entry(id: id, label: pool[index], value: (4_812 / pow(1.28, Double(index))).rounded(), people: [id]))
        }
        let board = Leaderboard(id: "messages", title: "Messages", blurb: "", category: .activity, entries: entries)
        var session = ShowSession(show: AwardShow(boards: [board], afterHoursBoards: [], users: users, hidden: [], hostID: ""), haikus: [])
        session.select("yapper")
        session.reveal()
        session.showChart()
        return session
    }
}

/// Sample show data for previews.
enum StagePreviewData {
    /// An award taking predictions, with this many people's votes in.
    static func session(predicting awardID: String, voters: Int) -> ShowSession {
        let names = ["alice", "bob", "carl", "dana", "eve", "fred", "gina"]
        let voterNames = "Maximilian Fairweather,Jo,Sam,Priya,Lee,Kat,Oscar,Bea,Ty,Mo,Ana,Rufus,Zed,Ivy,Hal,Uma,Gus,Nell,Otto,Wren,Cy,Dot,Eli,Fay,Ike,Jules,Kit,Liv,Max,Ned"
            .split(separator: ",").map(String.init)
        var users: [String: ArchivedUser] = [:]
        for name in names { users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false) }
        for (index, name) in voterNames.prefix(voters).enumerated() {
            users["v\(index)"] = ArchivedUser(id: "v\(index)", displayName: name, isBot: false)
        }
        let boards = Award.all.map { award in
            Leaderboard(id: award.boardID, title: award.name, blurb: "", category: .activity,
                        entries: names.enumerated().map { index, name in
                            Leaderboard.Entry(id: name, label: name.capitalized, value: Double(700 - index * 90), people: [name])
                        })
        }
        var session = ShowSession(show: AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: ""), haikus: [])
        session.select(awardID)
        session.openVoting()
        for index in 0..<min(voters, voterNames.count) {
            session.enterPrediction(voterID: "v\(index)", text: names[index % names.count],
                                    at: Date(timeIntervalSince1970: Double(index)))
        }
        return session
    }

    /// `mosts` fills the Server Mosts column; `gifs` are what the GIF slides play.
    static func session(revealing awardID: String? = nil, mosts: [Leaderboard] = [], gifs: ShowGIFs = ShowGIFs(),
                        mentioners: Mentioners = Mentioners(), examples: AwardExamples = AwardExamples(),
                        tiedTop: Bool = false) -> ShowSession {
        let names = ["alice", "bob", "carl", "dana", "eve", "fred", "gina"]
        var users: [String: ArchivedUser] = [:]
        for name in names { users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false) }
        let boards = Award.all.map { award in
            Leaderboard(id: award.boardID, title: award.name, blurb: "", category: .activity,
                        entries: names.enumerated().map { index, name in
                            Leaderboard.Entry(id: name, label: name.capitalized,
                                              value: Double(700 - (tiedTop ? max(index - 1, 0) : index) * 90), people: [name])
                        })
        }
        var session = ShowSession(show: AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: "",
                                                  serverMosts: mosts, gifs: gifs, mentioners: mentioners,
                                                  shares: ShareOfTotal(boards: boards), examples: examples), haikus: [])
        if let awardID {
            session.select(awardID)
            session.openVoting()
            session.enterPrediction(voterID: "bob", text: "alice")
            session.enterPrediction(voterID: "carl", text: "dana")
            session.enterPrediction(voterID: "eve", text: "alice")
            session.reveal()
        }
        return session
    }
}

extension StagePreviewData {
    /// Alice (the preview's Most Wanted) pinged most by Bob, Maximilian, and Carl.
    static var mentioners: Mentioners {
        let start = Date(timeIntervalSince1970: 1_772_582_400)
        var archive = ServerArchive(guildID: "g", guildName: "The Group Chat", rangeStart: start, rangeEnd: start.addingTimeInterval(86400))
        for (id, name) in [("alice", "Alice"), ("bob", "Bob"), ("carl", "Carl"), ("max", "Maximilian Fairweather")] {
            archive.users[id] = ArchivedUser(id: id, displayName: name, isBot: false)
        }
        let pings = [("bob", 48), ("max", 31), ("carl", 17)]
        archive.messages = pings.flatMap { author, count in
            (0..<count).map { index in
                ArchivedMessage(id: "\(author)\(index)", channelID: "general", authorID: author, timestamp: start, content: "@alice",
                                attachmentCount: 0, stickerCount: 0, mentionedUserIDs: ["alice"], replyToAuthorID: nil,
                                isEdited: false, isPinned: false, reactions: [])
            }
        }
        return Mentioners(archive: archive)
    }
}

extension StagePreviewData {
    /// Alice's accidental pangrams: a short one and a long, well-liked one that gets quoted (and truncated).
    static var examples: AwardExamples {
        let start = Date(timeIntervalSince1970: 1_772_582_400)
        var archive = ServerArchive(guildID: "g", guildName: "The Group Chat", rangeStart: start, rangeEnd: start.addingTimeInterval(86400 * 90))
        archive.users["alice"] = ArchivedUser(id: "alice", displayName: "Alice", isBot: false)
        archive.users["bob"] = ArchivedUser(id: "bob", displayName: "Bob", isBot: false)
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete),
                            ArchivedChannel(id: "games", name: "game-night", status: .complete)]
        let texts = [
            ("general", 0, "the quick brown fox jumps over the lazy dog lol", 1),
            ("games", 40, "ok so jake brought five dozen liquor jugs to game night and nobody questioned it, which honestly says a lot "
                + "about this server and also why my wife keeps asking what exactly we do on thursdays", 14),
        ]
        let bob = ArchivedMessage(id: "bob1", channelID: "general", authorID: "bob", timestamp: start.addingTimeInterval(60 * 86400),
                                  content: "sphinx of black quartz, judge my vow. also who took the last of the pizza from the fridge, i am "
                                      + "not mad just disappointed", attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [],
                                  replyToAuthorID: nil, isEdited: false, isPinned: false, reactions: [])
        archive.messages = [bob] + texts.enumerated().map { index, item in
            ArchivedMessage(id: "\(index)", channelID: item.0, authorID: "alice", timestamp: start.addingTimeInterval(Double(item.1) * 86400),
                            content: item.2, attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                            isEdited: false, isPinned: false, reactions: [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: item.3)])
        }
        return AwardExamples(archive: archive, timeZone: .current)
    }
}

extension StagePreviewData {
    /// Certified Banger revealed, with the Likes page's sample messages (a long winning one, then two runners-up).
    /// With `pictures`, the winner also posted pictures and the first runner-up posted only one.
    static func likedSession(pictures: Bool = false) -> ShowSession {
        let archive = pictures ? LikesPreviewData.archiveWithPictures : LikesPreviewData.archive
        let liked = MostLiked(archive: archive, rule: LikeRule())
        let show = AwardShow(boards: [liked.board], afterHoursBoards: [], users: archive.users, hidden: [], hostID: "",
                             awards: Award.all.filter { $0.boardID == MostLiked.boardID || $0.id == "yapper" }, mostLiked: liked)
        var session = ShowSession(show: show, haikus: [])
        session.select("most_liked")
        session.openVoting()
        session.enterPrediction(voterID: "bob", text: "alice")
        session.enterPrediction(voterID: "carl", text: "max")
        session.reveal()
        return session
    }
}

extension StagePreviewData {
    /// A show scored `mode` at 100+ messages. Night Owl: Alice has the most late-night messages, Bob the best share of
    /// his. Early Bird: Alice sweeps both. Conversation Starter: Bob gets the most replies per message. Fred and Gina
    /// guess before each reveal. With a `spotlight`, Alice (who'd win nearly everything) loses the big spot on the
    /// awards with a different per-message winner, Night Owl included.
    static func scoringSession(_ mode: ScoringSettings.Mode, revealing awardIDs: [String],
                               mentioners: Mentioners = Mentioners(), spotlight: Int? = nil) -> ShowSession {
        let names = ["alice", "bob", "carl", "dana", "eve", "fred", "gina"]
        var users: [String: ArchivedUser] = [:]
        for name in names { users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false) }
        let values: [String: [Double]] = [
            "messages": [2000, 777, 561, 400, 1200, 60, 30],
            "nightOwl": [889, 412, 230, 152, 376, 50, 20],
            "earlyBird": [700, 200, 120, 40, 150, 10, 5],
            "repliesReceived": [2400, 1088, 505, 320, 700, 30, 10],
            "mentionsReceived": [1900, 600, 380, 120, 300, 20, 10],
        ]
        let boardIDs = Set(Award.all.map(\.boardID)).union(values.keys)
        let boards = boardIDs.sorted().map { boardID in
            let row = values[boardID] ?? names.indices.map { Double(70 - $0 * 9) }
            return Leaderboard(id: boardID, title: boardID, blurb: "", category: .activity,
                               entries: zip(names, row).sorted { $0.1 > $1.1 }.map { name, value in
                                   Leaderboard.Entry(id: name, label: name.capitalized, value: value, people: [name])
                               })
        }
        var session = ShowSession(show: AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: "",
                                                  mentioners: mentioners, shares: ShareOfTotal(boards: boards),
                                                  scoring: ScoringSettings(mode: mode, spotlight: spotlight)),
                                  haikus: [])
        for awardID in awardIDs {
            session.select(awardID)
            session.openVoting()
            session.enterPrediction(voterID: "fred", text: "alice")
            session.enterPrediction(voterID: "gina", text: "bob")
            session.reveal()
        }
        return session
    }
}

#Preview("Per message reveal") {
    StageContent(session: StagePreviewData.scoringSession(.perMessage, revealing: ["starter"]), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Most Wanted reveal, per message") {
    StageContent(session: StagePreviewData.scoringSession(.perMessage, revealing: ["most_wanted"], mentioners: StagePreviewData.mentioners),
                 serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Both reveal, two winners") {
    StageContent(session: StagePreviewData.scoringSession(.both, revealing: ["night_owl"]), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Both reveal, two winners, as posted") {
    StageContent(session: StagePreviewData.scoringSession(.both, revealing: ["night_owl"]), serverName: "The Group Chat")
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Both reveal, spotlight on per message") {
    StageContent(session: StagePreviewData.scoringSession(.both, revealing: ["night_owl"], spotlight: 3), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Both tiles, normal and spotlight") {
    let normal = StagePreviewData.scoringSession(.both, revealing: ["night_owl"]).show.tile("night_owl")!
    let swapped = StagePreviewData.scoringSession(.both, revealing: ["night_owl"], spotlight: 3).show.tile("night_owl")!
    HStack(alignment: .top, spacing: 24) {
        VStack(spacing: 8) {
            Text("Normal: Σ first").foregroundStyle(.white.opacity(0.7))
            StageTile(tile: normal, color: .indigo).frame(width: 300)
        }
        VStack(spacing: 8) {
            Text("Spotlight: ÷ first").foregroundStyle(.white.opacity(0.7))
            StageTile(tile: swapped, color: .indigo).frame(width: 300)
        }
    }
    .padding(40)
    .background(.black)
}

#Preview("Both reveal, sweep") {
    StageContent(session: StagePreviewData.scoringSession(.both, revealing: ["early_bird"]), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Grid, Both and Per message tiles") {
    var session = StagePreviewData.scoringSession(.both, revealing: ["yapper", "night_owl", "early_bird"])
    session.backToGrid()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Grid, Per message tiles") {
    var session = StagePreviewData.scoringSession(.perMessage, revealing: ["yapper", "night_owl", "starter"])
    session.backToGrid()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Avatar frames") {
    HStack(spacing: 40) {
        ForEach([24, 64, 160] as [CGFloat], id: \.self) { size in
            AvatarCircle(userID: "alice", name: "Alice", colorID: "alice", size: size)
        }
        AvatarCircle(userID: "bob", name: "Bob", colorID: "bob", size: 160)
            .environment(\.animatesProfileArt, true)
    }
    .padding(60)
    .background(.black)
    .environment(\.stageAvatars, StagePreviewData.framedAvatars)
}

extension StagePreviewData {
    /// Alice wears a still frame and Bob an animated one, both drawn into a temporary cache (a gold ring with gems).
    static var framedAvatars: StageAvatars {
        let cache = AvatarCache(directory: FileManager.default.temporaryDirectory.appending(path: "DiscordRecapBot-preview-frames"))
        let users = ["alice": ArchivedUser(id: "alice", displayName: "Alice", isBot: false, decorationAsset: "preview_frame"),
                     "bob": ArchivedUser(id: "bob", displayName: "Bob", isBot: false, decorationAsset: "a_preview_frame")]
        let avatars = StageAvatars(guildID: "g", users: users, cache: cache)
        try? FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        for id in ["alice", "bob"] {
            for animated in [false, true] {
                guard let image = avatars.art(userID: id)?.decoration(animated: animated) else { continue }
                writeSampleFrame(to: cache.fileURL(for: image), frames: image.isAnimated ? 12 : 1)
            }
        }
        return avatars
    }

    private static func writeSampleFrame(to file: URL, frames count: Int) {
        let side = 240
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, count, nil)
        else { return }
        for frame in 0..<count {
            guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            let center = CGFloat(side) / 2
            // The avatar fills 1/1.2 of the frame; the ring sits on its edge.
            let radius = center / AvatarDecoration.scale
            context.setStrokeColor(CGColor(red: 0.95, green: 0.75, blue: 0.2, alpha: 1))
            context.setLineWidth(10)
            context.strokeEllipse(in: CGRect(x: center - radius, y: center - radius, width: radius * 2, height: radius * 2))
            for gem in 0..<6 {
                let angle = CGFloat(gem) / 6 * 2 * .pi + CGFloat(frame) / CGFloat(max(count, 1)) * .pi / 3
                let point = CGPoint(x: center + cos(angle) * radius, y: center + sin(angle) * radius)
                context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.6, alpha: 1))
                context.fillEllipse(in: CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28))
            }
            guard let image = context.makeImage() else { return }
            CGImageDestinationAddImage(destination, image,
                                       [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.08]] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
    }
}
