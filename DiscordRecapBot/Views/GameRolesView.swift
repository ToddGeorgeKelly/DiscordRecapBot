import SwiftUI

/// Pick which server roles are games, for Server Mosts' Most popular and Most-pinged game.
struct GameRolesView: View {
    let rows: [GameRoleRow]
    /// Whether the archive has roles at all (archives scanned before roles were recorded don't).
    let hasRoles: Bool
    let selected: Set<String>
    let isRefreshing: Bool
    let onRefresh: () -> Void
    let onChange: (Set<String>) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Game roles")
                .font(.largeTitle.bold())
            Text("Tick the roles that stand for a game, like Minecraft or Valorant. Server Mosts ranks them by who holds them and how often they're pinged.")
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Refresh Roles", systemImage: "arrow.clockwise", action: onRefresh)
                    .disabled(isRefreshing)
                if isRefreshing {
                    ProgressView().controlSize(.small)
                    Text("Reading roles from Discord…").foregroundStyle(.secondary)
                } else {
                    Text("Re-reads roles and who holds them, without rescanning messages.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            List(rows) { row in
                Toggle(isOn: Binding(
                    get: { selected.contains(row.id) },
                    set: { on in onChange(on ? selected.union([row.id]) : selected.subtracting([row.id])) })) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(row.role.rgb.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? Color.secondary.opacity(0.4))
                            .frame(width: 10, height: 10)
                        Text(row.role.name)
                        Spacer()
                        if let count = row.memberCount {
                            Text(count == 1 ? "1 member" : "\(count.formatted()) members")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView(hasRoles ? "No roles" : "Roles not read yet", systemImage: "person.2.badge.gearshape",
                                           description: Text(hasRoles ? "This server has no roles to pick."
                                                             : "This scan was saved before roles were recorded. Refresh roles to read them."))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 600, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#Preview {
    @Previewable @State var selected: Set<String> = ["mc", "val"]
    var archive = ServerArchive(guildID: "g", guildName: "Preview", rangeStart: .now, rangeEnd: .now)
    archive.roles = [
        ArchivedRole(id: "mod", name: "Moderator", color: 0xF1C40F, position: 9),
        ArchivedRole(id: "mc", name: "Minecraft", color: 0x2ECC71, position: 5),
        ArchivedRole(id: "val", name: "Valorant", color: 0xE74C3C, position: 4),
        ArchivedRole(id: "among", name: "Among Us", color: 0, position: 3),
        ArchivedRole(id: "he", name: "he/him", color: 0, position: 1),
    ]
    archive.memberRoleIDs = ["a": ["mc", "val", "mod"], "b": ["mc"], "c": ["mc", "among"], "d": ["he"]]
    return GameRolesView(rows: GameRoleRow.rows(in: archive), hasRoles: true, selected: selected,
                         isRefreshing: false, onRefresh: {}) { selected = $0 }
        .frame(width: 700, height: 500)
}

#Preview("No roles yet") {
    GameRolesView(rows: [], hasRoles: false, selected: [], isRefreshing: true, onRefresh: {}) { _ in }
        .frame(width: 700, height: 400)
}
