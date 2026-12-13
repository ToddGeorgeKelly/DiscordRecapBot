import SwiftUI
import UniformTypeIdentifiers

/// What's selected in the sidebar: one saved server's award, haiku page, or raw stat leaderboard.
struct SidebarItem: Hashable {
    enum Page: Hashable {
        case omitted
        case manageAwards
        case customAwards
        case awardShow
        case nsfwChannels
        case serverMosts
        case gameRoles
        case likes
        case recaps
        case award(Award.ID)
        case haikus
        case board(Leaderboard.ID)
    }

    var guildID: String
    var page: Page
}

struct SidebarView: View {
    @Bindable var model: RecapModel
    @Binding var selection: SidebarItem?
    @State private var exportDocument: ExportDocument?
    @State private var exportType: UTType = .commaSeparatedText
    @State private var exportName = ""
    /// Groups inside a server section the user flipped from their default (Awards and Poetry open, Raw Stats closed).
    @State private var toggledGroups: Set<String> = []

    var body: some View {
        List(selection: $selection) {
            Section("Connect") {
                SecureField("Bot token", text: $model.token)
                    .onSubmit { Task { await model.connect() } }
                Button(model.isConnecting ? "Connecting…" : "Connect") {
                    Task { await model.connect() }
                }
                .disabled(model.token.isEmpty || model.isConnecting)

                if !model.guilds.isEmpty {
                    Picker("Server", selection: $model.selectedGuildID) {
                        ForEach(model.guilds) { guild in
                            Text(guild.name).tag(Optional(guild.id))
                        }
                    }
                    .disabled(model.isScanning)
                }
            }

            if model.selectedGuild != nil {
                scanSection
            }

            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            ForEach(model.savedServers) { server in
                Section(server.guildName, isExpanded: Binding(
                    get: { model.isExpanded(server.guildID) },
                    set: { model.setExpanded($0, guildID: server.guildID) })) {
                    if model.isLoading(server.guildID) {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Crunching the numbers…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let results = model.results[server.guildID] {
                        serverRows(results, guildID: server.guildID)
                    } else if !model.isLoading(server.guildID) {
                        Text("Couldn't load this server's saved scan.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Banners, profile colors, and show GIFs downloading in the background, on every page.
            DownloadsFooter(entries: model.downloads.visible()) { guildID in
                model.savedServers.count > 1 ? model.savedServers.first { $0.guildID == guildID }?.guildName : nil
            }
            .animation(.easeOut(duration: 0.3), value: model.downloads.visible())
        }
        .navigationTitle("Year in Review")
        .toolbar {
            if let results = selection.flatMap({ model.results[$0.guildID] }) {
                let archive = results.archive
                Menu("Export", systemImage: "square.and.arrow.up") {
                    Button("Leaderboards (CSV)…") {
                        export(Data(CSVExport.csv(for: results.boards, awards: results.awards,
                                                   minMessages: model.scoringSettings(guildID: archive.guildID).minMessages).utf8), type: .commaSeparatedText,
                               name: "\(archive.guildName) 2026 Leaderboards")
                    }
                    Button("Raw data (JSON)…") {
                        let encoder = JSONEncoder()
                        encoder.dateEncodingStrategy = .iso8601
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        if let data = try? encoder.encode(archive) {
                            export(data, type: .json, name: "\(archive.guildName) 2026 Raw Data")
                        }
                    }
                }
            }
        }
        .fileExporter(isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                      document: exportDocument, contentType: exportType, defaultFilename: exportName) { _ in }
    }

    @ViewBuilder
    private func serverRows(_ results: ServerResults, guildID: String) -> some View {
        Label("Omitted people (\(results.omitted.count))", systemImage: "person.crop.circle.badge.minus")
            .tag(SidebarItem(guildID: guildID, page: .omitted))
        Label("Manage awards", systemImage: "slider.horizontal.3")
            .tag(SidebarItem(guildID: guildID, page: .manageAwards))
        Label("Custom awards (\(results.customAwards.awards.count))", systemImage: "wand.and.stars")
            .tag(SidebarItem(guildID: guildID, page: .customAwards))
        Label("Award show", systemImage: "sparkles.tv")
            .tag(SidebarItem(guildID: guildID, page: .awardShow))
        Label("Server Mosts (\(results.serverMosts.stats.count))", systemImage: "trophy")
            .tag(SidebarItem(guildID: guildID, page: .serverMosts))
        Label("Game roles (\(results.gameRoleIDs.count))", systemImage: "gamecontroller")
            .tag(SidebarItem(guildID: guildID, page: .gameRoles))
        Label("Likes: \(results.likeRule.mode.title)", systemImage: "heart")
            .tag(SidebarItem(guildID: guildID, page: .likes))
        Label("Recaps", systemImage: "person.crop.rectangle.stack")
            .tag(SidebarItem(guildID: guildID, page: .recaps))
        group("Awards", guildID: guildID, openByDefault: true) {
            awardRows(results.shownAwards(results.awards), boards: results.boards, guildID: guildID)
        }
        group("🔞 After Hours", guildID: guildID, openByDefault: false) {
            Label("NSFW channels (\(results.nsfwChannelIDs.count))", systemImage: "eye.slash")
                .tag(SidebarItem(guildID: guildID, page: .nsfwChannels))
            if results.nsfwChannelIDs.isEmpty {
                Text("No NSFW channels yet. Rescan to read Discord's age-restricted flags, or pick channels above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                awardRows(results.shownAwards(results.afterHoursAwards), boards: results.afterHoursBoards, guildID: guildID)
            }
        }
        group("Poetry Corner", guildID: guildID, openByDefault: true) {
            Label("Accidental Haikus (\(results.haikus.count))", systemImage: "leaf")
                .tag(SidebarItem(guildID: guildID, page: .haikus))
        }
        ForEach(Leaderboard.Category.allCases, id: \.self) { category in
            let boards = results.boards.filter { $0.category == category }
            if !boards.isEmpty {
                group("Raw Stats · \(category.rawValue)", guildID: guildID, openByDefault: false) {
                    ForEach(boards) { board in
                        Label(board.title, systemImage: symbol(for: category))
                            .tag(SidebarItem(guildID: guildID, page: .board(board.id)))
                    }
                }
            }
        }
    }

    private func awardRows(_ awards: [Award], boards: [Leaderboard], guildID: String) -> some View {
        ForEach(awards) { award in
            VStack(alignment: .leading, spacing: 2) {
                Text(twemoji: "\(award.emoji)  \(award.name)")
                HStack(spacing: 4) {
                    if let winner = award.winner(in: boards), !winner.people.isEmpty {
                        PersonAvatar(entry: winner, size: 14)
                    }
                    Text(award.winner(in: boards)?.label ?? "No winner yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tag(SidebarItem(guildID: guildID, page: .award(award.id)))
        }
        .environment(\.stageAvatars, model.avatars(guildID: guildID))
    }

    private func group<Content: View>(_ title: String, guildID: String, openByDefault: Bool,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        let key = "\(guildID)/\(title)"
        return DisclosureGroup(isExpanded: Binding(
            get: { toggledGroups.contains(key) != openByDefault },
            set: { if $0 == openByDefault { toggledGroups.remove(key) } else { toggledGroups.insert(key) } }),
            content: content) { Text(twemoji: title) }
    }

    @ViewBuilder
    private var scanSection: some View {
        Section("Scan 2026") {
            if let progress = model.progress {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(progress.channelsDone), total: Double(max(progress.channelsTotal, 1)))
                    Text(progress.channelNames.map { "#\($0)" }.joined(separator: ", "))
                        .font(.callout.weight(.medium))
                    Text("\(progress.channelsDone) of \(progress.channelsTotal) channels done · \(progress.messagesCollected.formatted()) messages")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Stop (progress is saved)", role: .cancel) { model.cancelScan() }
            } else if model.isScanning {
                ProgressView("Finding channels…")
            } else {
                Toggle("Track who reacted (slower)", isOn: $model.includeReactors)
                    .help("Needed for 'Reactions given'. Costs one extra request per emoji per message.")
                Button(scanButtonTitle) { model.startScan() }
                    .buttonStyle(.borderedProminent)
                if model.archive != nil {
                    Button("Start Over", role: .destructive) { model.startOver() }
                }
            }

            if let archive = model.archive {
                let done = archive.channels.filter { $0.status == .complete }.count
                let blocked = archive.channels.filter { $0.status == .noAccess }.count
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(archive.messages.count.formatted()) messages from \(archive.users.count) people")
                    Text("\(done) of \(archive.channels.count) channels scanned" + (blocked > 0 ? " · \(blocked) not readable" : ""))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }

    private var scanButtonTitle: String {
        guard let archive = model.archive else { return "Scan Server" }
        return archive.channels.contains { $0.status == .pending } ? "Resume Scan" : "Rescan New Channels"
    }

    private func export(_ data: Data, type: UTType, name: String) {
        exportType = type
        exportName = name
        exportDocument = ExportDocument(data: data)
    }

    private func symbol(for category: Leaderboard.Category) -> String {
        switch category {
        case .activity: "bubble.left.and.bubble.right"
        case .reactions: "face.smiling"
        case .style: "textformat"
        case .timing: "clock"
        case .pairs: "person.2"
        case .server: "server.rack"
        case .houseRules: "wand.and.stars"
        case .afterHours: "moon.stars"
        case .mosts: "trophy"
        }
    }
}
