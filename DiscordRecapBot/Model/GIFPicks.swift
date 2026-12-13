import Foundation

/// The host's picks among people's tied favorite GIFs (see `PersonalRecap.Favorites.tiedGIFs`), saved per server.
nonisolated extension ArchiveStore {
    private func gifPicksURL(guildID: String) -> URL {
        directory.appending(path: "\(guildID)-gif-picks.txt")
    }

    /// GIF key by user ID. One "userID<tab>gifKey" line per person; lines missing either half are skipped.
    func gifPicks(guildID: String) -> [String: String] {
        guard let text = try? String(contentsOf: gifPicksURL(guildID: guildID), encoding: .utf8) else { return [:] }
        var picks: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            picks[String(parts[0])] = String(parts[1])
        }
        return picks
    }

    /// No picks deletes the file.
    func saveGIFPicks(_ picks: [String: String], guildID: String) throws {
        let file = gifPicksURL(guildID: guildID)
        if picks.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try picks.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value)" }.joined(separator: "\n")
            .write(to: file, atomically: true, encoding: .utf8)
    }
}
