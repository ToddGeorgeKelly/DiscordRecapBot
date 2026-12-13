import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DiscordRecapBot

/// The color behind someone who never picked a Discord profile color: the main color of their avatar, made readable.
struct AvatarColorTests {
    typealias RGB = ProfileBackdrop.RGB

    /// RGBA bytes: `count` opaque pixels of each color, in order.
    func pixels(_ runs: [(RGB, Int)], alpha: UInt8 = 255) -> [UInt8] {
        runs.flatMap { color, count in
            Array(repeating: [UInt8(color.red * 255), UInt8(color.green * 255), UInt8(color.blue * 255), alpha], count: count)
                .flatMap { $0 }
        }
    }

    let red = RGB(red: 0.9, green: 0.1, blue: 0.1)
    let blue = RGB(red: 0.1, green: 0.2, blue: 0.9)
    let green = RGB(red: 0.1, green: 0.8, blue: 0.2)
    let white = RGB(red: 1, green: 1, blue: 1)
    let gray = RGB(red: 0.5, green: 0.5, blue: 0.5)

    // MARK: Picking the main color

    @Test func picksTheMostCommonHueNotAMuddyAverage() throws {
        let color = try #require(AvatarColor.dominant(rgba: pixels([(red, 60), (blue, 40)])))
        #expect(color.red > 0.8 && color.blue < 0.2, "red wins outright; an average would be purple")
    }

    @Test func ignoresWhiteGrayAndBlackAroundTheColor() throws {
        let black = RGB.black
        let color = try #require(AvatarColor.dominant(rgba: pixels([(white, 40), (gray, 25), (black, 15), (green, 20)])))
        #expect(color.green > 0.7 && color.red < 0.2 && color.blue < 0.3)
    }

    @Test func similarShadesOfOneHueCountTogether() throws {
        // Two blues outnumber one red together, though the red is the single most common pixel.
        let navy = RGB(red: 0.1, green: 0.15, blue: 0.6)
        let color = try #require(AvatarColor.dominant(rgba: pixels([(red, 40), (blue, 30), (navy, 30)])))
        #expect(color.blue > color.red)
    }

    @Test func aGreyscaleAvatarHasNoMainColor() {
        #expect(AvatarColor.dominant(rgba: pixels([(white, 50), (gray, 30), (.black, 20)])) == nil)
        // A speck of color isn't enough.
        #expect(AvatarColor.dominant(rgba: pixels([(gray, 97), (red, 3)])) == nil)
        #expect(AvatarColor.dominant(rgba: []) == nil)
    }

    @Test func seeThroughPixelsDontCount() {
        #expect(AvatarColor.dominant(rgba: pixels([(red, 100)], alpha: 0)) == nil)
    }

    @Test func readsTheMainColorOfAnImageFile() throws {
        let png = try #require(Self.png(background: green, square: white))
        let color = try #require(AvatarColor.dominant(imageData: png))
        #expect(color.green > 0.6 && color.red < 0.3)
        #expect(AvatarColor.dominant(imageData: Data("not an image".utf8)) == nil)
    }

    // MARK: Readable

    @Test(arguments: [
        RGB(red: 1, green: 0.9, blue: 0.2), RGB(red: 0.6, green: 1, blue: 1), RGB(red: 1, green: 0.6, blue: 0.75),
        RGB(red: 0.9, green: 0.1, blue: 0.1), RGB(red: 0.1, green: 0.8, blue: 0.2), RGB(red: 0.02, green: 0.03, blue: 0.12),
        RGB(red: 0.15, green: 0.0, blue: 0.0),
    ])
    func whiteTextReadsOnItButItIsNeverNearBlack(color: RGB) {
        let readable = AvatarColor.readable(color)
        #expect(readable.contrastWithWhite >= 4.5)
        #expect(max(readable.red, readable.green, readable.blue) >= AvatarColor.minBrightness - 0.001, "not near-black")
    }

