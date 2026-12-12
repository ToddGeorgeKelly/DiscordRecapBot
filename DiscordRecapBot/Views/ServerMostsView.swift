import SwiftUI

/// Server Mosts: one card per server-wide favorite, like the most-used emoji and the busiest day.
struct ServerMostsView: View {
    let mosts: ServerMosts
    /// Why the game cards are missing, if they are.
    let gamesNotice: GamesNotice?
    let isRefreshingRoles: Bool
    /// Every scanned channel, for the "Leave out chats…" picker.
    let channels: [ArchivedChannel]
    let excludedChannelIDs: Set<String>
    let onRefreshRoles: () -> Void
    let onShowGameRoles: () -> Void
    let onExcludeChannels: (Set<String>) -> Void

    @State private var pickingChats = false

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Server Mosts").font(.largeTitle.bold())
                    Text("The whole server's favorites this year. Bots don't count.")
                        .foregroundStyle(.secondary)
                }

                if let gamesNotice {
                    gamesCallout(gamesNotice)
                }
                if mosts.board(.busiestChats) == nil, !excludedChannelIDs.isEmpty {
                    callout(systemImage: "number",
                            text: "Busiest chat is hidden because every chat with messages is left out.") {
                        Button("Leave Out Chats…") { pickingChats = true }
                    }
                }

                if mosts.stats.isEmpty {
                    ContentUnavailableView("Nothing here yet", systemImage: "trophy",
                                           description: Text("Scan the server to see its favorites."))
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(mosts.stats) { board in
                            if let card = MostsCard(board: board) {
                                MostsCardView(card: card, mosts: mosts, excludedCount: excludedChannelIDs.count) {
                                    pickingChats = true
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $pickingChats) {
            MostsChatsView(channels: channels, excluded: excludedChannelIDs, onChange: onExcludeChannels)
        }
    }

    @ViewBuilder
    private func gamesCallout(_ notice: GamesNotice) -> some View {
        switch notice {
        case .refreshRoles:
            callout(systemImage: "gamecontroller",
                    text: "Refresh roles to see game stats. This scan was saved before roles were recorded.") {
                if isRefreshingRoles {
                    ProgressView().controlSize(.small)
                    Text("Refreshing…").foregroundStyle(.secondary)
                } else {
                    Button("Refresh Roles", action: onRefreshRoles)
                }
            }
        case .pickGameRoles:
            callout(systemImage: "gamecontroller",
                    text: "Pick which roles are games to see the most popular and most-pinged games.") {
                Button("Pick Game Roles…", action: onShowGameRoles)
            }
        }
    }

    private func callout<Actions: View>(systemImage: String, text: String,
                                        @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
            Text(text)
            Spacer()
            actions()
        }
        .padding(12)
        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 10))
    }
}

/// One stat: the top pick big, then the runners-up.
private struct MostsCardView: View {
    let card: MostsCard
    let mosts: ServerMosts
    let excludedCount: Int
    let onPickChats: () -> Void

