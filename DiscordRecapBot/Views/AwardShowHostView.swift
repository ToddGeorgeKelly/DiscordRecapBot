import SwiftUI

/// The host's control page for one server's awards show: opens the stage, drives it, reads votes from the vote channel,
/// posts slides to the post channel, and takes predictions typed in by hand.
struct AwardShowHostView: View {
    let model: RecapModel
    let guildID: String
    let serverName: String
    @Environment(\.openWindow) private var openWindow
    @State private var voterID: String?
    @State private var pick = ""
    /// What happened to the last prediction typed in.
    @State private var feedback: (text: String, matched: Bool)?
    @State private var confirmingRestart = false

    private var session: ShowSession? { model.shows[guildID] }

    var body: some View {
        Group {
            if let session {
                running(session)
            } else {
                ContentUnavailableView {
                    Label("Award show", systemImage: "sparkles.tv")
                } description: {
                    Text("Run \(serverName)'s awards as a live game: open the stage window, share it in OBS or Discord, and let chat predict each winner.")
                } actions: {
                    VStack(spacing: 16) {
                        Button("Start the Show") { model.startShow(guildID: guildID) }
                            .buttonStyle(.borderedProminent)
                        hostPicker
                            .frame(width: 320)
                        maxAwardsField
                            .frame(width: 320)
                        scoringFields
                            .frame(width: 320)
                        rareSharesFields
                            .frame(width: 320)
                        voteChannelPicker
                            .frame(width: 320)
                        postChannelPicker
                            .frame(width: 320)
                        Toggle("Give winner roles", isOn: Binding(
                            get: { model.winnerRoleSettings(guildID: guildID).givesRoles },
                            set: { on in
                                var settings = model.winnerRoleSettings(guildID: guildID)
                                settings.givesRoles = on
                                model.setWinnerRoleSettings(settings, guildID: guildID)
                            }))
                            .help("Each award's winners get its Discord role at the reveal. After Hours awards are skipped by default, since roles are visible server-wide. More options once the show starts.")
                            .frame(width: 320, alignment: .leading)
                    }
                }
            }
        }
        .navigationTitle("Award show")
        .onChange(of: session?.show.predicting) { feedback = nil }
        .task(id: guildID) {
            // Check the bot's permissions before the show, so there's time to fix them.
            if model.winnerRoleSettings(guildID: guildID).givesRoles, model.roleChecks[guildID] == nil {
                model.checkWinnerRoles(guildID: guildID)
            }
        }
    }

