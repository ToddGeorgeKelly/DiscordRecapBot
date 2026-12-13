import SwiftUI

/// The host page's Settings pane: the setup before the show, still editable during it. While a show runs, sections
/// whose changes wait for Restart Show say so.
struct HostSettingsPane: View {
    let model: RecapModel
    let guildID: String
    let serverName: String
    /// The running show, or nil before it starts.
    let session: ShowSession?
    /// The suggested settings when the show would be lopsided; worked out off the main actor when the settings change.
    @State private var suggestion: ShowBalance.Suggestion?

    private var showRunning: Bool { session != nil }

    var body: some View {
        if !showRunning {
            Section {
                Text("Run \(serverName)'s awards as a live game: open the stage window, share it in OBS or Discord, and let chat predict each winner.")
                    .foregroundStyle(.secondary)
            }
        }
        hostSection
        channelsSection
        scoringSection
        WinnerRolesSection(title: "4  Winner roles", settings: model.winnerRoleSettings(guildID: guildID),
                           awards: model.results[guildID].map { $0.awards + $0.afterHoursAwards } ?? Award.all + Award.afterHours,
                           check: model.roleChecks[guildID], entries: model.roleGivers[guildID]?.entries ?? [],
                           onChange: { model.setWinnerRoleSettings($0, guildID: guildID) },
                           onCheck: { model.checkWinnerRoles(guildID: guildID) })
        MusicSettingsSection(music: model.music, title: "5  Music")
    }

    // MARK: Host

    private var hostSection: some View {
        Section {
            ShowHostPicker(users: model.results[guildID].map { Array($0.archive.users.values) } ?? [],
                           hostID: model.showHostID(guildID: guildID)) { model.setShowHostID($0, guildID: guildID) }
        } header: {
            header("1  Host", .host)
        } footer: {
            Text("You're left out of the prediction game: your own messages never count as votes.")
        }
    }

    // MARK: Channels & posting

