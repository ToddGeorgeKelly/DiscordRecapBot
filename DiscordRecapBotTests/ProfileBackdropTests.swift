import Foundation
import Testing
@testable import DiscordRecapBot

/// How a person's banner and profile color show behind them on recap slides, stage reveals, and Recaps rows.
struct ProfileBackdropTests {

    func art(banner: String? = nil, accent: Int? = nil, decoration: String? = nil) -> ProfileArt {
        let user = ArchivedUser(id: "42", displayName: "Alice", isBot: false, decorationAsset: decoration)
        return ProfileArt(userID: "42", guildID: "g1", user: user, profile: UserProfile(bannerHash: banner, accentColor: accent))
    }

    typealias RGB = ProfileBackdrop.RGB

    // MARK: Colors

    @Test func fillsWithTheProfileColorOrSlateWithoutOneOrAnAvatarColor() {
        #expect(ProfileBackdrop(art: art(accent: 0x861FC0)).fill == RGB(red: 0x86 / 255, green: 0x1F / 255, blue: 0xC0 / 255))
        #expect(ProfileBackdrop(art: art()).fill == AvatarColor.slate)
        #expect(ProfileBackdrop(art: nil).fill == AvatarColor.slate)
    }

    @Test func aDarkProfileColorFadesAsItIs() {
        let purple = ProfileBackdrop(art: art(accent: 0x861FC0))
        #expect(purple.fade == purple.fill)
        #expect(purple.fade.contrastWithWhite >= 4.5)
        #expect(ProfileBackdrop(art: nil).fade == AvatarColor.slate)
    }

    @Test(arguments: [0xFFFFFF, 0xFFE66D, 0x9BF6FF, 0xF4A6C0])
    func aLightProfileColorIsDeepenedUntilWhiteTextOnItReads(accent: Int) {
        let backdrop = ProfileBackdrop(art: art(accent: accent))
        #expect(backdrop.fade.contrastWithWhite >= 4.5)
        #expect(backdrop.fade.contrastWithWhite < 5, "only as dark as it needs to be, not black")
        // Same hue: every channel scaled by the same amount.
        let fill = backdrop.fill, fade = backdrop.fade
        let scale = fade.red / fill.red
        #expect(abs(fade.green - fill.green * scale) < 0.001)
        #expect(abs(fade.blue - fill.blue * scale) < 0.001)
    }

    @Test func aLightProfileColorStaysTheFillSoTheSlideStillLooksLikeThem() {
        let backdrop = ProfileBackdrop(art: art(accent: 0xFFE66D))
        #expect(backdrop.fill == RGB(red: 1, green: 0xE6 / 255, blue: 0x6D / 255))
        #expect(backdrop.isLight)
        #expect(!ProfileBackdrop(art: art(accent: 0x861FC0)).isLight)
    }

    @Test func measuresContrastWithWhiteLikeWCAG() {
        #expect(abs(RGB.black.contrastWithWhite - 21) < 0.01)
        #expect(abs(RGB(red: 1, green: 1, blue: 1).contrastWithWhite - 1) < 0.01)
        // #767676 is the classic lightest gray that passes 4.5:1 on white.
        let gray = RGB(red: 0x76 / 255, green: 0x76 / 255, blue: 0x76 / 255)
        #expect(abs(gray.contrastWithWhite - 4.54) < 0.02)
    }

    // MARK: Banner, still or moving

    @Test func showsTheStillBannerAndNoBannerWithoutOne() {
        #expect(ProfileBackdrop(art: art(banner: "plain")).still?.fileName == "banner-42-plain.png")
        #expect(ProfileBackdrop(art: art(banner: "plain")).moving == nil)
        #expect(ProfileBackdrop(art: art(accent: 1)).still == nil)
    }

