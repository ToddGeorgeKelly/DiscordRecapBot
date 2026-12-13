import SwiftUI

/// Every accidental haiku found in the server, set out as three-line poems.
struct HaikuListView: View {
    let haikus: [Haiku.Found]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(twemoji: "🌸 Accidental Haikus", size: 26).font(.largeTitle.bold())
                    Text("Messages that happen to fall into 5-7-5 syllables. Syllables are counted by spelling, so a few may be off by one.")
                        .foregroundStyle(.secondary)
                }

                if haikus.isEmpty {
                    ContentUnavailableView("No haikus found", systemImage: "leaf",
                                           description: Text("Nobody wrote one by accident. Yet."))
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(haikus) { haiku in
                            card(haiku)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func card(_ haiku: Haiku.Found) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(haiku.lines.enumerated()), id: \.offset) { _, line in
                    Text(twemoji: line, size: 15).font(.title3).italic()
                }
            }
            HStack(spacing: 8) {
                AvatarCircle(userID: haiku.authorID, name: haiku.author, colorID: haiku.authorID, size: 24)
                Text(twemoji: "— \(haiku.author) · \(haiku.channel) · \(haiku.date.formatted(date: .abbreviated, time: .shortened))", size: 12)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}

#Preview {
    HaikuListView(haikus: [
        .init(messageID: "1", lines: ["An old silent pond,", "a frog jumps into the pond.", "Splash! Silence again"],
              author: "Alice", authorID: "a", channel: "#general", date: .now),
        .init(messageID: "2", lines: ["Haikus are easy.", "But often they don't make sense.", "Refrigerator."],
              author: "Bob", authorID: "b", channel: "#memes", date: .now.addingTimeInterval(-86400 * 40)),
    ])
    .frame(width: 700, height: 600)
}
