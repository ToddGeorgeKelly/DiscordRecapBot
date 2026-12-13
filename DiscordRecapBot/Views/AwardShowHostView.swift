import SwiftUI

/// The host's control page for one server's awards show. A pinned header holds the show-level actions and a
/// Live | Settings switch: Live drives the stage, reads votes, and posts slides; Settings is the setup, still editable
/// mid-show.
struct AwardShowHostView: View {
    let model: RecapModel
    let guildID: String
    let serverName: String
    @Environment(\.openWindow) private var openWindow
    @State private var pane: HostPage.Pane
    @State private var voterID: String?
    @State private var pick = ""
    /// What happened to the last prediction typed in.
    @State private var feedback: (text: String, matched: Bool)?
    @State private var confirmingRestart = false

    init(model: RecapModel, guildID: String, serverName: String, pane: HostPage.Pane = .live) {
        self.model = model
        self.guildID = guildID
        self.serverName = serverName
        _pane = State(initialValue: pane)
    }

    private var session: ShowSession? { model.shows[guildID] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                if HostPage.Pane.shown(picked: pane, showRunning: session != nil) == .live, let session {
                    HostLivePane(model: model, guildID: guildID, session: session,
                                 voterID: $voterID, pick: $pick, feedback: $feedback)
                } else {
                    HostSettingsPane(model: model, guildID: guildID, serverName: serverName, session: session)
                }
            }
            .formStyle(.grouped)
        }
        .navigationTitle("Award show")
        .onChange(of: session?.show.predicting) { feedback = nil }
        .task(id: guildID) {
            // Check the bot's permissions before the show, so there's time to fix them.
            if model.winnerRoleSettings(guildID: guildID).givesRoles, model.roleChecks[guildID] == nil {
                model.checkWinnerRoles(guildID: guildID)
            }
        }
        .confirmationDialog("Restart the show?", isPresented: $confirmingRestart) {
            Button("Restart", role: .destructive) {
                model.startShow(guildID: guildID)
                feedback = nil
            }
        } message: {
            Text("Every tile goes back to not run and all predictions and points are cleared. Award, omit, host, max awards, and scoring changes since the show started are picked up.")
        }
    }

    // MARK: Header: always visible, the one place for show-level actions

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Award show · \(serverName)").font(.headline)
                statusLine
                    .font(.subheadline)
                    .lineLimit(1)
            }
            Spacer()
            if session != nil {
                Picker("Pane", selection: $pane) {
                    ForEach(HostPage.Pane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("Open Stage", systemImage: "rectangle.on.rectangle") {
                    openWindow(id: StageView.windowID, value: guildID)
                }
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Restart Show…", role: .destructive) { confirmingRestart = true }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else {
                Button("Start the Show", systemImage: "play.fill") {
                    model.startShow(guildID: guildID)
                    pane = .live
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var statusLine: some View {
        if let session {
            Label("On stage: \(session.status)", systemImage: "dot.radiowaves.left.and.right")
                .foregroundStyle(session.show.predicting != nil ? .orange : .secondary)
                .help(session.status)
        } else {
            Label("Not started · set it up below, then Start the Show", systemImage: "checklist")
                .foregroundStyle(.secondary)
        }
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
        .pickerStyle(.segmented)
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

#Preview("Host page — pre-show Settings") {
    AwardShowHostView(model: RecapModel(), guildID: "preview", serverName: "The Group Chat")
        .frame(width: 680, height: 900)
}

/// A show taking predictions on its first award.
/// `voting` runs a change on it first, like opening or stopping its voting.
@MainActor private func previewModelMidShow(voting: (inout ShowSession) -> Void = { _ in }) -> RecapModel {
    let model = RecapModel()
    let results = ServerResults(archive: LikesPreviewData.archive, omitted: [], nsfwOverride: nil)
    var session = ShowSession(show: results.makeShow(hostID: "alice"), haikus: results.haikus)
    if let id = session.show.tiles.first?.tiles.first?.id { session.select(id) }
    voting(&session)
    model.shows["g"] = session
    return model
}

#Preview("Host page — mid-show Live") {
    AwardShowHostView(model: previewModelMidShow(), guildID: "g", serverName: "The Group Chat")
        .frame(width: 680, height: 900)
}

#Preview("Host page — voting open") {
    AwardShowHostView(model: previewModelMidShow { $0.openVoting() }, guildID: "g", serverName: "The Group Chat")
        .frame(width: 680, height: 900)
}

#Preview("Host page — voting stopped") {
    AwardShowHostView(model: previewModelMidShow { $0.openVoting(); $0.stopVoting() }, guildID: "g", serverName: "The Group Chat")
        .frame(width: 680, height: 900)
}

#Preview("Host page — mid-show Settings") {
    AwardShowHostView(model: previewModelMidShow(), guildID: "g", serverName: "The Group Chat", pane: .settings)
        .frame(width: 680, height: 900)
}

/// Before the show, in Both with the spotlight Off, on a server where a couple of people would win most awards.
@MainActor private func previewModelLopsided() -> RecapModel {
    let model = RecapModel()
    model.setPreviewResults(ServerResults(archive: LikesPreviewData.archive, omitted: [], nsfwOverride: nil), guildID: "g")
    model.setScoringSettings(ScoringSettings(mode: .both, minMessages: 1), guildID: "g", save: false)
    return model
}

#Preview("Host page — Settings with a suggestion") {
    AwardShowHostView(model: previewModelLopsided(), guildID: "g", serverName: "The Group Chat", pane: .settings)
        .frame(width: 680, height: 1300)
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
