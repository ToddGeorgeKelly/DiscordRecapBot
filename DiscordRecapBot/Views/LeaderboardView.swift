import Charts
import SwiftUI

/// A ranked bar chart for one stat, plus the full ranked list underneath.
struct LeaderboardView: View {
    let board: Leaderboard
    /// When shown for an award: adds the award header and starts on the award's end of the ranking.
    var award: Award? = nil
    /// Individual messages shown under the ranking, e.g. the longest ones for an average-length award.
    var singleMessages: Leaderboard? = nil
    /// Most Wanted's "pinged most by": who @mentioned the winner most. Avatars come from the `stageAvatars` environment.
    var topMentioners: [Leaderboard.Entry] = []
    /// Certified Banger's winning message(s), quoted under the winner, counted by `likeRule`.
    var likedMessages: [LikedMessage] = []
    var likeRule = LikeRule()
    /// A message award's winner(s) with every one of their matching messages (pangrams, Nice., jinxes…).
    var matchingMessages: [WinnerMatches] = []
    /// Channels whose matches get a 🔞 tag; they're never quoted on stage.
    var nsfwChannels: Set<String> = []

    /// One winner (a person or a jinx pair) and their matches, oldest first.
    struct WinnerMatches: Identifiable {
        var winner: Leaderboard.Entry
        var matches: [AwardExamples.Example]
        var id: String { winner.id }
    }

    typealias Order = Leaderboard.Order

    /// nil until the user picks; until then, follow the award.
    @State private var chosenOrder: Order?
    private var order: Order { chosenOrder ?? (award.map { $0.pick == .most } == false ? .least : .most) }
    @State private var limit = 15
    @State private var hidingZeros = false

    private var ranked: [(rank: Int, entry: Leaderboard.Entry)] {
        board.ranked(order: order, hidingZeros: hidingZeros)
    }

