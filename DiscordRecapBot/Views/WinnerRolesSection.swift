import SwiftUI

/// The host page's winner roles section: the per-server switch, the shared role, the permission check, and what
/// happened at each reveal.
struct WinnerRolesSection: View {
    var title = "Winner roles"
    let settings: WinnerRoleSettings
    /// The server's awards (built-in as renamed, custom, and After Hours), for the role title editor.
    var awards: [Award] = Award.all + Award.afterHours
    let check: RecapModel.RoleCheck?
    let entries: [WinnerRoleGiver.Entry]
    let onChange: (WinnerRoleSettings) -> Void
    let onCheck: () -> Void
    /// Opens the role title list at first (for previews).
    var expandsTitles = false
    @State private var titlesOpen: Bool?

    var body: some View {
        Section {
            Toggle("Give winner roles", isOn: binding(\.givesRoles))
                .help("Each award has its own role with its own title, like “Mother Yapper” for Certified Yapper. The same role comes back every year and moves to the new winners at the reveal.")
            if settings.givesRoles {
                Toggle("Include 🔞 After Hours awards", isOn: binding(\.includesAfterHours))
                    .help("Roles show on everyone's profile across the whole server, so After Hours wins are left out unless you turn this on.")
                roleTitles
                Toggle("Also give every winner a shared role", isOn: binding(\.givesSharedRole))
                    .help("An extra role every winner gets on top of their award's own title, so all of tonight's winners can be listed together.")
                if settings.givesSharedRole {
                    TextField("Shared role name", text: binding(\.sharedRoleName), prompt: Text(WinnerRoleSettings.defaultSharedRoleName))
                    Text("An extra role every winner gets on top of their award's own role title.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                permissionRow
                ForEach(entries.suffix(6).reversed()) { entry in
                    Label(entry.text, systemImage: entry.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle")
                        .foregroundStyle(entry.isProblem ? .red : .secondary)
                        .font(.callout)
                }
            }
        } header: {
            Text(title)
        } footer: {
            Text("Off by default. When on, each award's role (named by its title) moves to its winners the moment it's revealed on the live stage (ties and pairs all get it), and Run Again moves it again. Omitted people and bots never get one. After Hours awards are skipped by default because roles are visible server-wide.")
        }
    }

    /// Which awards' titles to show: After Hours only when those roles are given.
    private var titledAwards: [Award] {
        let afterHoursIDs = Set(Award.afterHours.map(\.id))
        return awards.filter { settings.includesAfterHours || !afterHoursIDs.contains($0.id) }
    }

    /// Every award's Discord role title, editable. Blank uses the default shown in grey; renaming a role that already
    /// exists renames it on Discord at its next reveal.
    private var roleTitles: some View {
        DisclosureGroup(isExpanded: Binding(get: { titlesOpen ?? expandsTitles }, set: { titlesOpen = $0 })) {
            ForEach(titledAwards) { award in
                HStack(spacing: 8) {
                    Text(award.emoji).frame(width: 22)
                    Text(award.name)
                        .lineLimit(1)
                        .frame(width: 190, alignment: .leading)
                        .foregroundStyle(.secondary)
                    TextField("Role title for \(award.name)", text: titleBinding(award), prompt: Text(WinnerRoles.defaultTitle(for: award)))
                        .labelsHidden()
                }
            }
            Text("Blank uses the default. A role made in an earlier year is renamed to its new title at its next reveal. Discord allows up to 100 characters.")
                .font(.caption).foregroundStyle(.secondary)
        } label: {
            let edited = titledAwards.count { !(settings.roleTitles[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            LabeledContent("Role titles", value: edited == 0 ? "Defaults" : "\(edited) changed")
        }
    }

    private func titleBinding(_ award: Award) -> Binding<String> {
        Binding(get: { settings.roleTitles[award.id] ?? "" }, set: { value in
            var changed = settings
            changed.roleTitles[award.id] = value.isEmpty ? nil : value
            onChange(changed)
        })
    }

    @ViewBuilder private var permissionRow: some View {
        LabeledContent("Bot permissions") {
            HStack {
                switch check {
                case nil:
                    Text("Not checked yet").foregroundStyle(.secondary)
                case .checking?:
                    ProgressView().controlSize(.small)
                case .ready?:
                    Label("Ready: the bot can give these roles", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                case .problem?:
                    Label("Needs fixing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                case .failed?:
                    Label("Couldn't check", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Button("Check Again") { onCheck() }
                    .disabled(check == .checking)
            }
        }
        switch check {
        case .problem(let text)?:
            Text(text).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        case .failed(let text)?:
            Text(text).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<WinnerRoleSettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            var changed = settings
            changed[keyPath: keyPath] = value
            onChange(changed)
        })
    }
}

#Preview("Winner roles — needs permission") {
    var settings = WinnerRoleSettings()
    settings.givesRoles = true
    settings.givesSharedRole = true
    settings.roleTitles = ["killer": "Chat Assassin"]
    return Form {
        WinnerRolesSection(
            settings: settings,
            check: .problem(WinnerRoles.Problem.missingManageRoles(botRole: "RecapBot").explanation),
            entries: [
                .init(id: 0, text: "Renamed Certified Yapper of the Year to Mother Yapper", isProblem: false),
                .init(id: 2, text: "Gave Mother Yapper to Alice; took it from Bob", isProblem: false),
                .init(id: 1, text: "Couldn't give Weekend Raid Boss to Carl — the bot needs Manage Roles, and its role must sit above the award roles", isProblem: true),
            ],
            onChange: { _ in }, onCheck: {}, expandsTitles: true)
    }
    .formStyle(.grouped)
    .frame(width: 680, height: 1500)
}
