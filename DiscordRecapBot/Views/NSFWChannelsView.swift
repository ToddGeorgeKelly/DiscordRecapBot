import SwiftUI

/// Pick which channels the 🔞 After Hours awards read from. Starts from Discord's age-restricted flags.
struct NSFWChannelsView: View {
    let channels: [ArchivedChannel]
    let selected: Set<String>
    /// Whether the host's picks are in use instead of Discord's flags.
    let isOverridden: Bool
    /// A new set of picks, or nil to go back to Discord's flags.
    let onChange: (Set<String>?) -> Void

    private var sortedChannels: [ArchivedChannel] {
        channels.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("NSFW channels")
                .font(.largeTitle.bold())
            Text("Only messages in these channels count for the After Hours awards. "
                 + (isOverridden ? "You've picked these by hand." : "Ticked automatically from Discord's age-restricted setting."))
                .foregroundStyle(.secondary)
            if isOverridden {
                Button("Use Discord's Age-Restricted Flags") { onChange(nil) }
            }

            List(sortedChannels) { channel in
                Toggle(isOn: Binding(
                    get: { selected.contains(channel.id) },
                    set: { on in onChange(on ? selected.union([channel.id]) : selected.subtracting([channel.id])) })) {
                    HStack {
                        Text("#\(channel.name)")
                        if channel.isNSFW {
                            Text("Age-restricted")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if channels.isEmpty {
                    ContentUnavailableView("No channels scanned", systemImage: "number")
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 600, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#Preview {
    @Previewable @State var override: Set<String>? = nil
    let channels = [
        ArchivedChannel(id: "1", name: "general", status: .complete),
        ArchivedChannel(id: "2", name: "spicy-memes", status: .complete, isNSFW: true),
        ArchivedChannel(id: "3", name: "after-dark", status: .complete, isNSFW: true),
        ArchivedChannel(id: "4", name: "gaming", status: .complete),
    ]
    let archive = ServerArchive(guildID: "g", guildName: "Preview", rangeStart: .now, rangeEnd: .now, channels: channels)
    NSFWChannelsView(channels: channels, selected: archive.nsfwChannelIDs(override: override),
                     isOverridden: override != nil) { override = $0 }
    .frame(width: 700, height: 500)
}
