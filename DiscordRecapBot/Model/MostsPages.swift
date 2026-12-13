import Foundation

/// One Server Mosts card: the top pick shown big, and the next few runners-up.
nonisolated struct MostsCard: Hashable, Sendable {
    static let runnerUpCount = 4

    /// The stat the board is for; nil for boards that aren't one of the main stats (like the typed/reaction halves).
    var stat: ServerMosts.Stat?
    var title: String
    var blurb: String
    var top: Leaderboard.Entry
    var runnersUp: [Leaderboard.Entry]

    /// Nil when the board has no entries.
    init?(board: Leaderboard, runnersUp: Int = MostsCard.runnerUpCount) {
        guard let top = board.entries.first else { return nil }
        stat = ServerMosts.Stat(rawValue: board.id)
        title = board.title
        blurb = board.blurb
        self.top = top
        self.runnersUp = Array(board.entries.dropFirst().prefix(runnersUp))
    }

    /// "st", "nd", "rd", or "th" after a rank.
    static func ordinalSuffix(_ rank: Int) -> String {
        if (11...13).contains(rank % 100) { return "th" }
        return switch rank % 10 {
        case 1: "st"
        case 2: "nd"
        case 3: "rd"
        default: "th"
        }
    }
}

nonisolated extension ServerMosts.Stat {
    /// The stat's emoji on its show tile.
    var emoji: String {
        switch self {
        case .mostUsedEmoji: "😀"
        case .popularGames: "🎮"
        case .pingedGames: "📣"
        case .busiestChats: "💬"
        case .busiestDay: "📅"
        case .busiestMonth: "🗓️"
        case .topSites: "🔗"
        case .topGIFs: "🎞️"
        case .topWords: "📝"
        }
    }

    /// A value with this stat's unit, e.g. "1 member" or "1,204 messages".
    func valueLabel(_ value: Double) -> String {
        let (one, many) = switch self {
        case .mostUsedEmoji: ("use", "uses")
        case .popularGames: ("member", "members")
        case .pingedGames: ("ping", "pings")
        case .busiestChats, .busiestDay, .busiestMonth: ("message", "messages")
        case .topSites: ("link", "links")
        case .topGIFs: ("post", "posts")
        case .topWords: ("time", "times")
        }
        let count = Int(value.rounded())
        return "\(count.formatted()) \(count == 1 ? one : many)"
    }
}

/// Why the game cards can't show yet.
nonisolated enum GamesNotice: Hashable, Sendable {
    /// The archive was scanned before roles were recorded.
    case refreshRoles
    /// Roles are known but none is marked as a game.
    case pickGameRoles

    /// Nil when game roles are picked.
    init?(roles: [ArchivedRole]?, gameRoleIDs: Set<String>) {
        if roles == nil {
            self = .refreshRoles
        } else if gameRoleIDs.isEmpty {
            self = .pickGameRoles
        } else {
            return nil
        }
    }
}

/// A role's color as 0–1 channels.
nonisolated struct RoleColor: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
}

nonisolated extension ArchivedRole {
    /// Nil for Discord's "no color" (0).
    var rgb: RoleColor? {
        guard color != 0 else { return nil }
        return RoleColor(red: Double((color >> 16) & 0xFF) / 255, green: Double((color >> 8) & 0xFF) / 255,
                         blue: Double(color & 0xFF) / 255)
    }
}

/// One row on the Game roles page.
nonisolated struct GameRoleRow: Identifiable, Hashable, Sendable {
    var role: ArchivedRole
    /// Current human members holding the role; nil when the archive has no member roles.
    var memberCount: Int?

    var id: String { role.id }

    /// Every server role, highest position first (ties by name), with how many people hold it.
    /// Counts like Most popular game: bots and people who left don't count.
    static func rows(in archive: ServerArchive) -> [GameRoleRow] {
        guard let roles = archive.roles else { return [] }
        var holders: [String: Int]?
        if let memberRoleIDs = archive.memberRoleIDs {
            var counts: [String: Int] = [:]
            for (userID, roleIDs) in memberRoleIDs
            where archive.users[userID]?.isBot != true && archive.memberIDs?.contains(userID) != false {
                for roleID in Set(roleIDs) { counts[roleID, default: 0] += 1 }
            }
            holders = counts
        }
        return roles.sorted { one, other in
            if one.position != other.position { return one.position > other.position }
            return one.name.localizedStandardCompare(other.name) == .orderedAscending
        }.map { role in GameRoleRow(role: role, memberCount: holders.map { $0[role.id, default: 0] }) }
    }
}

/// A custom server emoji from a Most-used emoji entry, whose ID is `name:id`.
nonisolated struct CustomEmoji: Hashable, Sendable {
    var name: String
    var id: String

    var imageURL: URL {
        URL(string: "https://cdn.discordapp.com/emojis/\(id).png") ?? URL(filePath: "/")
    }

    /// The emoji's still image, for `AvatarCache` to keep on disk so posted slides can draw it.
    var cdnImage: CDNImage {
        CDNImage(url: URL(string: "https://cdn.discordapp.com/emojis/\(id).png?size=128") ?? URL(filePath: "/"),
                 fileName: "emoji-\(id).png", isAnimated: false)
    }

    /// Nil for Unicode emoji.
    init?(entryID: String) {
        guard let separator = entryID.lastIndex(of: ":") else { return nil }
        let name = String(entryID[..<separator])
        let id = String(entryID[entryID.index(after: separator)...])
        guard !name.isEmpty, !id.isEmpty, id.allSatisfy(\.isASCII), id.allSatisfy(\.isNumber) else { return nil }
        self.name = name
        self.id = id
    }
}

/// The list behind "Leave out chats…".
nonisolated enum MostsChatPicker {
    /// Busiest channels first, then by name.
    static func sorted(_ channels: [ArchivedChannel]) -> [ArchivedChannel] {
        channels.sorted { one, other in
            if one.messageCount != other.messageCount { return one.messageCount > other.messageCount }
            return one.name.localizedStandardCompare(other.name) == .orderedAscending
        }
    }
}
