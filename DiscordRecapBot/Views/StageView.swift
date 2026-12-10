import SwiftUI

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
            StageContent(session: model.shows[guildID], serverName: serverName, update: update)
                .frame(width: Self.size.width, height: Self.size.height)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(.black)
        .navigationTitle("\(serverName) · Stage")
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.space) { update { $0.advance() }; return .handled }
        .onKeyPress(.rightArrow) { update { $0.advance() }; return .handled }
        .onKeyPress(.leftArrow) { update { $0.previous() }; return .handled }
        .onKeyPress(.escape) { update { $0.backToGrid() }; return .handled }
    }

    private var serverName: String {
        model.results[guildID]?.archive.guildName ?? model.savedServers.first { $0.guildID == guildID }?.guildName ?? "Server"
    }

    private func update(_ change: (inout ShowSession) -> Void) {
        withAnimation(.spring(duration: 0.5)) { model.updateShow(guildID: guildID, change) }
    }
}

/// The 1920×1080 stage itself, drawn at full size.
struct StageContent: View {
    let session: ShowSession?
    let serverName: String
    var update: (_ change: (inout ShowSession) -> Void) -> Void = { _ in }

    var body: some View {
        ZStack {
            StageBackground()
            if let session {
                screen(session)
                    .id(session.screen)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))
            } else {
                VStack(spacing: 24) {
                    Text("🏆").font(.system(size: 160))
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
            if let tile = session.currentTile {
                StageAward(tile: tile, show: session.show, update: update)
            }
        case .haiku(let index):
            if let haiku = session.currentHaiku {
                StageHaiku(haiku: haiku, number: index + 1, of: session.finaleHaikus.count)
            }
        case .scoreboard:
            StageScoreboard(scores: session.show.scoreboard)
        }
    }
}

// MARK: Grid

private struct StageGrid: View {
    let show: AwardShow
    let serverName: String
    let update: (_ change: (inout ShowSession) -> Void) -> Void

