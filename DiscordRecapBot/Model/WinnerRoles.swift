import Foundation

/// A server's winner role settings, and the role IDs the bot made or found, so each year reuses them. Saved per server.
nonisolated struct WinnerRoleSettings: Codable, Equatable, Sendable {
    /// Give each award's winners its role at the reveal. Off by default: nothing touches Discord roles until the host says so.
    var givesRoles = false
    /// Also give everyone who wins a revealed award one shared role.
    var givesSharedRole = false
    var sharedRoleName = WinnerRoleSettings.defaultSharedRoleName
    /// After Hours roles would show NSFW wins server-wide, so they're skipped unless the host turns this on.
    var includesAfterHours = false
    /// Award ID → the Discord role ID used for it.
    var roleIDs: [String: String] = [:]
    var sharedRoleID: String?

    static let defaultSharedRoleName = "Award Winner"

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        givesRoles = try container.decodeIfPresent(Bool.self, forKey: .givesRoles) ?? false
        givesSharedRole = try container.decodeIfPresent(Bool.self, forKey: .givesSharedRole) ?? false
        sharedRoleName = try container.decodeIfPresent(String.self, forKey: .sharedRoleName) ?? Self.defaultSharedRoleName
        includesAfterHours = try container.decodeIfPresent(Bool.self, forKey: .includesAfterHours) ?? false
        roleIDs = try container.decodeIfPresent([String: String].self, forKey: .roleIDs) ?? [:]
        sharedRoleID = try container.decodeIfPresent(String.self, forKey: .sharedRoleID)
    }

    /// The shared role's name, trimmed; the default when blank.
    var trimmedSharedRoleName: String {
        let name = sharedRoleName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Self.defaultSharedRoleName : name
    }
}

/// Planning the winner roles: which role an award uses, who gains or loses it at a reveal, and whether the bot can do it.
nonisolated enum WinnerRoles {

    /// "Certified Yapper of the Year". No year, so the same role comes back every year. Names already ending in
    /// "of the Year" (like Server Couple of the Year) aren't doubled.
    static func roleName(for award: Award) -> String {
        let name = award.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix("of the year") { return name }
        return "\(name) of the Year"
    }

    enum Resolution: Equatable, Sendable {
        case existing(String)
        case create(String)
    }

    /// The saved role if it still exists, else a role with the same name (any case), else a new one.
    /// Bot and integration roles can't be given, so they never match.
    static func resolve(name: String, storedID: String?, in roles: [DiscordRole]) -> Resolution {
        let givable = roles.filter { !$0.managed }
        if let storedID, givable.contains(where: { $0.id == storedID }) { return .existing(storedID) }
        let wanted = name.lowercased()
        if let match = givable.filter({ $0.name.lowercased() == wanted }).min(by: { $0.position < $1.position }) {
            return .existing(match.id)
        }
        return .create(name)
    }

    /// One role given to or taken from one person.
    struct Change: Hashable, Sendable {
        var userID: String
        var roleID: String
        var adds: Bool
    }

    /// Moves an award's role to its winners: everyone else holding it loses it. With a shared role, winners without it
    /// get it, and anyone who just lost this award's role loses the shared one too unless they still hold another
    /// award role. `holdings` is each member's role IDs; `awardRoleIDs` is every award's role.
    static func plan(roleID: String, winners: Set<String>, holdings: [String: Set<String>], awardRoleIDs: Set<String>,
                     sharedRoleID: String?) -> [Change] {
        let holders = Set(holdings.filter { $0.value.contains(roleID) }.keys)
        let gaining = winners.subtracting(holders).sorted()
        let losing = holders.subtracting(winners).sorted()
        var changes = gaining.map { Change(userID: $0, roleID: roleID, adds: true) }
            + losing.map { Change(userID: $0, roleID: roleID, adds: false) }
        guard let sharedRoleID else { return changes }
        let otherAwardRoles = awardRoleIDs.subtracting([roleID])
        for winner in winners.sorted() where holdings[winner]?.contains(sharedRoleID) != true {
            changes.append(Change(userID: winner, roleID: sharedRoleID, adds: true))
        }
        for loser in losing {
            let held = holdings[loser] ?? []
            if held.contains(sharedRoleID), held.isDisjoint(with: otherAwardRoles) {
                changes.append(Change(userID: loser, roleID: sharedRoleID, adds: false))
            }
        }
        return changes
    }

    /// An award just revealed on the live stage, and who gets its role.
    struct Reveal: Equatable, Sendable {
        var award: Award
        var winners: Set<String>
    }

    /// The awards a change to the live show revealed, with their role winners. Nothing when the switch is off.
    /// Server Mosts tiles have no people, and After Hours awards are skipped unless the host includes them.
    static func reveals(from before: ShowSession, to after: ShowSession, settings: WinnerRoleSettings) -> [Reveal] {
        guard settings.givesRoles else { return [] }
        return after.show.tiles.flatMap(\.tiles).compactMap { tile in
            guard tile.state == .revealed, !tile.isMosts, before.show.tile(tile.id)?.state != .revealed,
                  settings.includesAfterHours || tile.award.column != .afterHours else { return nil }
            let winners = after.show.roleWinners(of: tile)
            return winners.isEmpty ? nil : Reveal(award: tile.award, winners: winners)
        }
    }

    // MARK: Permissions

    /// Why the bot can't hand out the roles.
    enum Problem: Equatable, Sendable {
        case missingManageRoles(botRole: String)
        /// The award roles at or above the bot's highest role.
        case botRoleTooLow(botRole: String, above: [String])

        var explanation: String {
            switch self {
            case .missingManageRoles(let botRole):
                "The bot needs the Manage Roles permission to give winner roles. In Discord, open Server Settings → Roles, "
                    + "pick \(botRole), and turn on Manage Roles. Then drag \(botRole) above the award roles."
            case .botRoleTooLow(let botRole, let above):
                "Discord only lets the bot give roles below its own highest role, and \(botRole) is below "
                    + "\(above.joined(separator: ", ")). In Server Settings → Roles, drag \(botRole) above the award roles."
            }
        }
    }

    static let manageRolesBit: UInt64 = 1 << 28
    static let administratorBit: UInt64 = 1 << 3

    /// Checks that the bot has Manage Roles (from any of its roles, @everyone, or Administrator) and that its highest
    /// role sits above every existing award role in `targetRoleIDs`. Nil when it's all set.
    static func problem(guildID: String, botRoleIDs: [String], roles: [DiscordRole], targetRoleIDs: Set<String>) -> Problem? {
        let botRoles = roles.filter { botRoleIDs.contains($0.id) }
        let top = botRoles.max { $0.position < $1.position }
        let botRole = top?.name ?? "the bot's role"
        let everyone = roles.first { $0.id == guildID }
        let permissions = (botRoles + [everyone].compactMap { $0 })
            .reduce(UInt64(0)) { $0 | (UInt64($1.permissions ?? "0") ?? 0) }
        if permissions & (manageRolesBit | administratorBit) == 0 { return .missingManageRoles(botRole: botRole) }
        let topPosition = top?.position ?? 0
        let above = roles.filter { targetRoleIDs.contains($0.id) && $0.position >= topPosition }
            .sorted { $0.position > $1.position }
            .map(\.name)
        return above.isEmpty ? nil : .botRoleTooLow(botRole: botRole, above: above)
    }
}