    private var channelsSection: some View {
        Section {
            ShowChannelPicker(title: "Vote channel", noneTitle: "None (type predictions in by hand)",
                              channels: model.results[guildID]?.archive.channels ?? [],
                              channelID: model.voteChannelID(guildID: guildID)) { model.setVoteChannelID($0, guildID: guildID) }
            help("Chat picks are read here while an award takes predictions. None: type them in by hand on the Live tab.")
            ShowChannelPicker(title: "Post channel", noneTitle: "None (don't post slides)",
                              channels: model.results[guildID]?.archive.channels ?? [],
                              channelID: model.postChannelID(guildID: guildID)) { model.setPostChannelID($0, guildID: guildID) }
            help("Stage slides are posted here; it's the vote channel until you pick one. The bot needs Send Messages + Attach Files.")
            Picker("Post slides to chat", selection: Binding(get: { model.postingPolicy(guildID: guildID) },
                                                             set: { model.setPostingPolicy($0, guildID: guildID) })) {
                ForEach(PostingPolicy.allCases, id: \.self) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            help("Ask each time puts a Post or Skip prompt at the top of the Live tab before each slide goes out.")
            Toggle("Post animated images", isOn: Binding(get: { model.postsAnimatedImages(guildID: guildID) },
                                                         set: { model.setPostsAnimatedImages($0, guildID: guildID) }))
            help("Slides and `!recap` replies with something moving (a GIF, an animated banner or frame) are posted as GIFs instead of still pictures. They take a few seconds longer to draw, and fall back to the still when the GIF would be too big for Discord.")
        } header: {
            header("2  Channels & posting", .channels)
        }
    }

    // MARK: Scoring & limits

    private var scoringSection: some View {
        Section {
            let scoring = model.scoringSettings(guildID: guildID)
            if let suggestion {
                ShowBalanceBanner(suggestion: suggestion) { apply(suggestion) }
            }
            ScoringSettingsFields(settings: scoring, hasMaxAwards: (model.maxAwardsPerPerson(guildID: guildID) ?? 0) > 0) {
                model.setScoringSettings($0, guildID: guildID)
            }
            if scoring.mode == .both {
                spotlightStepper(scoring)
            }
            TextField("Max awards per person in the show",
                      value: Binding(get: { model.maxAwardsPerPerson(guildID: guildID) },
                                     set: { model.setMaxAwardsPerPerson($0, guildID: guildID) }),
                      format: .number, prompt: Text("No limit"))
                .help("Someone who'd win more keeps the ones they lead most clearly; the rest go to the next person. The sidebar still shows the true winners.")
            if let session { cappedPeople(session) }
            rareSharesFields
        } header: {
            header("3  Scoring & limits", .scoring)
        } footer: {
            Text("The share of total on rare awards applies right away; the rest takes effect on Restart Show. `!recap` ranks and the CSV use the scoring right away.")
        }
        .task(id: balanceKey) { await updateSuggestion() }
    }

    /// What the suggestion depends on, so it's only worked out again when one of these changes.
    private struct BalanceKey: Hashable {
        var scoring: ScoringSettings
        var maxAwards: Int?
        var hidden: Set<String>
        var hasResults: Bool
    }

    private var balanceKey: BalanceKey {
        let results = model.results[guildID]
        return BalanceKey(scoring: model.scoringSettings(guildID: guildID), maxAwards: model.maxAwardsPerPerson(guildID: guildID),
                          hidden: results?.hidden ?? [], hasResults: results != nil)
    }

    private func updateSuggestion() async {
        guard let results = model.results[guildID] else { return suggestion = nil }
        let key = balanceKey
        suggestion = await ServerResults.suggestion(for: results, scoring: key.scoring, maxAwards: key.maxAwards)
    }

    /// Takes the suggested settings; a running show picks them up on Restart Show.
    private func apply(_ suggestion: ShowBalance.Suggestion) {
        model.setScoringSettings(suggestion.scoring, guildID: guildID)
        if suggestion.suggestsMax { model.setMaxAwardsPerPerson(suggestion.maxAwards, guildID: guildID) }
    }

    /// Both mode's spotlight threshold: Off, or 1–20 big spots per person.
    private func spotlightStepper(_ scoring: ScoringSettings) -> some View {
        let range = ScoringSettings.spotlightRange
        return Group {
            Stepper(value: Binding(get: { scoring.spotlight ?? 0 }, set: { value in
                var changed = scoring
                changed.spotlight = value < range.lowerBound ? nil : min(value, range.upperBound)
                model.setScoringSettings(changed, guildID: guildID)
            }), in: 0...range.upperBound) {
                Text("Spotlight: " + (scoring.spotlight.map { "\($0) big \($0 == 1 ? "spot" : "spots") per person" } ?? "Off"))
            }
            help("Someone who'd win more than this many awards most overall keeps the big spot on stage only where they lead most clearly; on the rest, the per-message winner takes it. Both still get the role and count for predictions.")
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
        .help("Rare awards like Accidental Poet or Nice. have small totals, so \"100% of all pangrams\" can mean just one. Other awards always show their share. Applies right away.")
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

    // MARK: Pieces

    private func header(_ title: String, _ section: HostPage.SettingsSection) -> some View {
        HStack {
            Text(title)
            Spacer()
            if section.showsRestartBadge(showRunning: showRunning) {
                RestartBadge()
            }
        }
    }

    private func help(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// "Mochi would win 14 of 42 awards. Suggested: Both · Spotlight 3 · Max 5 → 27 people get a big spot (was 15) [Apply]".
struct ShowBalanceBanner: View {
    let suggestion: ShowBalance.Suggestion
    let onApply: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "scalemass")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.headline)
                    .font(.headline)
                Text(suggestion.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Apply", action: onApply)
                .buttonStyle(.borderedProminent)
                .help("Sets these scoring and max-award settings. A running show picks them up on Restart Show.")
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 10))
    }
}

/// Marks a settings section whose changes wait for Restart Show.
struct RestartBadge: View {
    var body: some View {
        Label("Applies on Restart Show", systemImage: "arrow.clockwise")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.orange.opacity(0.15), in: .capsule)
            .textCase(nil)
    }
}
