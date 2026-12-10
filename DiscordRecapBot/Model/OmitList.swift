import Foundation

/// People the host hides from a server's awards, stats, haikus, and show.
nonisolated enum OmitList {
    /// People to offer while the host types an @name. Only kicks in once the text has an "@";
    /// matches anywhere in the display name, ignoring case. Bots and already omitted people are skipped.
    static func suggestions(for text: String, users: [ArchivedUser], omitted: Set<String>, limit: Int = 8) -> [ArchivedUser] {
        guard let at = text.lastIndex(of: "@") else { return [] }
        let query = text[text.index(after: at)...].trimmingCharacters(in: .whitespaces)
        return users
            .filter { !$0.isBot && !omitted.contains($0.id) }
            .filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            .prefix(limit)
            .map { $0 }
    }
}
