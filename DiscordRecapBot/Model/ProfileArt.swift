import Foundation

/// The parts of someone's Discord profile the member list leaves out, fetched once per person (see `ProfileFetcher`).
nonisolated struct UserProfile: Codable, Hashable, Sendable {
    /// Their own profile banner hash ("a_" when animated).
    var bannerHash: String?
    /// Their profile color as 0xRRGGBB.
    var accentColor: Int?
}

nonisolated extension UserProfile {
    init(_ user: DiscordUser) {
        self.init(bannerHash: user.banner, accentColor: user.accentColor)
    }
}

/// A picture on Discord's CDN and the file name it's cached under (see `AvatarCache`).
nonisolated struct CDNImage: Hashable, Sendable {
    var url: URL
    var fileName: String
    /// An animated GIF or APNG, for the live stage to play.
    var isAnimated: Bool
}

/// A person's banner, profile color, and avatar decoration ("frame") in one server, with where Discord serves them.
/// Made by `StageAvatars.art(userID:)` from the archived member and their fetched profile.
nonisolated struct ProfileArt: Hashable, Sendable {
    var userID: String
    var guildID: String
    /// Their own banner, from the fetched profile.
    var globalBannerHash: String?
    /// A server-specific banner, used over their own.
    var guildBannerHash: String?
    /// Profile color as 0xRRGGBB.
    var accentColor: Int?
    var decorationAsset: String?
    /// Their avatar's main color (see `AvatarColor`), the fill when they have no profile color. Only looked up for
    /// people without one; nil until their avatar is downloaded, or when it's greyscale.
    var avatarColor: ProfileBackdrop.RGB?

    static let bannerSize = 1024
    static let decorationSize = 256

    init(userID: String, guildID: String, user: ArchivedUser?, profile: UserProfile?) {
        self.userID = userID
        self.guildID = guildID
        globalBannerHash = profile?.bannerHash
        guildBannerHash = user?.guildBannerHash
        accentColor = profile?.accentColor
        decorationAsset = user?.decorationAsset
    }

    /// A hash or asset that's safe in a URL path and a file name: letters, digits, and "_" only.
    private static func safe(_ hash: String?) -> String? {
        guard let hash, !hash.isEmpty, hash.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        return hash
    }

    private var safeUserID: String? { Self.safe(userID) }

    /// The banner that shows here: the server one if set, else their own.
    private var bannerHash: String? { Self.safe(guildBannerHash) ?? Self.safe(globalBannerHash) }

    var hasAnimatedBanner: Bool { bannerHash?.hasPrefix("a_") == true }
    var hasAnimatedDecoration: Bool { Self.safe(decorationAsset)?.hasPrefix("a_") == true }

    /// The banner as a PNG, or as a GIF when it moves (a still banner stays a PNG). Nil when they have none.
    /// An animated banner is the GIF even without `animated`: Discord's PNG of it is the first frame, often black while
    /// it fades in, so its still is picked from the GIF instead (see `AvatarCache.stillData(for:)`). `animated` marks it
    /// for playing; both share one cached file.
    func banner(animated: Bool = false) -> CDNImage? {
        guard let hash = bannerHash, let user = safeUserID else { return nil }
        let moving = animated && hasAnimatedBanner
        let ext = hasAnimatedBanner ? "gif" : "png"
        let isGuild = Self.safe(guildBannerHash) != nil
        let path = isGuild ? "guilds/\(guildID)/users/\(user)/banners/\(hash).\(ext)" : "banners/\(user)/\(hash).\(ext)"
        guard !isGuild || Self.safe(guildID) != nil,
              let url = URL(string: "https://cdn.discordapp.com/\(path)?size=\(Self.bannerSize)") else { return nil }
        let name = isGuild ? "banner-\(guildID)-\(user)-\(hash).\(ext)" : "banner-\(user)-\(hash).\(ext)"
        return CDNImage(url: url, fileName: name, isAnimated: moving)
    }

    /// The decoration as a still PNG, or with `animated` the APNG when it moves. Nil when they wear none.
    func decoration(animated: Bool = false) -> CDNImage? {
        guard let asset = Self.safe(decorationAsset) else { return nil }
        let moving = animated && hasAnimatedDecoration
        guard let url = URL(string: "https://cdn.discordapp.com/avatar-decoration-presets/\(asset).png"
                            + "?size=\(Self.decorationSize)&passthrough=\(moving)") else { return nil }
        return CDNImage(url: url, fileName: "decoration-\(asset)\(moving ? "-animated" : "").png", isAnimated: moving)
    }

    /// The profile color split into 0...1 channels. Nil when they haven't picked one.
    var accentRGB: (red: Double, green: Double, blue: Double)? {
        accentColor.map { (Double(($0 >> 16) & 0xFF) / 255, Double(($0 >> 8) & 0xFF) / 255, Double($0 & 0xFF) / 255) }
    }
}