    private func running(_ session: ShowSession) -> some View {
        Form {
            if let poster = model.slidePosters[guildID], let post = poster.prompt {
                slidePrompt(post, waiting: poster.queue.waiting.count - 1)
            }

            Section {
                LabeledContent("On stage", value: session.status)
                HStack {
                    Button("Open Stage", systemImage: "rectangle.on.rectangle") {
                        openWindow(id: StageView.windowID, value: guildID)
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Restart Show…", role: .destructive) { confirmingRestart = true }
                }
                hostPicker
                maxAwardsField
                cappedPeople(session)
                scoringFields
                rareSharesFields
                voteChannelPicker
                chatVotesStatus
                postChannelPicker
                postingControls
                slidePostsStatus
            } footer: {
                Text("On the stage: click a tile to open it, right-click a revealed tile to run it again. Space reveals or moves on, Esc goes back to the grid, ← → step through the finale. A new host, max awards per person, or scoring takes effect on Restart Show. Chat is read every 2 seconds while an award takes predictions; Reveal reads it once more first.")
            }

            winnerRolesSection

            Section("Stage") {
                HStack {
                    Button("Reveal", systemImage: "sparkles") { update { $0.reveal() } }
                        .disabled(session.currentTile?.state != .predicting)
                        .keyboardShortcut(.return, modifiers: .command)
                    Button("Back to Grid", systemImage: "square.grid.3x3") { update { $0.backToGrid() } }
                        .disabled(session.screen == .grid)
                    Button("Run Again", systemImage: "arrow.counterclockwise") {
                        if let id = session.currentTile?.id { update { $0.runAgain(id) } }
                    }
                    .disabled(session.currentTile.map { $0.state == .notRun } ?? true)
                    Button("Finale", systemImage: "flag.checkered") { update { $0.startFinale() } }
                        .disabled(!session.hasFinale)
                        .help(session.hasFinale ? "" : "Pick a haiku below. The scoreboard only appears once someone has voted on a revealed award.")
                }
                if session.currentHaiku != nil || session.screen == .scoreboard {
                    HStack {
                        Button("Previous", systemImage: "chevron.left") { update { $0.previous() } }
                        Button("Next", systemImage: "chevron.right") { update { $0.advance() } }
                            .disabled(session.isLastSlide)
                    }
                }
            }

            if session.show.predicting != nil {
                predictionsSection(session)
            }

            Section {
                Toggle("Show the Server Mosts column", isOn: Binding(get: { session.show.includesServerMosts },
                                                                    set: { on in update { $0.setIncludesServerMosts(on) } }))
                ForEach(session.show.tiles) { column in
                    DisclosureGroup("\(column.column.title) (\(column.tiles.count { $0.state == .revealed }) of \(column.tiles.count) done)") {
                        ForEach(column.tiles) { tile in
                            tileRow(tile, session: session)
                        }
                    }
                }
            } header: {
                Text("Awards")
            } footer: {
                Text("Columns with only one or two awards tonight go in Other. Server Mosts tiles skip predictions: opening one shows its top pick right away.")
            }

            Section {
                if session.haikus.isEmpty {
                    Text("No haikus found in this server.").foregroundStyle(.secondary)
                } else {
                    ForEach(session.haikus) { haiku in
                        haikuRow(haiku, session: session)
                    }
                }
            } header: {
                Text("Finale haikus (\(session.finaleHaikus.count) picked)")
            } footer: {
                Text("Picked haikus play one at a time, in the order you picked them, before the prediction scoreboard. If nobody voted, the show ends on the last haiku.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Restart the show?", isPresented: $confirmingRestart) {
            Button("Restart", role: .destructive) {
                model.startShow(guildID: guildID)
                feedback = nil
            }
        } message: {
            Text("Every tile goes back to not run and all predictions and points are cleared. Award, omit, host, max awards, and scoring changes since the show started are picked up.")
        }
    }

    private var winnerRolesSection: some View {
        WinnerRolesSection(settings: model.winnerRoleSettings(guildID: guildID), check: model.roleChecks[guildID],
                           entries: model.roleGivers[guildID]?.entries ?? [],
                           onChange: { model.setWinnerRoleSettings($0, guildID: guildID) },
                           onCheck: { model.checkWinnerRoles(guildID: guildID) })
    }

    private var hostPicker: some View {
        ShowHostPicker(users: model.results[guildID].map { Array($0.archive.users.values) } ?? [],
                       hostID: model.showHostID(guildID: guildID)) { model.setShowHostID($0, guildID: guildID) }
    }

    /// Blank is no limit. Show only: the sidebar keeps the true winners.
    private var maxAwardsField: some View {
        TextField("Max awards per person in the show",
                  value: Binding(get: { model.maxAwardsPerPerson(guildID: guildID) },
                                 set: { model.setMaxAwardsPerPerson($0, guildID: guildID) }),
                  format: .number, prompt: Text("No limit"))
            .help("Someone who'd win more keeps the ones they lead most clearly; the rest go to the next person. The sidebar still shows the true winners.")
    }

    /// The show picks the scoring up on Restart Show; `!recap` ranks and the CSV right away.
    private var scoringFields: some View {
        ScoringSettingsFields(settings: model.scoringSettings(guildID: guildID),
                              hasMaxAwards: (model.maxAwardsPerPerson(guildID: guildID) ?? 0) > 0) {
            model.setScoringSettings($0, guildID: guildID)
        }
    }

    /// When rare awards (haikus, pangrams…) show "100% of all pangrams" on stage and on `!recap` slides. Applies right away.
    @ViewBuilder private var rareSharesFields: some View {
        let rule = model.rareShareRule(guildID: guildID)
        Picker("Share of total on rare awards", selection: Binding(get: { rule.mode }, set: { mode in
            var changed = rule
            changed.mode = mode
            model.setRareShareRule(changed, guildID: guildID)
        })) {
            ForEach(ShareOfTotal.RareRule.Mode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .help("Rare awards like Accidental Poet or Nice. have small totals, so \"100% of all pangrams\" can mean just one. Other awards always show their share.")
        if rule.mode == .atLeast {
            Stepper("Total of at least \(rule.minimum)", value: Binding(get: { rule.minimum }, set: { minimum in
                var changed = rule
                changed.minimum = minimum
                model.setRareShareRule(changed, guildID: guildID)
            }), in: 2...1000)
        }
    }

    /// Who the limit kicked in for when the show started.
    @ViewBuilder private func cappedPeople(_ session: ShowSession) -> some View {
        let capped = session.show.cappedPeople
        if (session.show.maxAwardsPerPerson ?? 0) > 0 {
            LabeledContent("Capped") {
                Text(capped.isEmpty ? "Nobody hit the limit" : capped.joined(separator: "\n"))
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var voteChannelPicker: some View {
        ShowChannelPicker(title: "Vote channel", noneTitle: "None (type predictions in by hand)",
                          channels: model.results[guildID]?.archive.channels ?? [],
                          channelID: model.voteChannelID(guildID: guildID)) { model.setVoteChannelID($0, guildID: guildID) }
    }

    private var postChannelPicker: some View {
        ShowChannelPicker(title: "Post channel", noneTitle: "None (don't post slides)",
                          channels: model.results[guildID]?.archive.channels ?? [],
                          channelID: model.postChannelID(guildID: guildID)) { model.setPostChannelID($0, guildID: guildID) }
    }

    @ViewBuilder private var chatVotesStatus: some View {
        LabeledContent("Chat votes") {
            if let status = model.votePollers[guildID]?.status {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(status.text)
                        .foregroundStyle(status.isProblem ? .red : .secondary)
                    if let note = status.note {
                        Text(note).font(.caption).foregroundStyle(.orange)
                    }
                }
            } else if let channelID = model.voteChannelID(guildID: guildID) {
                Text(model.token.isEmpty ? "Connect with the bot token to read votes from chat"
                     : "Votes are read from #\(model.channelName(channelID, guildID: guildID)) while an award takes predictions")
                    .foregroundStyle(.secondary)
            } else {
                Text("Pick a vote channel to read votes from chat").foregroundStyle(.secondary)
            }
        }
    }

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
            Text("Always Post and Never Post change the setting below; switch it back to Ask each time there.")
        }
    }

    private var postingControls: some View {
        HStack {
            Picker("Post slides to chat", selection: Binding(get: { model.postingPolicy(guildID: guildID) },
                                                             set: { model.setPostingPolicy($0, guildID: guildID) })) {
                ForEach(PostingPolicy.allCases, id: \.self) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            let paused = model.isPostingPaused(guildID: guildID)
            Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                model.setPostingPaused(!paused, guildID: guildID)
            }
            .help(paused ? "Post (or ask about) the slides held by the pause, in order" : "Hold slides in the queue without asking or posting")
        }
    }

    @ViewBuilder private var slidePostsStatus: some View {
        LabeledContent("Slide posts") {
            if let poster = model.slidePosters[guildID], let status = poster.status {
                HStack {
                    Text(status.text)
                        .foregroundStyle(status.isProblem ? .red : .secondary)
                    if status.canRetry {
                        Button("Retry", systemImage: "arrow.clockwise") { poster.retry() }
                    }
                }
            } else if let channelID = model.postChannelID(guildID: guildID) {
                Text(model.token.isEmpty ? "Connect with the bot token to post slides"
                     : model.postingPolicy(guildID: guildID) == .never ? "Off"
                     : model.isPostingPaused(guildID: guildID) ? "Paused · 0 waiting"
                     : "Slides go to #\(model.channelName(channelID, guildID: guildID)) (needs Send Messages + Attach Files)")
                    .foregroundStyle(.secondary)
            } else {
                Text("Pick a post channel to post slides").foregroundStyle(.secondary)
            }
        }
    }

    private func predictionsSection(_ session: ShowSession) -> some View {
        Section {
            Picker("Voter", selection: $voterID) {
                Text("Pick someone").tag(String?.none)
                ForEach(session.show.voters, id: \.id) { voter in
                    Text(voter.names.first ?? voter.id).tag(Optional(voter.id))
                }
            }
            TextField("Their pick", text: $pick, prompt: Text("A name or @mention"))
                .onSubmit(submit)
            HStack {
                Button("Add Prediction", action: submit)
                    .disabled(voterID == nil || pick.trimmingCharacters(in: .whitespaces).isEmpty)
                if let feedback {
                    Label(feedback.text, systemImage: feedback.matched ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(feedback.matched ? .green : .red)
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
            Text("Predictions (\(session.show.votes.count))")
        } footer: {
            Text("Typed picks are matched the same way chat messages will be: a display name or an @mention. A newer pick replaces the voter's earlier one.")
        }
    }

    private func tileRow(_ tile: AwardShow.Tile, session: ShowSession) -> some View {
        HStack {
            Text(twemoji: "\(tile.award.emoji)  \(tile.award.name)")
            Spacer()
            switch tile.state {
            case .notRun:
                Button("Open") { update { $0.select(tile.id) } }
                    .disabled(session.show.predicting != nil)
            case .predicting:
                Text("Taking predictions").foregroundStyle(.orange)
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

    private func haikuRow(_ haiku: Haiku.Found, session: ShowSession) -> some View {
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
        feedback = matched.map { ("Counted for \($0)", true) } ?? ("Didn't match anyone", false)
        if matched != nil { pick = "" }
    }

    private func update(_ change: (inout ShowSession) -> Void) {
        withAnimation(.spring(duration: 0.5)) { model.updateShow(guildID: guildID, change) }
    }
}

/// A text channel for the show: the vote channel, whose messages are read as votes, or the post channel, where slides go.
/// Lists the archive's channels; a channel made after the last scan can be pasted in by ID.
struct ShowChannelPicker: View {
    let title: String
    /// The None choice, saying what None means here.
    let noneTitle: String
    let channels: [ArchivedChannel]
    let channelID: String?
    let onChange: (String?) -> Void
    @State private var typingID = false
    @State private var typedID = ""

    private static let otherTag = "other"

    private var sorted: [ArchivedChannel] {
        channels.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(title, selection: Binding(
                get: { typingID ? Self.otherTag : channelID ?? "" },
                set: { tag in
                    typingID = tag == Self.otherTag
                    if !typingID { onChange(tag.isEmpty ? nil : tag) }
                })) {
                Text(noneTitle).tag("")
                ForEach(sorted) { channel in
                    Text("#\(channel.name)").tag(channel.id)
                }
                if let channelID, !channels.contains(where: { $0.id == channelID }) {
                    Text("Channel \(channelID)").tag(channelID)
                }
                Divider()
                Text("Other channel ID…").tag(Self.otherTag)
            }
            if typingID {
                TextField("Channel ID", text: $typedID, prompt: Text("Right-click the channel in Discord → Copy Channel ID"))
                    .onSubmit {
                        let id = typedID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard UInt64(id) != nil else { return }
                        onChange(id)
                        typingID = false
                        typedID = ""
                    }
            }
        }
    }
}

/// "You are": the host @-picks themselves from the server's members so their own messages never count as votes.
/// Blank means nobody is skipped.
struct ShowHostPicker: View {
    let users: [ArchivedUser]
    let hostID: String?
    let onChange: (String?) -> Void
    @State private var text = ""

    private var suggestions: [ArchivedUser] {
        OmitList.suggestions(for: text, users: users, omitted: [], limit: 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let hostID {
                LabeledContent("You are") {
                    HStack(spacing: 4) {
                        let hostName = users.first { $0.id == hostID }?.displayName ?? hostID
                        AvatarCircle(userID: hostID, name: hostName, colorID: hostID, size: 18)
                        Text("@\(hostName)")
                            .lineLimit(1)
                        Button("Clear host", systemImage: "xmark.circle.fill") { onChange(nil) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 8)
                    .background(.tint.opacity(0.15), in: .capsule)
                }
            } else {
                TextField("You are", text: $text, prompt: Text("Type @ to find yourself (optional)"))
                    .onSubmit { if let first = suggestions.first { pick(first) } }
                ForEach(suggestions, id: \.id) { user in
                    Button { pick(user) } label: {
                        Label {
                            Text("@\(user.displayName)")
                        } icon: {
                            AvatarCircle(userID: user.id, name: user.displayName, colorID: user.id, size: 20)
                        }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func pick(_ user: ArchivedUser) {
        onChange(user.id)
        text = ""
    }
}

/// Totals, Per message, or Both for the rate-able awards; the message minimum; and, when there's a max awards per
/// person, whether per-message wins count toward it.
struct ScoringSettingsFields: View {
    let settings: ScoringSettings
    let hasMaxAwards: Bool
    let onChange: (ScoringSettings) -> Void

    var body: some View {
        Picker("Scoring", selection: Binding(get: { settings.mode }, set: { mode in change { $0.mode = mode } })) {
            ForEach(ScoringSettings.Mode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .help("Per message scores style and timing awards (Night Owl, Meme Lord…) by rate, so the biggest posters don't sweep them. Both gives each of those awards two winners: most overall and best per message. Volume, rare, and After Hours awards always stay totals. Takes effect on Restart Show.")
        if settings.mode != .totals {
            TextField("Min messages to qualify",
                      value: Binding(get: { settings.minMessages }, set: { minimum in change { $0.minMessages = max(1, minimum) } }),
                      format: .number, prompt: Text("\(ScoringSettings.defaultMinMessages)"))
                .help("Only people with at least this many messages can win per message, so a handful of messages can't win on a tiny number.")
            if hasMaxAwards {
                Toggle("Per-message wins count toward the max", isOn: Binding(
                    get: { settings.perMessageWinsCountTowardCap },
                    set: { on in change { $0.perMessageWinsCountTowardCap = on } }))
                    .help("Off: a per-message win never uses up one of someone's max awards. On: winning both ways still counts as one.")
            }
        }
    }

    private func change(_ edit: (inout ScoringSettings) -> Void) {
        var changed = settings
        edit(&changed)
        onChange(changed)
    }
}

#Preview("Scoring settings") {
    @Previewable @State var settings = ScoringSettings(mode: .both)
    Form {
        Section {
            ScoringSettingsFields(settings: settings, hasMaxAwards: true) { settings = $0 }
        } footer: {
            Text("A new host, max awards per person, or scoring takes effect on Restart Show.")
        }
    }
    .formStyle(.grouped)
    .frame(width: 520, height: 260)
}