    private var stat: ServerMosts.Stat { card.stat ?? .topWords }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title).font(.headline)
                Text(card.blurb).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 12) {
                if stat == .mostUsedEmoji {
                    MostsEmoji(entry: card.top, size: 56)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if stat != .mostUsedEmoji || CustomEmoji(entryID: card.top.id) != nil {
                        Text(twemoji: card.top.label, size: 24)
                            .font(.system(size: 24, weight: .bold))
                            .lineLimit(2)
                    }
                    Text(stat.valueLabel(card.top.value))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.tint)
                    if let detail = card.top.detail, !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }

            if !card.runnersUp.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(card.runnersUp.enumerated()), id: \.element.id) { index, entry in
                        runnerUp(rank: index + 2, entry)
                    }
                }
            }

            if stat == .mostUsedEmoji {
                emojiSplit
            }
            if stat == .busiestChats {
                Button(excludedCount == 0 ? "Leave out chats…" : "Leave out chats… (\(excludedCount) left out)",
                       action: onPickChats)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
    }

    private func runnerUp(rank: Int, _ entry: Leaderboard.Entry) -> some View {
        HStack(spacing: 8) {
            Text("\(rank).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .trailing)
            if stat == .mostUsedEmoji {
                MostsEmoji(entry: entry, size: 18)
                if CustomEmoji(entryID: entry.id) != nil {
                    Text(entry.label).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text(twemoji: entry.label).lineLimit(1)
            }
            Spacer()
            Text(stat.valueLabel(entry.value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    /// The emoji typed most and the reactions used most, side by side.
    @ViewBuilder
    private var emojiSplit: some View {
        let halves = [("Typed", mosts.typedEmoji), ("Reactions", mosts.reactionEmoji)].compactMap { title, board in
            board.map { (title, Array($0.entries.prefix(3))) }
        }
        if !halves.isEmpty {
            Divider()
            HStack(alignment: .top, spacing: 16) {
                ForEach(halves, id: \.0) { title, entries in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(entries) { entry in
                            HStack(spacing: 6) {
                                MostsEmoji(entry: entry, size: 16)
                                if CustomEmoji(entryID: entry.id) != nil {
                                    Text(entry.label).font(.caption).lineLimit(1)
                                }
                                Text(stat.valueLabel(entry.value)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// A Most-used emoji entry: Twemoji artwork, or a custom server emoji's image from Discord (a placeholder until it loads).
/// Callers show a custom emoji's `:name:` beside it.
struct MostsEmoji: View {
    let entry: Leaderboard.Entry
    let size: CGFloat

    var body: some View {
        if let custom = CustomEmoji(entryID: entry.id) {
            AsyncImage(url: custom.imageURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    // Loading, or offline: a stand-in; the `:name:` is shown next to it.
                    Image(systemName: "face.smiling")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: size, height: size)
            .accessibilityLabel(entry.label)
        } else {
            EmojiImage(entry.label, size: size)
        }
    }
}

#Preview("Server Mosts") {
    ServerMostsView(mosts: .preview, gamesNotice: nil, isRefreshingRoles: false,
                    channels: MostsChatsView.previewChannels, excludedChannelIDs: ["4"],
                    onRefreshRoles: {}, onShowGameRoles: {}, onExcludeChannels: { _ in })
        .frame(width: 900, height: 1100)
}

#Preview("Needs roles") {
    ServerMostsView(mosts: .preview, gamesNotice: .refreshRoles, isRefreshingRoles: false,
                    channels: MostsChatsView.previewChannels, excludedChannelIDs: [],
                    onRefreshRoles: {}, onShowGameRoles: {}, onExcludeChannels: { _ in })
        .frame(width: 900, height: 500)
}

#Preview("Pick game roles") {
    ServerMostsView(mosts: .preview, gamesNotice: .pickGameRoles, isRefreshingRoles: false,
                    channels: MostsChatsView.previewChannels, excludedChannelIDs: [],
                    onRefreshRoles: {}, onShowGameRoles: {}, onExcludeChannels: { _ in })
        .frame(width: 900, height: 500)
}

extension ServerMosts {
    /// A small server's worth of favorites, for previews.
    static var preview: ServerMosts {
        var archive = ServerArchive(guildID: "g", guildName: "Preview", rangeStart: .distantPast, rangeEnd: .distantFuture)
        for (id, name) in [("alice", "Alice"), ("bob", "Bob"), ("carl", "Carl"), ("dana", "Dana")] {
            archive.users[id] = ArchivedUser(id: id, displayName: name, isBot: false)
        }
        archive.channels = MostsChatsView.previewChannels
        archive.roles = [
            ArchivedRole(id: "101", name: "Minecraft", color: 0x2ECC71, position: 4),
            ArchivedRole(id: "102", name: "Valorant", color: 0xE74C3C, position: 3),
            ArchivedRole(id: "103", name: "League", color: 0x3498DB, position: 2),
        ]
        archive.memberRoleIDs = ["alice": ["101", "102"], "bob": ["101"], "carl": ["101", "103"], "dana": ["102"]]
        let people = ["alice", "bob", "carl", "dana"]
        let texts = [
            "lol 🔥 that build is insane <@&101> https://youtube.com/watch?v=1",
            "😂😂 pizza tonight? <@&102>",
            "🔥 pizza is the answer https://tenor.com/view/dance-123",
            "gg 🎉 <:pog:111> https://youtube.com/watch?v=2",
            "pizza ❤️ <@&101>",
            "😂 again https://reddit.com/r/foo",
        ]
        let start = Date(timeIntervalSince1970: 1_772_582_400)
        archive.messages = (0..<180).map { index in
            ArchivedMessage(id: "\(index)", channelID: ["1", "1", "1", "2", "2", "3", "4", "5"][index % 8],
                            authorID: people[index % 4], timestamp: start.addingTimeInterval(Double(index % 23) * 86400 * 9),
                            content: texts[index % texts.count], attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [],
                            replyToAuthorID: nil, isEdited: false, isPinned: false,
                            reactions: index % 3 == 0 ? [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: 2, userIDs: nil),
                                                         ArchivedReaction(emoji: "pog", emojiKey: "pog:111", count: 1, userIDs: nil)] : [])
        }
        return ServerMosts.compute(archive: archive, gameRoleIDs: ["101", "102", "103"], excludedChannelIDs: ["4"],
                                   timeZone: .current)
    }
}
