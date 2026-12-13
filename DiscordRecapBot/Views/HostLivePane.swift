import SwiftUI

/// The host page's Live pane: only what the host touches mid-show. The slide prompt (while one waits), the stage
/// buttons, the vote and posting connections, predictions, and the awards and finale haikus.
struct HostLivePane: View {
    let model: RecapModel
    let guildID: String
    let session: ShowSession
    @Binding var voterID: String?
    @Binding var pick: String
    @Binding var feedback: (text: String, matched: Bool)?
    @State private var confirmingRestart = false

    var body: some View {
        if let poster = model.slidePosters[guildID], let post = poster.prompt {
            slidePrompt(post, waiting: poster.queue.waiting.count - 1)
        }
        stageSection
        musicSection
        connectionsSection
        if session.show.predicting != nil {
            predictionsSection
        }
        awardsSection
        haikusSection
    }

    // MARK: Slide prompt

    /// Asks before a slide goes to the post channel. Only ever on the host page, never on the streamed stage.
    private func slidePrompt(_ post: SlidePost, waiting: Int) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(post.prompt, systemImage: "photo.badge.arrow.down")
                    .font(.headline)
                HStack {
                    Button("Post") { model.decideSlidePost(.post, guildID: guildID) }
                        .buttonStyle(.borderedProminent)
                    Button("Skip") { model.decideSlidePost(.skip, guildID: guildID) }
                    Spacer()
                    Button("Always Post") { model.decideSlidePost(.alwaysPost, guildID: guildID) }
                    Button("Never Post") { model.decideSlidePost(.neverPost, guildID: guildID) }
                }
                if waiting > 0 {
                    Text("\(waiting) more \(waiting == 1 ? "slide" : "slides") waiting after this one")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Always Post and Never Post change the posting setting; switch it back to Ask each time in Settings.")
        }
    }

    // MARK: Stage

    private var stageSection: some View {
        Section("Stage") {
            HStack(spacing: 10) {
                Button("Reveal  ⌘↩", systemImage: "sparkles") { update { $0.reveal() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.currentTile?.state != .predicting)
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Back to Grid", systemImage: "square.grid.3x3") { update { $0.backToGrid() } }
                    .disabled(session.screen == .grid)
                Button("Run Again", systemImage: "arrow.counterclockwise") {
                    if let id = session.currentTile?.id { update { $0.runAgain(id) } }
                }
                .disabled(session.currentTile.map { $0.state == .notRun } ?? true)
                Spacer()
                Button("Finale", systemImage: "flag.checkered") { update { $0.startFinale() } }
                    .disabled(!session.hasFinale)
                    .help(session.hasFinale ? "" : "Pick a haiku below. The scoreboard only appears once someone has voted on a revealed award.")
            }
            .controlSize(.large)
            if let tile = session.currentTile, tile.state == .predicting {
                votingRow(tile)
            }
            if session.canShowChart {
                HStack(spacing: 10) {
                    if session.isShowingChart {
                        Button("Back to Winner", systemImage: "trophy") { update { $0.hideChart() } }
                    } else {
                        Button("Show Full Chart", systemImage: "chart.bar.xaxis") { update { $0.showChart() } }
                            .help("Swap the stage to bars for everyone on this award's board, and post it as its own slide")
                    }
                    Spacer()
                }
                .controlSize(.large)
            }
            if session.currentHaiku != nil || session.screen == .scoreboard {
                HStack(spacing: 10) {
                    Text("Finale").foregroundStyle(.secondary)
                    Spacer()
                    Button("Previous", systemImage: "chevron.left") { update { $0.previous() } }
                    Button("Next", systemImage: "chevron.right") { update { $0.advance() } }
                        .disabled(session.isLastSlide)
                }
                .controlSize(.large)
            }
        }
    }

    // MARK: Music

    /// Stand by, the playing song, and the master volume. Songs and each part's volume are in Settings → Music.
    private var musicSection: some View {
        let music = model.music
        let standingBy = model.isStandingBy(guildID: guildID)
        return Section {
            HStack(spacing: 10) {
                Button(standingBy ? "End Stand By" : "Stand By", systemImage: standingBy ? "play.tv" : "pause.circle") {
                    withAnimation(.easeInOut(duration: 0.4)) { model.setStandingBy(!standingBy, guildID: guildID) }
                }
                .buttonStyle(.borderedProminent)
                .tint(standingBy ? .orange : .accentColor)
                .help(standingBy ? "Take Please stand by down; the stage goes back to where it was"
                      : "Cover the stage with Please stand by and play its song. Stage keys wait until you take it down.")
                Spacer()
                Button("Restart", systemImage: "backward.end.fill") { music.restart() }
                    .help("Play this part's song again from the start")
                Button("Skip", systemImage: "forward.end.fill") { music.skip() }
                    .disabled(music.isSkipped)
                    .help("Fade this song out; music comes back at the next part of the show, or on Restart")
            }
            .controlSize(.large)
            Label(music.nowPlaying, systemImage: music.settings.muted ? "speaker.slash.fill" : "music.note")
                .foregroundStyle(music.settings.muted ? .orange : .primary)
                .lineLimit(1)
            HStack {
                Toggle(isOn: Binding(get: { music.settings.muted }, set: { _ in music.toggleMute() })) {
                    Label("Mute", systemImage: "speaker.slash")
                }
                .toggleStyle(.button)
                .help("Mute the show music (M on the stage)")
                Slider(value: Binding(get: { Double(music.settings.masterVolume) },
                                      set: { music.setMasterVolume(Float($0)) }), in: 0...1) {
                    Text("Music volume")
                }
                Text(music.settings.masterVolume, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        } header: {
            Text("Music")
        } footer: {
            Text("The music follows the stage while its window is open. M on the stage mutes it.")
        }
    }

    /// Winner or Number, then Open Voting. While voting is open: Stop Voting (keeps the guesses, unlocks the mode) and
    /// Restart Voting (wipes them and opens again). Stopped: Open Voting resumes, Restart Voting starts over.
    @ViewBuilder
    private func votingRow(_ tile: AwardShow.Tile) -> some View {
        let show = session.show
        let hasOpened = show.isVotingOpen || show.isVotingStopped
        HStack(spacing: 10) {
            Picker("Guess", selection: Binding(get: { show.guessMode }, set: { mode in update { $0.setGuessMode(mode) } })) {
                ForEach(AwardShow.GuessMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)
            .disabled(!show.canChangeGuessMode)
            .help(show.canChangeGuessMode ? "Winner: chat names who wins (+1). Number: chat guesses the winner's number (3/2/1 for the closest)."
                  : "Stop Voting to change the mode.")
            if show.isVotingOpen {
                Button("Stop Voting", systemImage: "stop.circle") { update { $0.stopVoting() } }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .help("Close voting without revealing. The guesses in are kept, and you can change the mode.")
            } else {
                Button(show.isVotingStopped ? "Reopen Voting" : "Open Voting", systemImage: "megaphone") {
                    update { $0.openVoting() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .help(show.isVotingStopped ? "Take guesses again, keeping the ones in. Guesses of the other mode don't count." : "")
            }
            if hasOpened {
                Button("Restart Voting", systemImage: "arrow.clockwise") { confirmingRestart = true }
                    .help("Wipe this award's guesses and open voting again")
                    .confirmationDialog("Restart voting on \(tile.award.name)?", isPresented: $confirmingRestart) {
                        Button("Wipe Guesses and Restart", role: .destructive) { update { $0.restartVoting() } }
                    } message: {
                        Text("Every guess for this award is thrown away and voting opens again.")
                    }
            }
            Spacer()
        }
        .controlSize(.large)
        if show.guessMode == .number, let answer = tile.numberAnswer {
            LabeledContent("Chat guesses", value: answer.question)
            LabeledContent("The answer (only you see this)", value: answer.text)
        }
    }

    // MARK: Connections

    private var connectionsSection: some View {
        Section {
            chatVotesStatus
            slidePostsStatus
            postingRow
        } header: {
            Text("Connections")
        } footer: {
            Text("Chat is read every 2 seconds once you press Open Voting, until the reveal; Reveal reads it once more first. Channels and the posting setting are in Settings.")
        }
    }

    @ViewBuilder private var chatVotesStatus: some View {
        LabeledContent("Chat votes") {
            if let status = model.votePollers[guildID]?.status {
                VStack(alignment: .trailing, spacing: 4) {
                    Label(status.text, systemImage: status.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(status.isProblem ? .red : .green)
                    if let note = status.note {
                        Text(note).font(.caption).foregroundStyle(.orange)
                    }
                }
            } else if let channelID = model.voteChannelID(guildID: guildID) {
                Label(model.token.isEmpty ? "Connect with the bot token to read votes from chat"
                      : "Votes are read from #\(model.channelName(channelID, guildID: guildID)) while an award takes predictions",
                      systemImage: model.token.isEmpty ? "exclamationmark.triangle" : "clock")
                    .foregroundStyle(model.token.isEmpty ? .orange : .secondary)
            } else {
                Label("Pick a vote channel in Settings to read votes from chat", systemImage: "minus.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var slidePostsStatus: some View {
        LabeledContent("Slide posts") {
            if let poster = model.slidePosters[guildID], let status = poster.status {
                HStack {
                    Label(status.text, systemImage: status.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(status.isProblem ? .red : .green)
                    if status.canRetry {
                        Button("Retry", systemImage: "arrow.clockwise") { poster.retry() }
                    }
                }
            } else if let channelID = model.postChannelID(guildID: guildID) {
                Label(model.token.isEmpty ? "Connect with the bot token to post slides"
                      : model.postingPolicy(guildID: guildID) == .never ? "Off"
                      : model.isPostingPaused(guildID: guildID) ? "Paused · 0 waiting"
                      : "Slides go to #\(model.channelName(channelID, guildID: guildID)) (needs Send Messages + Attach Files)",
                      systemImage: model.token.isEmpty ? "exclamationmark.triangle" : "photo.on.rectangle")
                    .foregroundStyle(model.token.isEmpty ? .orange : .secondary)
            } else {
                Label("Pick a post channel in Settings to post slides", systemImage: "minus.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The posting setting at a glance, with Pause. The setting itself is changed in Settings.
    private var postingRow: some View {
        LabeledContent("Posting") {
            HStack {
                Text(model.postingPolicy(guildID: guildID).title).foregroundStyle(.secondary)
                let paused = model.isPostingPaused(guildID: guildID)
                Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                    model.setPostingPaused(!paused, guildID: guildID)
                }
                .help(paused ? "Post (or ask about) the slides held by the pause, in order" : "Hold slides in the queue without asking or posting")
            }
        }
    }

    // MARK: Predictions

    private var predictionsSection: some View {
        Section {
            HStack {
                Picker("Voter", selection: $voterID) {
                    Text("Pick someone").tag(String?.none)
                    ForEach(session.show.voters, id: \.id) { voter in
                        Text(voter.names.first ?? voter.id).tag(Optional(voter.id))
                    }
                }
                .frame(maxWidth: 220)
                TextField("Their pick", text: $pick, prompt: Text(isNumberRound ? "A number, like 1,500 or 1.5k" : "A name or @mention"))
                    .labelsHidden()
                    .onSubmit(submit)
                Button("Add", action: submit)
                    .disabled(voterID == nil || pick.trimmingCharacters(in: .whitespaces).isEmpty || !session.show.isVotingOpen)
            }
            if session.show.isVotingStopped {
                Label("Voting is stopped. Reopen Voting to take more guesses.", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            } else if !session.show.isVotingOpen {
                Label("Press Open Voting to start taking guesses.", systemImage: "lock")
                    .foregroundStyle(.secondary)
            }
            if let feedback {
                Label(feedback.text, systemImage: feedback.matched ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(feedback.matched ? .green : .red)
            }
            let guesses = session.show.numberGuesses.sorted { session.show.name(of: $0.key) < session.show.name(of: $1.key) }
            ForEach(guesses, id: \.key) { voter, guess in
                LabeledContent {
                    Text(AwardShow.format(guess)).monospacedDigit()
                } label: {
                    HStack(spacing: 6) {
                        AvatarCircle(userID: voter, name: session.show.name(of: voter), colorID: voter, size: 20)
                        Text(session.show.name(of: voter))
                    }
                }
            }
            let votes = session.show.votes.sorted { session.show.name(of: $0.key) < session.show.name(of: $1.key) }
            ForEach(votes, id: \.key) { voter, pick in
                LabeledContent {
                    HStack(spacing: 6) {
                        AvatarCircle(userID: pick, name: session.show.name(of: pick), colorID: pick, size: 20)
                        Text(session.show.name(of: pick))
                    }
                } label: {
                    HStack(spacing: 6) {
                        AvatarCircle(userID: voter, name: session.show.name(of: voter), colorID: voter, size: 20)
                        Text(session.show.name(of: voter))
                    }
                }
            }
        } header: {
            let award = session.show.predicting.flatMap { session.show.tile($0)?.award.name } ?? "this award"
            Text("\(isNumberRound ? "Number guesses" : "Predictions") for \(award) (\(session.show.votesIn.count))")
        } footer: {
            Text(isNumberRound
                 ? "Type a guess for someone who isn't in chat. It's read the same way chat messages are: the first number in it (1,500 · 1.5k · 42%). A newer guess replaces the voter's earlier one."
                 : "Type a pick for someone who isn't in chat. Typed picks are matched the same way chat messages are: a display name or an @mention. A newer pick replaces the voter's earlier one.")
        }
    }

    // MARK: Awards and finale haikus

    private var awardsSection: some View {
        Section {
            Toggle("Show the Server Mosts column", isOn: Binding(get: { session.show.includesServerMosts },
                                                                set: { on in update { $0.setIncludesServerMosts(on) } }))
            ForEach(session.show.tiles) { column in
                DisclosureGroup("\(column.column.title) (\(column.tiles.count { $0.state == .revealed }) of \(column.tiles.count) done)") {
                    ForEach(column.tiles) { tile in
                        tileRow(tile)
                    }
                }
            }
        } header: {
            Text("Awards")
        } footer: {
            Text("Columns with only one or two awards tonight go in Other. Server Mosts tiles skip predictions: opening one shows its top pick right away.")
        }
    }

    private var haikusSection: some View {
        Section {
            DisclosureGroup("Finale haikus (\(session.finaleHaikus.count) picked)") {
                if session.haikus.isEmpty {
                    Text("No haikus found in this server.").foregroundStyle(.secondary)
                } else {
                    ForEach(session.haikus) { haiku in
                        haikuRow(haiku)
                    }
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Picked haikus play one at a time, in the order you picked them, before the prediction scoreboard. If nobody voted, the show ends on the last haiku.")
                Text("On the stage: click a tile to open it · right-click a revealed tile to run it again · Space reveals or moves on · Esc back to the grid · ← → step the finale · ⌘↩ reveals from here.")
            }
        }
    }

    private func tileRow(_ tile: AwardShow.Tile) -> some View {
        HStack {
            Text(twemoji: "\(tile.award.emoji)  \(tile.award.name)")
            Spacer()
            switch tile.state {
            case .notRun:
                Button("Open") { update { $0.select(tile.id) } }
                    .disabled(session.show.predicting != nil)
            case .predicting:
                Text(session.show.isVotingOpen ? "Taking predictions" : session.show.isVotingStopped ? "Voting stopped" : "Voting not open")
                    .foregroundStyle(.orange)
                Button("Show") { update { $0.select(tile.id) } }
            case .revealed:
                if tile.mosts == nil {
                    ForEach(tile.everyWinner) { PersonAvatar(entry: $0, size: 20) }
                }
                Text(twemoji: tile.mosts?.top.label ?? tile.everyWinner.map(\.label).formatted(.list(type: .and)))
                    .foregroundStyle(.secondary)
                Button("Show") { update { $0.select(tile.id) } }
                Button("Run Again") { update { $0.runAgain(tile.id) } }
            }
        }
    }

    private func haikuRow(_ haiku: Haiku.Found) -> some View {
        Toggle(isOn: Binding(get: { session.isPicked(haiku.id) }, set: { _ in update { $0.toggleHaiku(haiku.id) } })) {
            VStack(alignment: .leading, spacing: 2) {
                if let order = session.finaleHaikus.firstIndex(where: { $0.id == haiku.id }) {
                    Text("#\(order + 1)").font(.caption.bold()).foregroundStyle(.tint)
                }
                Text(haiku.lines.joined(separator: " / ")).italic()
                HStack(spacing: 5) {
                    AvatarCircle(userID: haiku.authorID, name: haiku.author, colorID: haiku.authorID, size: 16)
                    Text("— \(haiku.author) · \(haiku.channel)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func submit() {
        guard let voterID, !pick.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var matched: String?
        update { matched = $0.enterPrediction(voterID: voterID, text: pick) }
        feedback = matched.map { (isNumberRound ? "Counted \($0)" : "Counted for \($0)", true) }
            ?? (isNumberRound ? "No number in that" : "Didn't match anyone", false)
        if matched != nil { pick = "" }
    }

    private var isNumberRound: Bool { session.show.guessMode == .number }

    private func update(_ change: (inout ShowSession) -> Void) {
        withAnimation(.spring(duration: 0.5)) { model.updateShow(guildID: guildID, change) }
    }
}
