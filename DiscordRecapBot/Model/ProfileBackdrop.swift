import Foundation

/// What goes behind a person on their recap slide, their stage reveal, and their Recaps row: their banner (still, or
/// moving where allowed), their profile color as the fill when there's no banner, and the color the fade builds toward,
/// deepened when needed so white text on it stays readable.
nonisolated struct ProfileBackdrop: Hashable, Sendable {
    /// A color as 0...1 sRGB channels.
    struct RGB: Hashable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        static let black = RGB(red: 0, green: 0, blue: 0)

        /// WCAG relative luminance.
        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// WCAG contrast ratio of white text on this color, 1...21.
        var contrastWithWhite: Double { 1.05 / (luminance + 0.05) }

        func scaled(_ factor: Double) -> RGB { RGB(red: red * factor, green: green * factor, blue: blue * factor) }
    }

    /// White body text needs 4.5:1 (WCAG AA).
    static let readableContrast = 4.5

    /// Their profile color; without one, their avatar's main color, else slate (see `AvatarColor`). Fills the space
    /// when there's no banner.
    let fill: RGB
    /// The fill, deepened (same hue) just enough for white text on it to reach `readableContrast`.
    let fade: RGB
    /// The still banner. Nil when they have none.
    let still: CDNImage?
    /// The animated banner to play over the still, only where it may move. Nil otherwise.
    let moving: CDNImage?

    /// True while their profile hasn't been fetched yet (see `StageAvatars.isProfilePending`). Never in a snapshot.
    let isProfilePending: Bool
    /// Drawn once as a posted image, which never shows loading.
    let isSnapshot: Bool

    /// `animates` is the `animatesProfileArt` flag; posted images (`isSnapshot`) and Reduce Motion stay still, except
    /// a posted animated image (`postsMotion`), which moves as the stage does whatever the host's Reduce Motion.
    init(art: ProfileArt?, animates: Bool = false, isSnapshot: Bool = false, reduceMotion: Bool = false,
         isProfilePending: Bool = false, postsMotion: Bool = false) {
        self.isProfilePending = isProfilePending && !isSnapshot
        self.isSnapshot = isSnapshot
        let fill = AvatarColor.fill(accent: art?.accentRGB.map { RGB(red: $0.red, green: $0.green, blue: $0.blue) },
                                    avatar: art?.avatarColor)
        self.fill = fill
        fade = Self.readable(fill)
        still = art?.banner()
        let mayMove = animates && (isSnapshot ? postsMotion : !reduceMotion) && art?.hasAnimatedBanner == true
        moving = mayMove ? art?.banner(animated: true) : nil
    }

    /// Whether to shimmer over the fill: while the banner downloads, or while their profile (and so whether they have
    /// a banner at all) is still on its way. With no banner to wait for, the fill is final. Never in a posted image.
    func showsLoading(isDownloadingBanner: Bool) -> Bool {
        !isSnapshot && (isProfilePending || (still != nil && isDownloadingBanner))
    }

    /// True when the profile color is too light for white text, so it was deepened for the fade.
    var isLight: Bool { fade != fill }

    /// `color` itself when white text on it already reads, else the lightest same-hue shade that does.
    static func readable(_ color: RGB) -> RGB {
        guard color.contrastWithWhite < readableContrast else { return color }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if color.scaled(mid).contrastWithWhite >= readableContrast { low = mid } else { high = mid }
        }
        return color.scaled(low)
    }

    /// Whose banner goes behind a reveal: the winner when exactly one person won outright. Nil for ties and pairs.
    static func soloWinnerID(_ winners: [Leaderboard.Entry]) -> String? {
        guard winners.count == 1, winners[0].people.count == 1 else { return nil }
        return winners[0].people[0]
    }
}

nonisolated extension ProfileArt {
    /// What to download before drawing a still picture of this person (a posted slide): the still banner and still
    /// frame, whichever they have.
    var stillDownloads: [CDNImage] {
        [banner(), decoration()].compactMap { $0 }
    }

    /// What else to download before drawing a moving picture of this person (an animated post): a moving frame. A moving
    /// banner shares the still's file.
    var movingDownloads: [CDNImage] {
        [decoration(animated: true)].compactMap { $0 }.filter(\.isAnimated)
    }
}
