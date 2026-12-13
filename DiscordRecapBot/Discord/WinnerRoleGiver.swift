import Foundation
import Observation

/// Hands out winner roles on Discord as awards are revealed on the live stage, one reveal at a time in order.
/// It never holds up the show: the work runs in the background, and a failed call is logged for the host page and
/// skipped. The server's roles and who holds them are read once, then tracked as the bot changes them.
@Observable
final class WinnerRoleGiver {
    /// A line for the host page.
    struct Entry: Identifiable, Equatable {
        let id: Int
        var text: String
        var isProblem: Bool
    }

    /// What happened, oldest first. Only the latest few are kept.
    private(set) var entries: [Entry] = []
    var problems: [Entry] { entries.filter(\.isProblem) }
    /// Whether reveals are still being worked through.
    var isWorking: Bool { task != nil }

    private let guildID: String
    private let client: DiscordClient
    private let settings: () -> WinnerRoleSettings
    private let save: (WinnerRoleSettings) -> Void
    private let name: (String) -> String
    private var pending: [WinnerRoles.Reveal] = []
    private var task: Task<Void, Never>?
    private var nextEntryID = 0
    /// The server's roles, read on the first reveal. Nil until then (or while it can't be read).
    private var roles: [DiscordRole]?
    /// Member ID → role IDs, read with the roles. Empty when the member list couldn't be read: roles are then only given.
    private var holdings: [String: Set<String>] = [:]
    private static let keptEntries = 30

    /// `settings` is read at each reveal, so the host's latest switches apply; `save` stores role IDs the giver finds or
    /// makes. `name` turns a user ID into a display name for the log.
    init(guildID: String, client: DiscordClient, settings: @escaping () -> WinnerRoleSettings,
         save: @escaping (WinnerRoleSettings) -> Void, name: @escaping (String) -> String) {
        self.guildID = guildID
        self.client = client
        self.settings = settings
        self.save = save
        self.name = name
    }

    /// Queues the roles for awards just revealed. Does nothing while the host's switch is off.
    func give(_ reveals: [WinnerRoles.Reveal]) {
        guard settings().givesRoles, !reveals.isEmpty else { return }
        pending += reveals
        guard task == nil else { return }
        task = Task { await run() }
    }

    /// Waits until every queued reveal has been worked through.
    func drain() async {
        while let task { await task.value }
    }

    private func run() async {
        defer { task = nil }
        while !pending.isEmpty, !Task.isCancelled {
            await handle(pending.removeFirst())
        }
    }

    private func handle(_ reveal: WinnerRoles.Reveal) async {
        var settings = settings()
        guard settings.givesRoles else { return }
        let roleName = settings.roleTitle(for: reveal.award)
        guard let roles = await loadRoles() else { return }

        guard let roleID = await role(named: roleName, storedID: settings.roleIDs[reveal.award.id], in: roles) else { return }
        settings.roleIDs[reveal.award.id] = roleID
        var sharedRoleID: String?
        if settings.givesSharedRole {
            let sharedName = settings.trimmedSharedRoleName
            sharedRoleID = await role(named: sharedName, storedID: settings.sharedRoleID, in: self.roles ?? roles)
            if let sharedRoleID { settings.sharedRoleID = sharedRoleID }
        }
        if settings != self.settings() {
            var latest = self.settings()
            latest.roleIDs[reveal.award.id] = roleID
            if let sharedRoleID { latest.sharedRoleID = sharedRoleID }
            save(latest)
        }

        let changes = WinnerRoles.plan(roleID: roleID, winners: reveal.winners, holdings: holdings,
                                       awardRoleIDs: Set(settings.roleIDs.values), sharedRoleID: sharedRoleID)
        var given: [String] = []
        var taken: [String] = []
        for change in changes {
            let roleLabel = change.roleID == roleID ? roleName : settings.trimmedSharedRoleName
            do {
                if change.adds {
                    try await client.addRole(guildID: guildID, userID: change.userID, roleID: change.roleID)
                    holdings[change.userID, default: []].insert(change.roleID)
                    if change.roleID == roleID { given.append(name(change.userID)) }
                } else {
                    try await client.removeRole(guildID: guildID, userID: change.userID, roleID: change.roleID)
                    holdings[change.userID]?.remove(change.roleID)
                    if change.roleID == roleID { taken.append(name(change.userID)) }
                }
            } catch {
                let verb = change.adds ? "give" : "take back"
                log("Couldn't \(verb) \(roleLabel) \(change.adds ? "to" : "from") \(name(change.userID)) — \(Self.problem(error))",
                    isProblem: true)
            }
        }
        if !given.isEmpty || !taken.isEmpty {
            var text = given.isEmpty ? roleName : "Gave \(roleName) to \(given.joined(separator: ", "))"
            if !taken.isEmpty { text += given.isEmpty ? ": took it from \(taken.joined(separator: ", "))" : "; took it from \(taken.joined(separator: ", "))" }
            log(text, isProblem: false)
        } else if changes.isEmpty {
            log("\(roleName): the winners already have it", isProblem: false)
        }
    }

