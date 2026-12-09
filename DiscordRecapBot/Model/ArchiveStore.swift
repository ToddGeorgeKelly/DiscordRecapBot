import Foundation

/// Saves one JSON archive per server in the app's Application Support folder.
nonisolated struct ArchiveStore: Sendable {
    let directory: URL

    static let standard = ArchiveStore(directory: URL.applicationSupportDirectory.appending(path: "Archives"))

    func url(guildID: String) -> URL {
        directory.appending(path: "\(guildID).json")
    }

    func save(_ archive: ServerArchive) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(archive).write(to: url(guildID: archive.guildID), options: .atomic)
    }

    func load(guildID: String) throws -> ServerArchive? {
        let file = url(guildID: guildID)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ServerArchive.self, from: Data(contentsOf: file))
    }

    func delete(guildID: String) throws {
        let file = url(guildID: guildID)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
