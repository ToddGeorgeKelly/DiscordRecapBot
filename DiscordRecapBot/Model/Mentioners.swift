import Foundation

/// Who @mentioned whom, for Most Wanted's "pinged most by". Counted like the Got @'d board: once per message,
/// never yourself; bots aren't counted as mentioners since they're never on the boards.
nonisolated struct Mentioners: Hashable, Sendable {
    /// Mentioned person → mentioner → messages.
    private var counts: [String: [String: Int]] = [:]
    private var names: [String: String] = [:]

    init() {}

    init(archive: ServerArchive) {
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }
        for message in archive.messages where isHuman(message.authorID) {
            for mentioned in Set(message.mentionedUserIDs) where isHuman(mentioned) && mentioned != message.authorID {
                counts[mentioned, default: [:]][message.authorID, default: 0] += 1
            }
        }
        names = archive.users.mapValues(\.displayName)
    }

    /// The people who mentioned this person most, most first; ties go by name, then ID. `hidden` people are left out.
    func top(for userID: String, hiding hidden: Set<String> = [], limit: Int = 3) -> [Leaderboard.Entry] {
        let entries = (counts[userID] ?? [:])
            .filter { !hidden.contains($0.key) }
            .map { id, count in
                Leaderboard.Entry(id: id, label: names[id] ?? "Unknown (\(id.suffix(4)))", value: Double(count), people: [id])
            }
            .sorted { first, second in
                if first.value != second.value { return first.value > second.value }
                let byName = first.label.localizedStandardCompare(second.label)
                return byName != .orderedSame ? byName == .orderedAscending : first.id < second.id
            }
        return Array(entries.prefix(limit))
    }
}
