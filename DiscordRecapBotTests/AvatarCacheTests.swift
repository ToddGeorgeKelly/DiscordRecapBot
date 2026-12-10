import Foundation
import Testing
@testable import DiscordRecapBot

/// Avatar URLs on Discord's CDN and the on-disk cache the stage draws from.
struct AvatarCacheTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])

    func user(avatar: String? = nil, guildAvatar: String? = nil) -> ArchivedUser {
        ArchivedUser(id: "42", displayName: "Alice", isBot: false, avatarHash: avatar, guildAvatarHash: guildAvatar)
    }

    @Test func buildsUserAndServerAvatarURLsPreferringTheServerOne() {
        #expect(AvatarCache.url(for: user(avatar: "abc"), guildID: "g1")?.absoluteString
                == "https://cdn.discordapp.com/avatars/42/abc.png?size=256")
        #expect(AvatarCache.url(for: user(avatar: "abc", guildAvatar: "def"), guildID: "g1")?.absoluteString
                == "https://cdn.discordapp.com/guilds/g1/users/42/avatars/def.png?size=256")
        #expect(AvatarCache.url(for: user(), guildID: "g1") == nil)
    }

    @Test func cachesEachAvatarUnderItsUserAndHash() {
        let cache = AvatarCache(directory: directory)
        #expect(cache.fileURL(for: user(avatar: "abc")) == directory.appending(path: "42-abc.png"))
        #expect(cache.fileURL(for: user(avatar: "abc", guildAvatar: "a_def")) == directory.appending(path: "42-a_def.png"))
        #expect(cache.fileURL(for: user()) == nil)
        #expect(cache.fileURL(for: user(avatar: "../../etc")) == nil)
        #expect(AvatarCache.url(for: user(avatar: "../x"), guildID: "g1") == nil)
    }

    @Test func downloadsOnceWithoutTheBotTokenThenReadsFromDisk() async throws {
        let transport = FakeTransport { [png] _, _ in .init(raw: png) }
        let cache = AvatarCache(directory: directory, transport: transport)

        let first = await cache.imageData(for: user(avatar: "abc"), guildID: "g1")
        let second = await cache.imageData(for: user(avatar: "abc"), guildID: "g1")

        #expect(first == png)
        #expect(second == png)
        #expect(transport.requests.count == 1)
        #expect(transport.requests.first?.url?.absoluteString == "https://cdn.discordapp.com/avatars/42/abc.png?size=256")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(try Data(contentsOf: directory.appending(path: "42-abc.png")) == png)
    }

    @Test func failedDownloadsAndMissingHashesGiveNoImage() async {
        let transport = FakeTransport { _, _ in .init(status: 404, body: ["message": "Not Found"]) }
        let cache = AvatarCache(directory: directory, transport: transport)

        #expect(await cache.imageData(for: user(avatar: "gone"), guildID: "g1") == nil)
        #expect(await cache.imageData(for: user(), guildID: "g1") == nil)
        #expect(transport.requests.count == 1)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "42-gone.png").path))
    }
}
