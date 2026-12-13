import Foundation

/// Fetched profiles (banner and profile color) kept on disk next to the archives, one small file per person,
/// so they're fetched once rather than on every scan.
nonisolated struct ProfileCache: Sendable {
    let directory: URL

    static let standard = ProfileCache(directory: ArchiveStore.standard.directory.appending(path: "Profiles"))

    struct UnsafeUserID: Error {}

    /// Nil for an ID that isn't plain digits and letters, so it can't escape the folder.
    private func fileURL(userID: String) -> URL? {
        guard !userID.isEmpty, userID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return directory.appending(path: "\(userID).json")
    }

    func profile(userID: String) -> UserProfile? {
        guard let file = fileURL(userID: userID), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(UserProfile.self, from: data)
    }

    func save(_ profile: UserProfile, userID: String) throws {
        guard let file = fileURL(userID: userID) else { throw UnsafeUserID() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(profile).write(to: file, options: .atomic)
    }

    /// Every saved profile by user ID.
    func all() -> [String: UserProfile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var profiles: [String: UserProfile] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let profile = try? JSONDecoder().decode(UserProfile.self, from: data)
            else { continue }
            profiles[file.deletingPathExtension().lastPathComponent] = profile
        }
        return profiles
    }
}

/// Fetches people's profiles (`GET /users/{id}`) one at a time, so the client's rate-limit waits keep it polite,
/// and saves each as it arrives.
nonisolated struct ProfileFetcher: Sendable {
    let cache: ProfileCache
    let client: DiscordClient

    /// Whose profiles a server needs: its current members (as of the last member list), not bots, in ID order.
    static func userIDs(in archive: ServerArchive) -> [String] {
        (archive.memberIDs ?? []).filter { archive.users[$0]?.isBot == false }.sorted()
    }

    /// Fetches everyone in `userIDs` without a saved profile (everyone, with `refresh`) and returns what was fetched.
    /// A deleted account is saved as a bare profile so it isn't asked for again; other failures are skipped and
    /// retried next time. Stops early when cancelled.
    @concurrent func fetch(_ userIDs: [String], refresh: Bool = false) async -> [String: UserProfile] {
        var fetched: [String: UserProfile] = [:]
        for userID in userIDs where refresh || cache.profile(userID: userID) == nil {
            if Task.isCancelled { break }
            let profile: UserProfile
            do {
                profile = UserProfile(try await client.user(id: userID))
            } catch DiscordError.http(status: 404, _) {
                profile = UserProfile()
            } catch {
                continue
            }
            try? cache.save(profile, userID: userID)
            fetched[userID] = profile
        }
        return fetched
    }
}