    private var charted: [(rank: Int, entry: Leaderboard.Entry)] {
        Array(ranked.prefix(limit))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let award {
                    awardHeader(award)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(board.title).font(.largeTitle.bold())
                        Text(board.blurb).foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Picker("Show", selection: Binding(get: { order }, set: { chosenOrder = $0 })) {
                        ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Picker("Top", selection: $limit) {
                        Text("10").tag(10)
                        Text("15").tag(15)
                        Text("25").tag(25)
                        Text("50").tag(50)
                    }
                    .fixedSize()
                    Toggle("Hide zeros", isOn: $hidingZeros)
                }

                if ranked.isEmpty {
                    ContentUnavailableView("Nothing here yet", systemImage: "chart.bar")
                } else {
                    chart
                    rankedList
                }
                ForEach(matchingMessages.filter { !$0.matches.isEmpty }) { group in
                    matchList(group)
                }
                if let singleMessages, !singleMessages.entries.isEmpty {
                    singleMessageList(singleMessages)
                }
            }
            .padding(24)
        }
    }

    private func awardHeader(_ award: Award) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 14) {
                EmojiImage(award.emoji, size: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(twemoji: award.name, size: 26).font(.largeTitle.bold())
                    Text(award.goesTo).font(.title3).foregroundStyle(.secondary)
                }
            }
            if let winner = award.winner(in: [board]) {
                HStack(spacing: 10) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    if !winner.people.isEmpty {
                        PersonAvatar(entry: winner, size: 34)
                    }
                    Text(twemoji: winner.label + (winner.detail.map { " · \($0)" } ?? "") + " · " + format(winner.value), size: 17)
                }
                .font(.title2.weight(.semibold))
                .padding(.top, 4)
                if !topMentioners.isEmpty {
                    mentioners
                }
                ForEach(likedMessages) { message in
                    LikedMessageCard(message: message, rule: likeRule)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            } else {
                Text("No winner yet").font(.title2).foregroundStyle(.secondary)
            }
            Text("\(board.title): \(board.blurb)").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var mentioners: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pinged most by").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(topMentioners) { entry in
                    HStack(spacing: 8) {
                        AvatarCircle(userID: entry.people.first, name: entry.label, colorID: entry.id, size: 28)
                        Text(twemoji: entry.label).lineLimit(1)
                        Text(format(entry.value)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.leading, 3)
                    .padding(.trailing, 12)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: .capsule)
                }
            }
        }
        .padding(.top, 2)
    }

    private var chart: some View {
        Chart(charted, id: \.entry.id) { item in
            BarMark(
                x: .value("Value", item.entry.value),
                y: .value("Name", "\(item.rank). \(item.entry.label)"),
                height: .fixed(18)
            )
            .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4))
            .foregroundStyle(Color.accentColor)
            .annotation(position: .trailing, spacing: 6) {
                Text(format(item.entry.value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.3))
                AxisValueLabel().foregroundStyle(Color.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(preset: .extended, position: .leading) { _ in
                AxisValueLabel(horizontalSpacing: 8).font(.callout).foregroundStyle(Color.primary)
            }
        }
        .frame(height: CGFloat(charted.count) * 28 + 30)
    }

    private var rankedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Full ranking").font(.headline).padding(.bottom, 8)
            ForEach(ranked, id: \.entry.id) { item in
                row(rank: item.rank, item.entry)
            }
        }
    }

    /// The top messages of `messages`, highest first, up to the "Top" limit.
    private func singleMessageList(_ messages: Leaderboard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Top single messages").font(.headline)
            Text(messages.blurb).font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(Array(messages.entries.prefix(limit).enumerated()), id: \.element.id) { index, entry in
                row(rank: index + 1, entry)
            }
        }
    }

    /// Every one of a winner's matching messages, with where and when it was sent.
    private func matchList(_ group: WinnerMatches) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PersonAvatar(entry: group.winner, size: 24)
                Text(twemoji: "\(group.winner.label)’s matching messages")
                Text("\(group.matches.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.headline)
            .padding(.bottom, 8)
            ForEach(group.matches) { match in
                VStack(alignment: .leading, spacing: 3) {
                    if match.text.isEmpty {
                        Text("No text (an attachment or sticker)").italic().foregroundStyle(.secondary)
                    } else {
                        Text(twemoji: "“\(match.text)”").lineLimit(4).textSelection(.enabled)
                    }
                    HStack(spacing: 6) {
                        if nsfwChannels.contains(match.channelID) {
                            Text("🔞 not quoted on stage")
                        }
                        Text("\(match.channel) · \(match.date.formatted(date: .abbreviated, time: .shortened))")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 7)
                Divider()
            }
        }
    }

    private func row(rank: Int, _ entry: Leaderboard.Entry) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: entry.people.isEmpty ? .firstTextBaseline : .center) {
                Text("\(rank).")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
                if !entry.people.isEmpty {
                    PersonAvatar(entry: entry, size: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(twemoji: entry.label)
                    if let detail = entry.detail, !detail.isEmpty {
                        Text(twemoji: detail, size: 10).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Text(format(entry.value)).monospacedDigit()
            }
            .padding(.vertical, 6)
            Divider()
        }
    }

    private func format(_ value: Double) -> String {
        value == value.rounded() ? Int(value).formatted() : value.formatted(.number.precision(.fractionLength(1)))
    }
}

/// The avatar for a board row about people: the person's picture, or initials for a pair. Colored by the
/// person (not a message's ID) so they look the same everywhere.
struct PersonAvatar: View {
    let entry: Leaderboard.Entry
    let size: CGFloat

    var body: some View {
        let single = entry.people.count == 1 ? entry.people[0] : nil
        AvatarCircle(userID: single, name: entry.label, colorID: single ?? entry.id, size: size)
    }
}

#Preview {
    LeaderboardView(board: Leaderboard(
        id: "messages", title: "Messages sent", blurb: "Who talked the most (and the least).", category: .activity,
        entries: [
            .init(id: "1", label: "Alice", value: 4210),
            .init(id: "2", label: "Bob", value: 3120),
            .init(id: "3", label: "Carl", value: 1904),
            .init(id: "4", label: "Dana", value: 822),
            .init(id: "5", label: "Eli", value: 96),
            .init(id: "6", label: "Lurker Larry", value: 0),
        ]))
    .frame(width: 700, height: 700)
}

