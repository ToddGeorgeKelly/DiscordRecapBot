import SwiftUI

/// Pick chats to leave out of Server Mosts' Busiest chat, like a bot-commands or counting channel.
struct MostsChatsView: View {
    let channels: [ArchivedChannel]
    let excluded: Set<String>
    let onChange: (Set<String>) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Leave out chats")
                .font(.title.bold())
            Text("Ticked chats don't count for Busiest chat. Nothing is left out unless you tick it here.")
                .foregroundStyle(.secondary)

            List(MostsChatPicker.sorted(channels)) { channel in
                Toggle(isOn: Binding(
                    get: { excluded.contains(channel.id) },
                    set: { on in onChange(on ? excluded.union([channel.id]) : excluded.subtracting([channel.id])) })) {
                    HStack {
                        Text("#\(channel.name)")
                        Spacer()
                        Text(channel.messageCount == 1 ? "1 message" : "\(channel.messageCount.formatted()) messages")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if channels.isEmpty {
                    ContentUnavailableView("No channels scanned", systemImage: "number")
                }
            }

            HStack {
                if !excluded.isEmpty {
                    Button("Include All Chats") { onChange([]) }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 420, idealHeight: 520)
    }

    static let previewChannels = [
        ArchivedChannel(id: "1", name: "general", status: .complete, messageCount: 18_204),
        ArchivedChannel(id: "2", name: "memes", status: .complete, messageCount: 6_310),
        ArchivedChannel(id: "3", name: "gaming", status: .complete, messageCount: 4_982),
        ArchivedChannel(id: "4", name: "counting", status: .complete, messageCount: 22_017),
        ArchivedChannel(id: "5", name: "bot-commands", status: .complete, messageCount: 1_120),
    ]
}

#Preview {
    @Previewable @State var excluded: Set<String> = ["4"]
    MostsChatsView(channels: MostsChatsView.previewChannels, excluded: excluded) { excluded = $0 }
}
