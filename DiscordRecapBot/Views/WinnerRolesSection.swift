import SwiftUI

/// The host page's winner roles section: the per-server switch, the shared role, the permission check, and what
/// happened at each reveal.
struct WinnerRolesSection: View {
    var title = "Winner roles"
    let settings: WinnerRoleSettings
    let check: RecapModel.RoleCheck?
    let entries: [WinnerRoleGiver.Entry]
    let onChange: (WinnerRoleSettings) -> Void
    let onCheck: () -> Void

    var body: some View {
        Section {
            Toggle("Give winner roles", isOn: binding(\.givesRoles))
                .help("Each award has its own role, like “Certified Yapper of the Year”. The same role comes back every year and moves to the new winners at the reveal.")
            if settings.givesRoles {
                Toggle("Also give everyone who wins a shared role", isOn: binding(\.givesSharedRole))
                if settings.givesSharedRole {
                    TextField("Shared role name", text: binding(\.sharedRoleName), prompt: Text(WinnerRoleSettings.defaultSharedRoleName))
                }
                Toggle("Include 🔞 After Hours awards", isOn: binding(\.includesAfterHours))
                    .help("Roles show on everyone's profile across the whole server, so After Hours wins are left out unless you turn this on.")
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
            Text("Off by default. When on, each award's role moves to its winners the moment it's revealed on the live stage (ties and pairs all get it), and Run Again moves it again. Omitted people and bots never get one. After Hours awards are skipped by default because roles are visible server-wide.")
        }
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
    return Form {
        WinnerRolesSection(
            settings: settings,
            check: .problem(WinnerRoles.Problem.missingManageRoles(botRole: "RecapBot").explanation),
            entries: [
                .init(id: 0, text: "Gave Certified Yapper of the Year to Alice; took it from Bob", isProblem: false),
                .init(id: 1, text: "Couldn't give Weekend Warrior of the Year to Carl — the bot needs Manage Roles, and its role must sit above the award roles", isProblem: true),
            ],
            onChange: { _ in }, onCheck: {})
    }
    .formStyle(.grouped)
    .frame(width: 640, height: 560)
}