#Preview("Award") {
    LeaderboardView(
        board: Leaderboard(
            id: "messagesTenPlus", title: "Messages sent (10+ club)",
            blurb: "Message counts, leaving out people who barely posted. (min. 10 messages)", category: .activity,
            entries: [
                .init(id: "1", label: "Alice", value: 4210),
                .init(id: "2", label: "Bob", value: 3120),
                .init(id: "3", label: "Carl", value: 1904),
                .init(id: "4", label: "Dana", value: 96),
                .init(id: "5", label: "Quiet Quinn", value: 12),
            ]),
        award: Award.all.first { $0.id == "ghost" })
    .frame(width: 700, height: 700)
}

#Preview("Award with single messages") {
    LeaderboardView(
        board: Leaderboard(
            id: "averageLength", title: "Average message length",
            blurb: "Characters per message. (min. 50 messages)", category: .style,
            entries: [
                .init(id: "1", label: "Alice", value: 142.6),
                .init(id: "2", label: "Bob", value: 88.1),
                .init(id: "3", label: "Carl", value: 41.9),
            ]),
        award: Award.all.first { $0.id == "novelist" },
        singleMessages: Leaderboard(
            id: "longestMessages", title: "Longest messages",
            blurb: "The single longest messages, in characters.", category: .style,
            entries: [
                .init(id: "m1", label: "Alice", value: 1874,
                      detail: "Okay so hear me out. The reason the second movie is better than the first is that it actually commits to the bit"),
                .init(id: "m2", label: "Carl", value: 1210,
                      detail: "Long post incoming, sorry in advance. Here is everything I learned about sourdough this year, in order"),
                .init(id: "m3", label: "Alice", value: 996, detail: "Patch notes for the server rules, version 4"),
            ]))
    .frame(width: 700, height: 900)
}

#Preview("Message award with matches") {
    let start = Date(timeIntervalSince1970: 1_772_582_400)
    func match(_ id: String, _ text: String, _ channel: String, days: Double) -> AwardExamples.Example {
        AwardExamples.Example(messageID: id, people: ["alice"], text: text, channelID: channel, channel: "#" + channel,
                              date: start.addingTimeInterval(days * 86400 + 3600 * 15), reactions: 0)
    }
    return LeaderboardView(
        board: Leaderboard(
            id: "pangrams", title: "Accidental pangrams", blurb: "Messages that use every letter from A to Z.", category: .style,
            entries: [
                .init(id: "alice", label: "Alice", value: 4, people: ["alice"]),
                .init(id: "bob", label: "Bob", value: 1, people: ["bob"]),
            ]),
        award: Award.all.first { $0.id == "pangram" },
        matchingMessages: [.init(winner: .init(id: "alice", label: "Alice", value: 4, people: ["alice"]), matches: [
            match("1", "the quick brown fox jumps over the lazy dog lol", "general", days: 3),
            match("2", "ok so jake brought five dozen liquor jugs to game night and nobody questioned it, which honestly says a lot "
                  + "about this server and also why my wife keeps asking what exactly we do on thursdays", "game-night", days: 40),
            match("3", "sphinx of black quartz, judge my vow (it's from a font sample, don't @ me)", "nsfw-memes", days: 77),
            match("4", "pack my box with five dozen liquor jugs. why? no idea", "general", days: 190),
        ])],
        nsfwChannels: ["nsfw-memes"])
    .frame(width: 700, height: 900)
}

#Preview("Most Wanted") {
    LeaderboardView(
        board: Leaderboard(
            id: "mentionsReceived", title: "Got @'d", blurb: "Who gets pinged the most.", category: .activity,
            entries: [
                .init(id: "alice", label: "Alice", value: 212, people: ["alice"]),
                .init(id: "bob", label: "Bob", value: 140, people: ["bob"]),
                .init(id: "carl", label: "Carl", value: 77, people: ["carl"]),
            ]),
        award: Award.all.first { $0.id == "most_wanted" },
        topMentioners: [
            .init(id: "bob", label: "Bob", value: 48, people: ["bob"]),
            .init(id: "max", label: "Maximilian Fairweather", value: 31, people: ["max"]),
            .init(id: "carl", label: "Carl", value: 17, people: ["carl"]),
        ])
    .frame(width: 700, height: 700)
}
