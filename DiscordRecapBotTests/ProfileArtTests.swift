import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DiscordRecapBot

/// Profile banners, accent colors, and avatar decorations ("frames"): decoding them, where Discord serves them,
/// and the on-disk caches they're drawn from.
struct ProfileArtTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// Trimmed from a real `GET /users/{id}` reply.
    static let userJSON = """
    {"id":"232557042122883082","username":"gaymenight","avatar":"ce8d7ca75ea11710ed3132fd3e61093b","discriminator":"0",
     "public_flags":0,"flags":0,"banner":"32c2b4d75169d811c00520f76faa3897","accent_color":8789952,"global_name":".TK.",
     "avatar_decoration_data":{"asset":"a_349e431d5f4befc7d5010364eefd8107","sku_id":"1545192700209528912","expires_at":null},
     "collectibles":null,"banner_color":"#861fc0","clan":null,"primary_guild":null}
    """

    /// A guild member from the member list, without a server banner or decoration of their own.
    static func memberJSON(memberExtras: String = "") -> String {
        """
        {"avatar":null,"nick":null,"roles":["1434340702325571584"],"joined_at":"2023-02-19T06:37:13.174000+00:00",
         \(memberExtras)"user":\(userJSON),"mute":false,"deaf":false}
        """
    }

    // MARK: Decoding

    @Test func decodesBannerAccentColorAndDecorationFromAUser() throws {
        let user = try JSONDecoder.discord.decode(DiscordUser.self, from: Data(Self.userJSON.utf8))
        #expect(user.banner == "32c2b4d75169d811c00520f76faa3897")
        #expect(user.accentColor == 8789952)
        #expect(user.avatarDecorationData?.asset == "a_349e431d5f4befc7d5010364eefd8107")

        let profile = UserProfile(user)
        #expect(profile == UserProfile(bannerHash: "32c2b4d75169d811c00520f76faa3897", accentColor: 8789952))
    }

    @Test func aMembersDecorationComesFromTheirAccountUnlessTheServerOneIsSet() throws {
        let plain = try JSONDecoder.discord.decode(DiscordMember.self, from: Data(Self.memberJSON().utf8))
        let archived = ArchivedUser(plain)
        #expect(archived.decorationAsset == "a_349e431d5f4befc7d5010364eefd8107")
        #expect(archived.guildBannerHash == nil)

        let overriding = try JSONDecoder.discord.decode(DiscordMember.self, from: Data(Self.memberJSON(memberExtras: """
            "avatar_decoration_data":{"asset":"serverframe","sku_id":"1"},"banner":"a_serverbanner",
            """).utf8))
        #expect(ArchivedUser(overriding).decorationAsset == "serverframe")
        #expect(ArchivedUser(overriding).guildBannerHash == "a_serverbanner")
    }

    @Test func archivesFromBeforeFramesStillLoad() throws {
        let old = #"{"id":"1","displayName":"Al","isBot":false,"avatarHash":"abc"}"#
        let user = try JSONDecoder().decode(ArchivedUser.self, from: Data(old.utf8))
        #expect(user.decorationAsset == nil)
        #expect(user.guildBannerHash == nil)
    }

    // MARK: URLs

    func art(global: String? = nil, guild: String? = nil, accent: Int? = nil, decoration: String? = nil) -> ProfileArt {
        let user = ArchivedUser(id: "42", displayName: "Alice", isBot: false, guildBannerHash: guild, decorationAsset: decoration)
        return ProfileArt(userID: "42", guildID: "g1", user: user,
                          profile: UserProfile(bannerHash: global, accentColor: accent))
    }

    @Test func buildsStillAndAnimatedBannerURLsPreferringTheServerBanner() {
        let global = art(global: "a_glob")
        // An animated banner's PNG is its first frame, often black while it fades in, so its still comes from the GIF
        // too (see `BannerStill`), from the same cached file the stage plays.
        #expect(global.banner()?.url.absoluteString == "https://cdn.discordapp.com/banners/42/a_glob.gif?size=1024")
        #expect(global.banner()?.fileName == "banner-42-a_glob.gif")
        #expect(global.banner()?.isAnimated == false)
        #expect(global.banner(animated: true)?.url.absoluteString == "https://cdn.discordapp.com/banners/42/a_glob.gif?size=1024")
        #expect(global.banner(animated: true)?.fileName == "banner-42-a_glob.gif")
        #expect(global.banner(animated: true)?.isAnimated == true)
        #expect(global.hasAnimatedBanner)

        let server = art(global: "a_glob", guild: "plain")
        #expect(server.banner()?.url.absoluteString == "https://cdn.discordapp.com/guilds/g1/users/42/banners/plain.png?size=1024")
        #expect(server.banner(animated: true)?.url.absoluteString
                == "https://cdn.discordapp.com/guilds/g1/users/42/banners/plain.png?size=1024", "a still banner has no animation")
        #expect(server.banner(animated: true)?.isAnimated == false)
        #expect(!server.hasAnimatedBanner)

        #expect(art().banner() == nil)
        #expect(art(global: "../etc").banner() == nil)
    }

    @Test func buildsStillAndAnimatedDecorationURLs() {
        let animated = art(decoration: "a_frame")
        #expect(animated.decoration()?.url.absoluteString
                == "https://cdn.discordapp.com/avatar-decoration-presets/a_frame.png?size=256&passthrough=false")
        #expect(animated.decoration(animated: true)?.url.absoluteString
                == "https://cdn.discordapp.com/avatar-decoration-presets/a_frame.png?size=256&passthrough=true")
        #expect(animated.decoration()?.fileName != animated.decoration(animated: true)?.fileName)

        let still = art(decoration: "frame")
        #expect(still.decoration(animated: true) == still.decoration(), "a still decoration has no animation")
        #expect(art().decoration() == nil)
        #expect(art(decoration: "a/../x").decoration() == nil)
    }

    @Test func carriesTheAccentColorAndSplitsItIntoChannels() {
        let accent = art(accent: 8789952)
        #expect(accent.accentColor == 8789952)
        let rgb = accent.accentRGB
        #expect(rgb?.red == Double(0x86) / 255)
        #expect(rgb?.green == Double(0x1F) / 255)
        #expect(rgb?.blue == Double(0xC0) / 255)
        #expect(art().accentRGB == nil)
    }

    @Test func stageAvatarsCombineTheMemberAndTheirFetchedProfile() {
        let avatars = StageAvatars(guildID: "g1",
                                   users: ["42": ArchivedUser(id: "42", displayName: "Alice", isBot: false, decorationAsset: "frame")],
                                   profiles: ["42": UserProfile(bannerHash: "glob", accentColor: 5)])
        let art = avatars.art(userID: "42")
        #expect(art?.decoration()?.url.lastPathComponent == "frame.png")
        #expect(art?.banner()?.url.lastPathComponent == "glob.png")
        #expect(art?.accentColor == 5)
        #expect(avatars.art(userID: nil) == nil)
        #expect(avatars.art(userID: "nobody") == nil)
    }

    // MARK: Caches

    @Test func cachesBannersAndDecorationsNextToAvatarsAndDownloadsOnce() async throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 9])
        let transport = FakeTransport { [bytes] _, _ in .init(raw: bytes) }
        let cache = AvatarCache(directory: directory, transport: transport)
        let frame = try #require(art(decoration: "a_frame").decoration())

        let first = await cache.imageData(for: frame)
        let file = await cache.file(for: frame)

        #expect(first == bytes)
        #expect(file == cache.fileURL(for: frame))
        #expect(transport.requests.count == 1)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(try Data(contentsOf: cache.fileURL(for: frame)) == bytes)
    }

    @Test func savesAndReadsBackProfiles() throws {
        let cache = ProfileCache(directory: directory)
        #expect(cache.profile(userID: "42") == nil)
        #expect(cache.all().isEmpty)

        try cache.save(UserProfile(bannerHash: "b", accentColor: 7), userID: "42")
        try cache.save(UserProfile(), userID: "43")

        #expect(cache.profile(userID: "42") == UserProfile(bannerHash: "b", accentColor: 7))
        #expect(cache.all() == ["42": UserProfile(bannerHash: "b", accentColor: 7), "43": UserProfile()])
        #expect(throws: (any Error).self) { try cache.save(UserProfile(), userID: "../escape") }
    }

    // MARK: Fetching

    func client(_ transport: FakeTransport) -> DiscordClient {
        DiscordClient(token: "abc", transport: transport, sleep: SleepRecorder().sleep)
    }

    @Test func fetchesUncachedProfilesOneAtATimeAndSavesThem() async throws {
        let transport = FakeTransport(delay: .milliseconds(5)) { request, _ in
            let id = request.url!.lastPathComponent
            return .init(body: ["id": id, "username": "u\(id)", "banner": "b\(id)", "accent_color": Int(id)!])
        }
        let cache = ProfileCache(directory: directory)
        try cache.save(UserProfile(bannerHash: "old"), userID: "2")
        let fetcher = ProfileFetcher(cache: cache, client: client(transport))

        let fetched = await fetcher.fetch(["1", "2", "3"])

        #expect(transport.requests.map { $0.url!.path } == ["/api/v10/users/1", "/api/v10/users/3"])
        #expect(transport.maxInFlight == 1)
        #expect(fetched == ["1": UserProfile(bannerHash: "b1", accentColor: 1), "3": UserProfile(bannerHash: "b3", accentColor: 3)])
        #expect(cache.profile(userID: "3") == UserProfile(bannerHash: "b3", accentColor: 3))
        #expect(cache.profile(userID: "2") == UserProfile(bannerHash: "old"), "cached people aren't fetched again")
    }

    @Test func refreshingFetchesEveryoneAgain() async throws {
        let transport = FakeTransport { request, _ in
            .init(body: ["id": request.url!.lastPathComponent, "username": "x", "banner": "new"])
        }
        let cache = ProfileCache(directory: directory)
        try cache.save(UserProfile(bannerHash: "old"), userID: "2")

        let fetched = await ProfileFetcher(cache: cache, client: client(transport)).fetch(["2"], refresh: true)

        #expect(fetched == ["2": UserProfile(bannerHash: "new")])
        #expect(cache.profile(userID: "2") == UserProfile(bannerHash: "new"))
    }

    @Test func aDeletedAccountIsRememberedAsBareAndOtherFailuresAreRetriedNextTime() async {
        let transport = FakeTransport { request, _ in
            switch request.url!.lastPathComponent {
            case "1": .init(status: 404, body: ["message": "Unknown User", "code": 10013])
            case "2": .init(status: 403, body: ["message": "Missing Access"])
            default: .init(body: ["id": "3", "username": "c", "accent_color": 1])
            }
        }
        let cache = ProfileCache(directory: directory)

        let fetched = await ProfileFetcher(cache: cache, client: client(transport)).fetch(["1", "2", "3"])

        #expect(fetched == ["1": UserProfile(), "3": UserProfile(accentColor: 1)])
        #expect(cache.profile(userID: "1") == UserProfile())
        #expect(cache.profile(userID: "2") == nil)
    }

    @Test func reportsWhoItWillFetchThenEachResultAsItArrives() async throws {
        let events = EventRecorder<ProfileFetcher.Event>()
        // How many results had been reported when each request went out.
        let reportedBefore = EventRecorder<Int>()
        let transport = FakeTransport { request, _ in
            reportedBefore.record(events.values.count)
            return switch request.url!.lastPathComponent {
            case "3": .init(status: 403, body: ["message": "Missing Access"])
            default: .init(body: ["id": request.url!.lastPathComponent, "username": "x", "banner": "b"])
            }
        }
        let cache = ProfileCache(directory: directory)
        try cache.save(UserProfile(bannerHash: "old"), userID: "2")

        let fetched = await ProfileFetcher(cache: cache, client: client(transport)).fetch(["1", "2", "3", "4"]) {
            events.record($0)
        }

        #expect(events.values == [.started(userIDs: ["1", "3", "4"]),
                                  .fetched(userID: "1", profile: UserProfile(bannerHash: "b")),
                                  .fetched(userID: "3", profile: nil),
                                  .fetched(userID: "4", profile: UserProfile(bannerHash: "b"))])
        #expect(reportedBefore.values == [1, 2, 3], "each result is reported before the next request, so banners pop in one by one")
        #expect(fetched.keys.sorted() == ["1", "4"])
    }

    @Test func stageAvatarsKnowWhoseProfileIsStillComing() {
        let users = ["1": ArchivedUser(id: "1", displayName: "A", isBot: false),
                     "2": ArchivedUser(id: "2", displayName: "B", isBot: false),
                     "3": ArchivedUser(id: "3", displayName: "C", isBot: false)]
        let avatars = StageAvatars(guildID: "g1", users: users, profiles: ["2": UserProfile()],
                                   pendingProfileIDs: ["1", "2"])

        #expect(avatars.isProfilePending(userID: "1"))
        #expect(!avatars.isProfilePending(userID: "2"), "already has a profile (a refresh keeps showing the old one)")
        #expect(!avatars.isProfilePending(userID: "3"), "not being fetched: their fallback is final")
        #expect(!avatars.isProfilePending(userID: nil))
    }

    @Test func fetchesTheServersMembersButNotBotsOrPeopleWhoLeft() {
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .distantPast, rangeEnd: .distantFuture)
        archive.users = ["3": ArchivedUser(id: "3", displayName: "C", isBot: false),
                         "1": ArchivedUser(id: "1", displayName: "A", isBot: false),
                         "2": ArchivedUser(id: "2", displayName: "Bot", isBot: true),
                         "4": ArchivedUser(id: "4", displayName: "Gone", isBot: false)]
        archive.memberIDs = ["1", "2", "3"]

        #expect(ProfileFetcher.userIDs(in: archive) == ["1", "3"])
    }

    /// Without the Server Members intent a scan can't list members, so `memberIDs` stays nil: everyone seen in the
    /// archive still gets a profile (bots aside), rather than nobody.
    @Test func fetchesEveryoneSeenWhenTheMemberListIsUnknown() {
        var archive = ServerArchive(guildID: "g1", guildName: "Friends", rangeStart: .distantPast, rangeEnd: .distantFuture)
        archive.users = ["3": ArchivedUser(id: "3", displayName: "C", isBot: false),
                         "1": ArchivedUser(id: "1", displayName: "A", isBot: false),
                         "2": ArchivedUser(id: "2", displayName: "Bot", isBot: true)]

        #expect(ProfileFetcher.userIDs(in: archive) == ["1", "3"])
    }

    // MARK: Animated frames

    @Test func readsAnAnimatedPNGsFramesAndDelays() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "frame.png")
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 2, nil))
        for (delay, gray) in [(0.25, 0.2), (0.5, 0.8)] {
            let frame = try #require(GIFFramesTests.image(width: 64, height: 64, gray: gray))
            let properties = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, frame, properties)
        }
        #expect(CGImageDestinationFinalize(destination))

        let frames = try #require(await GIFFrames.load(file))

        #expect(frames.images.count == 2)
        #expect(frames.delays.map { ($0 * 100).rounded() / 100 } == [0.25, 0.5])
    }
}

/// Collects values from concurrent code for a test to check afterwards.
final class EventRecorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Value] = []
    var values: [Value] { lock.withLock { _values } }

    func record(_ value: Value) { lock.withLock { _values.append(value) } }
}
