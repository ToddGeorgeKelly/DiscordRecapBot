import Foundation
import os

/// Diagnostics for profile fetches and banner downloads (read with `log show --predicate 'subsystem == "DiscordRecapBot"'`).
nonisolated let profileLog = Logger(subsystem: "DiscordRecapBot", category: "profiles")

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
    /// With no member list (the scan couldn't list members without the Server Members intent), everyone seen.
    static func userIDs(in archive: ServerArchive) -> [String] {
        (archive.memberIDs ?? Set(archive.users.keys)).filter { archive.users[$0]?.isBot == false }.sorted()
    }

    /// What `fetch` reports as it goes, for the progress bar and so each banner shows as soon as it arrives.
    enum Event: Hashable, Sendable {
        /// Who it's about to fetch: those without a saved profile (everyone, with `refresh`).
        case started(userIDs: [String])
        /// One person done: their profile, or nil when it couldn't be fetched (retried next time).
        case fetched(userID: String, profile: UserProfile?)
    }

    /// Fetches everyone in `userIDs` without a saved profile (everyone, with `refresh`) and returns what was fetched,
    /// reporting each result to `onEvent` before asking for the next. A deleted account is saved as a bare profile so
    /// it isn't asked for again; other failures are skipped and retried next time. Stops early when cancelled.
    @concurrent func fetch(_ userIDs: [String], refresh: Bool = false,
                           onEvent: @Sendable (Event) async -> Void = { _ in }) async -> [String: UserProfile] {
        let pending = userIDs.filter { refresh || cache.profile(userID: $0) == nil }
        profileLog.notice("fetch: \(userIDs.count) people, \(pending.count) to fetch (refresh \(refresh)) into \(cache.directory.path, privacy: .public)")
        await onEvent(.started(userIDs: pending))
        var fetched: [String: UserProfile] = [:]
        for userID in pending {
            if Task.isCancelled { break }
            let profile: UserProfile
            do {
                profile = UserProfile(try await client.user(id: userID))
            } catch DiscordError.http(status: 404, _) {
                profile = UserProfile()
            } catch {
                profileLog.error("user \(userID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                await onEvent(.fetched(userID: userID, profile: nil))
                continue
            }
            do { try cache.save(profile, userID: userID) } catch {
                profileLog.error("user \(userID, privacy: .public) not saved: \(String(describing: error), privacy: .public)")
            }
            fetched[userID] = profile
            await onEvent(.fetched(userID: userID, profile: profile))
        }
        return fetched
    }
}