    var body: some View {
        VStack(spacing: 28) {
            Text("🏆 \(serverName) Awards")
                .font(.system(size: 56, weight: .heavy))
            HStack(alignment: .top, spacing: 16) {
                ForEach(show.tiles) { column in
                    VStack(spacing: 12) {
                        Text(column.column.title)
                            .font(.system(size: 22, weight: .bold))
                            .textCase(.uppercase)
                            .foregroundStyle(column.column.color)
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

    var body: some View {
        VStack(spacing: 4) {
            switch tile.state {
            case .notRun, .predicting:
                Text(tile.award.emoji).font(.system(size: 40))
                Text(tile.award.name)
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            case .revealed:
                Text(tile.award.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Text(tile.winners.map(\.label).formatted(.list(type: .and)))
                    .font(.system(size: 20, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(tile.guessersLine)
                    .font(.system(size: 13))
                    .foregroundStyle(tile.correctGuessers.isEmpty ? .white.opacity(0.5) : .green)
                    .lineLimit(1)
            }
        }
        .minimumScaleFactor(0.6)
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 130)
        .background(background, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(tile.state == .predicting ? .yellow : color.opacity(0.5), lineWidth: tile.state == .predicting ? 4 : 1.5)
        }
        .shadow(color: tile.state == .predicting ? .yellow.opacity(0.6) : .clear, radius: 16)
        .contentShape(.rect)
    }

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

    var body: some View {
        VStack(spacing: 14) {
            Text(tile.award.emoji).font(.system(size: 120))
            Text(tile.award.name)
                .font(.system(size: 76, weight: .heavy))
                .multilineTextAlignment(.center)
            Text(tile.award.goesTo)
                .font(.system(size: 36))
                .foregroundStyle(.white.opacity(0.7))
            Spacer(minLength: 8)
            if tile.state == .revealed {
                reveal
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                predictions
            }
            Spacer(minLength: 8)
            HStack {
                Button("◀︎ Back to grid") { update { $0.backToGrid() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
        }
        .padding(40)
    }

    private var predictions: some View {
        VStack(spacing: 18) {
            Text("Who's taking it home? Post your prediction!")
                .font(.system(size: 44, weight: .semibold))
            if let tally = show.tally {
                Text("Leading: \(tally.leaders.formatted(.list(type: .and)))")
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(.yellow)
                    .contentTransition(.opacity)
                Text("\(tally.votes) \(tally.votes == 1 ? "vote" : "votes")\(tally.leaders.count > 1 ? " each" : "") · \(tally.total) \(tally.total == 1 ? "prediction" : "predictions") in")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.7))
                    .contentTransition(.numericText())
            } else {
                Text("Waiting for predictions…")
                    .font(.system(size: 36))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private var reveal: some View {
        VStack(spacing: 28) {
            HStack(alignment: .top, spacing: 64) {
                ForEach(tile.winners) { winner in
                    StagePerson(entry: winner, size: tile.winners.count > 2 ? 140 : 180, nameSize: 48, highlight: true)
                }
            }
            let runnersUp = show.runnersUp(for: tile.id)
            if !runnersUp.isEmpty {
                HStack(alignment: .top, spacing: 48) {
                    ForEach(runnersUp) { entry in
                        StagePerson(entry: entry, size: 90, nameSize: 24, highlight: false)
                    }
                }
                .opacity(0.85)
            }
            Text(tile.guessersLine)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(tile.correctGuessers.isEmpty ? .white.opacity(0.6) : .green)
        }
    }
}

/// An initials avatar circle with a name and the board value under it.
private struct StagePerson: View {
    let entry: Leaderboard.Entry
    let size: CGFloat
    let nameSize: CGFloat
    let highlight: Bool

    var body: some View {
        VStack(spacing: size * 0.08) {
            Text(AwardShow.initials(entry.label))
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                .frame(width: size, height: size)
                .background(Self.color(for: entry.id).gradient, in: .circle)
                .overlay { Circle().strokeBorder(highlight ? .yellow : .white.opacity(0.3), lineWidth: highlight ? 6 : 2) }
                .shadow(color: highlight ? .yellow.opacity(0.5) : .clear, radius: 24)
            Text(entry.label)
                .font(.system(size: nameSize, weight: highlight ? .heavy : .semibold))
                .lineLimit(1)
            Text(AwardShow.format(entry.value) + (entry.detail.map { " · \($0)" } ?? ""))
                .font(.system(size: nameSize * 0.6))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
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
            Text("🌸 Accidental Haikus")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.pink)
            VStack(spacing: 18) {
                ForEach(Array(haiku.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 76, design: .serif))
                        .italic()
                        .multilineTextAlignment(.center)
                }
            }
            Text("— \(haiku.author) · \(haiku.channel) · \(haiku.date.formatted(date: .abbreviated, time: .omitted))")
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.7))
            Text("\(number) / \(of)")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(96)
    }
}

private struct StageScoreboard: View {
    let scores: [AwardShow.Score]

    var body: some View {
        VStack(spacing: 36) {
            Text("🔮 Prediction Scoreboard")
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
            Text(AwardShow.initials(score.name))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .frame(width: 64, height: 64)
                .background(StagePerson.color(for: score.id).gradient, in: .circle)
            Text(score.name)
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

private struct StageBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.06, green: 0.04, blue: 0.14), .black], startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [.purple.opacity(0.25), .clear], center: .top, startRadius: 0, endRadius: 900)
            }
    }
}

extension Award.Column {
    /// Each grid column's accent color on stage.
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

#Preview("Award revealed") {
    StageContent(session: StagePreviewData.session(revealing: "yapper"), serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

#Preview("Scoreboard") {
    var session = StagePreviewData.session(revealing: "yapper")
    session.startFinale()
    return StageContent(session: session, serverName: "The Group Chat")
        .frame(width: 1920, height: 1080)
}

/// Sample show data for previews.
enum StagePreviewData {
    static func session(revealing awardID: String? = nil) -> ShowSession {
        let names = ["alice", "bob", "carl", "dana", "eve", "fred", "gina"]
        var users: [String: ArchivedUser] = [:]
        for name in names { users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false) }
        let boards = Award.all.map { award in
            Leaderboard(id: award.boardID, title: award.name, blurb: "", category: .activity,
                        entries: names.enumerated().map { index, name in
                            Leaderboard.Entry(id: name, label: name.capitalized, value: Double(700 - index * 90), people: [name])
                        })
        }
        var session = ShowSession(show: AwardShow(boards: boards, afterHoursBoards: [], users: users, hidden: [], hostID: ""), haikus: [])
        if let awardID {
            session.select(awardID)
            session.enterPrediction(voterID: "bob", text: "alice")
            session.enterPrediction(voterID: "carl", text: "dana")
            session.enterPrediction(voterID: "eve", text: "alice")
            session.reveal()
        }
        return session
    }
}