    @Test func movesOnlyWhenAllowedAndTheBannerIsAnimated() {
        let animated = art(banner: "a_moves")
        #expect(ProfileBackdrop(art: animated, animates: true).moving?.fileName == "banner-42-a_moves.gif")
        #expect(ProfileBackdrop(art: animated, animates: true).still?.fileName == "banner-42-a_moves.gif",
                "the still (its most visible frame) shows while the GIF loads")
        #expect(ProfileBackdrop(art: animated, animates: false).moving == nil)
        #expect(ProfileBackdrop(art: animated, animates: true, isSnapshot: true).moving == nil, "posted images are still")
        #expect(ProfileBackdrop(art: animated, animates: true, reduceMotion: true).moving == nil)
        #expect(ProfileBackdrop(art: art(banner: "plain"), animates: true).moving == nil)
        #expect(ProfileBackdrop(art: animated, animates: true, isSnapshot: true, postsMotion: true).moving != nil,
                "a posted animated image moves as the stage does")
        #expect(ProfileBackdrop(art: animated, animates: true, isSnapshot: true, reduceMotion: true, postsMotion: true).moving != nil,
                "the host's Reduce Motion is about their screen, not the posted file")
        #expect(ProfileBackdrop(art: animated, animates: false, isSnapshot: true, postsMotion: true).moving == nil)
    }

    // MARK: Downloads

    @Test func aStillPictureNeedsTheStillBannerAndFrameDownloadedFirst() {
        let both = art(banner: "a_moves", decoration: "a_frame")
        #expect(both.stillDownloads.map(\.fileName) == ["banner-42-a_moves.gif", "decoration-a_frame.png"])
        #expect(art(decoration: "frame").stillDownloads.map(\.fileName) == ["decoration-frame.png"])
        #expect(art().stillDownloads.isEmpty)
    }

    @Test func aMovingPictureAlsoNeedsTheMovingFrame() {
        let both = art(banner: "a_moves", decoration: "a_frame")
        #expect(both.movingDownloads.map(\.fileName) == ["decoration-a_frame-animated.png"], "the banner's GIF is the still's file")
        #expect(art(banner: "a_moves", decoration: "frame").movingDownloads.isEmpty)
    }

    // MARK: Stage

    @Test func theStageShowsABannerOnlyForASingleWinner() {
        let alice = Leaderboard.Entry(id: "alice", label: "Alice", value: 3, people: ["alice"])
        let bob = Leaderboard.Entry(id: "bob", label: "Bob", value: 3, people: ["bob"])
        let pair = Leaderboard.Entry(id: "a+b", label: "Alice & Bob", value: 3, people: ["alice", "bob"])
        #expect(ProfileBackdrop.soloWinnerID([alice]) == "alice")
        #expect(ProfileBackdrop.soloWinnerID([alice, bob]) == nil, "a tie has no one banner")
        #expect(ProfileBackdrop.soloWinnerID([pair]) == nil)
        #expect(ProfileBackdrop.soloWinnerID([]) == nil)
    }

    // MARK: Loading

    @Test func shimmersWhileTheBannerDownloadsButNotWithNoBanner() {
        let banner = ProfileBackdrop(art: art(banner: "b"))
        #expect(banner.showsLoading(isDownloadingBanner: true))
        #expect(!banner.showsLoading(isDownloadingBanner: false), "loaded (or failed): the banner or the fill shows")
        #expect(!ProfileBackdrop(art: art(accent: 5)).showsLoading(isDownloadingBanner: true), "no banner, nothing to wait for")
    }

    @Test func shimmersWhileTheirProfileIsStillComingButNeverInAPostedImage() {
        let pending = ProfileBackdrop(art: art(), isProfilePending: true)
        #expect(pending.showsLoading(isDownloadingBanner: false), "not black: their banner may be on its way")
        #expect(!ProfileBackdrop(art: art(), isProfilePending: false).showsLoading(isDownloadingBanner: false))

        let snapshot = ProfileBackdrop(art: art(banner: "b"), isSnapshot: true, isProfilePending: true)
        #expect(!snapshot.showsLoading(isDownloadingBanner: true))
    }
}