    /// The server's roles and who holds them, read once. Nil (logged) when the roles can't be read; that reveal is skipped.
    private func loadRoles() async -> [DiscordRole]? {
        if let roles { return roles }
        do {
            let roles = try await client.roles(guildID: guildID)
            self.roles = roles
            do {
                let members = try await client.members(guildID: guildID)
                holdings = Dictionary(members.map { ($0.user.id, Set($0.roles ?? [])) }, uniquingKeysWith: { first, _ in first })
            } catch {
                log("Couldn't list the members, so old winners keep their roles — \(Self.problem(error))", isProblem: true)
            }
            return roles
        } catch {
            log("Couldn't read the server's roles, so this award's role was skipped — \(Self.problem(error))", isProblem: true)
            return nil
        }
    }

    /// The role to use: the saved one, one with the same name, or a new one. Nil (logged) when it can't be made.
    private func role(named roleName: String, storedID: String?, in roles: [DiscordRole]) async -> String? {
        switch WinnerRoles.resolve(name: roleName, storedID: storedID, in: roles) {
        case .existing(let id):
            return id
        case .rename(let id, let roleName):
            let oldName = roles.first { $0.id == id }?.name ?? "the old role"
            do {
                let renamed = try await client.renameRole(guildID: guildID, roleID: id, name: roleName)
                self.roles = (self.roles ?? roles).map { $0.id == id ? renamed : $0 }
                log("Renamed \(oldName) to \(roleName)", isProblem: false)
            } catch {
                log("Couldn't rename \(oldName) to \(roleName), so it was given under its old name — \(Self.problem(error))",
                    isProblem: true)
            }
            return id
        case .create(let roleName):
            do {
                let role = try await client.createRole(guildID: guildID, name: roleName)
                self.roles = (self.roles ?? roles) + [role]
                log("Made the \(roleName) role", isProblem: false)
                return role.id
            } catch {
                log("Couldn't make the \(roleName) role — \(Self.problem(error))", isProblem: true)
                return nil
            }
        }
    }

    private func log(_ text: String, isProblem: Bool) {
        entries.append(Entry(id: nextEntryID, text: text, isProblem: isProblem))
        nextEntryID += 1
        if entries.count > Self.keptEntries { entries.removeFirst(entries.count - Self.keptEntries) }
    }

    /// Why a role call failed, in a phrase.
    static func problem(_ error: Error) -> String {
        switch error {
        case DiscordError.http(403, _): "the bot needs Manage Roles, and its role must sit above the award roles"
        case DiscordError.http(404, _): "Discord can't find that person or role (they may have left)"
        case DiscordError.http(401, _): "Discord rejected the bot token — check it on the scan page"
        case DiscordError.http(500..<600, _): "Discord had a hiccup"
        case is URLError: "can't reach Discord"
        default: error.localizedDescription
        }
    }

    // MARK: Checking permissions

    /// Whether the bot can give these awards' roles: it needs Manage Roles, and its highest role above every award role
    /// that already exists (and the shared role, when it's on). Nil when it's all set.
    nonisolated static func check(guildID: String, client: DiscordClient, settings: WinnerRoleSettings,
                                  awards: [Award]) async throws -> WinnerRoles.Problem? {
        let bot = try await client.currentUser()
        let member = try await client.member(guildID: guildID, userID: bot.id)
        let roles = try await client.roles(guildID: guildID)
        var targets: Set<String> = []
        for award in awards {
            if let id = WinnerRoles.resolve(name: settings.roleTitle(for: award), storedID: settings.roleIDs[award.id], in: roles).roleID {
                targets.insert(id)
            }
        }
        if settings.givesSharedRole,
           let id = WinnerRoles.resolve(name: settings.trimmedSharedRoleName, storedID: settings.sharedRoleID, in: roles).roleID {
            targets.insert(id)
        }
        return WinnerRoles.problem(guildID: guildID, botRoleIDs: member.roles ?? [], roles: roles, targetRoleIDs: targets)
    }
}