    @Test func keepsTheHue() {
        let yellow = AvatarColor.readable(RGB(red: 1, green: 0.9, blue: 0.2))
        #expect(yellow.red > yellow.blue && yellow.green > yellow.blue)
        let navy = AvatarColor.readable(RGB(red: 0.02, green: 0.03, blue: 0.12))
        #expect(navy.blue > navy.red && navy.blue > navy.green)
    }

    @Test func aColorThatAlreadyReadsStaysAsItIs() {
        let purple = RGB(red: 0x86 / 255, green: 0x1F / 255, blue: 0xC0 / 255)
        let readable = AvatarColor.readable(purple)
        #expect(abs(readable.red - purple.red) < 0.01 && abs(readable.green - purple.green) < 0.01
                && abs(readable.blue - purple.blue) < 0.01)
    }

    @Test func slateIsAReadableNeutralNotBlack() {
        let slate = AvatarColor.slate
        #expect(slate.contrastWithWhite >= 4.5)
        #expect(slate != .black)
        #expect(max(slate.red, slate.green, slate.blue) >= AvatarColor.minBrightness)
        #expect(max(slate.red, slate.green, slate.blue) - min(slate.red, slate.green, slate.blue) < 0.15, "neutral")
    }

    // MARK: Which color wins

    func art(accent: Int? = nil, avatarColor: RGB? = nil) -> ProfileArt {
        let user = ArchivedUser(id: "42", displayName: "Alice", isBot: false)
        var art = ProfileArt(userID: "42", guildID: "g1", user: user, profile: UserProfile(accentColor: accent))
        art.avatarColor = avatarColor
        return art
    }

    @Test func theProfileColorWinsOverTheAvatarColor() {
        let backdrop = ProfileBackdrop(art: art(accent: 0x861FC0, avatarColor: green))
        #expect(backdrop.fill == RGB(red: 0x86 / 255, green: 0x1F / 255, blue: 0xC0 / 255))
    }

    @Test func withoutAProfileColorTheAvatarColorFills() {
        let backdrop = ProfileBackdrop(art: art(avatarColor: green))
        #expect(backdrop.fill == AvatarColor.readable(green))
        #expect(backdrop.fade.contrastWithWhite >= 4.5)
    }

    @Test func withNeitherItIsSlateNotBlack() {
        #expect(ProfileBackdrop(art: art()).fill == AvatarColor.slate)
        #expect(ProfileBackdrop(art: nil).fill == AvatarColor.slate)
    }

    // MARK: From the avatar cache

    @Test func stageAvatarsReadTheColorFromTheCachedAvatar() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AvatarCache(directory: directory)
        let alice = ArchivedUser(id: "alice", displayName: "Alice", isBot: false, avatarHash: "abc")
        let bob = ArchivedUser(id: "bob", displayName: "Bob", isBot: false, avatarHash: "def")
        let avatars = StageAvatars(guildID: "g1", users: ["alice": alice, "bob": bob],
                                   profiles: ["bob": UserProfile(accentColor: 0x861FC0)], cache: cache)

        // Not downloaded yet: no color, and it's looked at again once it is.
        #expect(avatars.art(userID: "alice")?.avatarColor == nil)
        try #require(Self.png(background: green, square: white)).write(to: try #require(cache.fileURL(for: alice)))
        let color = try #require(avatars.art(userID: "alice")?.avatarColor)
        #expect(color.green > 0.6)

        // Someone with a profile color doesn't need one.
        try #require(Self.png(background: red, square: white)).write(to: try #require(cache.fileURL(for: bob)))
        #expect(avatars.art(userID: "bob")?.avatarColor == nil)
    }

    /// A 64 px PNG: `background` with a `square` in the middle quarter.
    static func png(background: RGB, square: RGB) -> Data? {
        let side = 64
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(red: background.red, green: background.green, blue: background.blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(red: square.red, green: square.green, blue: square.blue, alpha: 1)
        context.fill(CGRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2))
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
