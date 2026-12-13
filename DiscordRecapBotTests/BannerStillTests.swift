import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DiscordRecapBot

/// The still picture of an animated banner: its most visible frame, not its first, since many banners fade in from black.
struct BannerStillTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// A GIF of flat gray frames, darkest first, like a banner that fades in.
    static func gif(grays: [CGFloat], width: Int = 48, height: Int = 26) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, grays.count, nil))
        for gray in grays {
            let frame = try #require(GIFFramesTests.image(width: width, height: height, gray: gray))
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
            CGImageDestinationAddImage(destination, frame, properties)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// How visible a still PNG is; for a flat gray frame, its gray level.
    static func visibility(ofPNG png: Data) throws -> Double {
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return BannerStill.visibility(of: image)
    }

    // MARK: Picking the frame

    @Test func samplesUpToTwelveEvenlySpacedFramesFromTheFirst() {
        #expect(BannerStill.sampleIndices(frameCount: 0) == [])
        #expect(BannerStill.sampleIndices(frameCount: 1) == [0])
        #expect(BannerStill.sampleIndices(frameCount: 5) == [0, 1, 2, 3, 4])
        #expect(BannerStill.sampleIndices(frameCount: 96) == [0, 8, 16, 24, 32, 40, 48, 56, 64, 72, 80, 88])
        #expect(BannerStill.sampleIndices(frameCount: 100) == [0, 8, 16, 25, 33, 41, 50, 58, 66, 75, 83, 91])
    }

    @Test func scoresBrighterAndHigherContrastFramesAsMoreVisible() throws {
        let black = try #require(GIFFramesTests.image(width: 40, height: 20, gray: 0))
        let gray = try #require(GIFFramesTests.image(width: 40, height: 20, gray: 0.5))
        let white = try #require(GIFFramesTests.image(width: 40, height: 20, gray: 1))
        #expect(BannerStill.visibility(of: black) < 0.01)
        #expect(BannerStill.visibility(of: black) < BannerStill.visibility(of: gray))
        #expect(BannerStill.visibility(of: gray) < BannerStill.visibility(of: white))

        // Half black, half white: the same mean brightness as mid gray, but a picture rather than a wash.
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let split = try #require(context.makeImage())
        #expect(BannerStill.visibility(of: split) > BannerStill.visibility(of: gray))
    }

    @Test func picksTheHighestScoreAndTheEarliestOnATie() {
        #expect(BannerStill.mostVisible([0.0, 0.3, 0.9, 0.9, 0.2]) == 2)
        #expect(BannerStill.mostVisible([0.5]) == 0)
        #expect(BannerStill.mostVisible([0.4, 0.4]) == 0)
        #expect(BannerStill.mostVisible([]) == nil)
    }

    @Test func picksAMidFrameOfABannerThatFadesInFromBlack() throws {
        let data = try Self.gif(grays: [0, 0.1, 0.4, 0.9, 0.9, 0.6])
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(BannerStill.mostVisibleFrame(in: source) == 3)
    }

    @Test func makesAPNGOfTheMostVisibleFrame() throws {
        let png = try #require(BannerStill.png(fromAnimated: try Self.gif(grays: [0, 0.9, 0.2])))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        #expect(try Self.visibility(ofPNG: png) > 0.8)
    }

    // MARK: Cache

    func animatedBanner() throws -> CDNImage {
        let user = ArchivedUser(id: "42", displayName: "Alice", isBot: false)
        let art = ProfileArt(userID: "42", guildID: "g1", user: user, profile: UserProfile(bannerHash: "a_fades"))
        return try #require(art.banner())
    }

    @Test func anAnimatedBannersStillIsItsMostVisibleFrameCachedAsAPNG() async throws {
        let gif = try Self.gif(grays: [0, 0.9, 0.2])
        let transport = FakeTransport { [gif] _, _ in .init(raw: gif) }
        let cache = AvatarCache(directory: directory, transport: transport)
        let banner = try animatedBanner()
        #expect(cache.cachedStillData(for: banner) == nil, "nothing downloaded yet")

        let still = try #require(await cache.stillData(for: banner))

        #expect(try Self.visibility(ofPNG: still) > 0.8, "not the black first frame")
        #expect(try Data(contentsOf: cache.stillFileURL(for: banner)) == still, "the chosen frame is kept next to the GIF")
        #expect(try Data(contentsOf: cache.fileURL(for: banner)) == gif)
        #expect(cache.cachedStillData(for: banner) == still)
        #expect(await cache.stillData(for: banner) == still)
        #expect(transport.requests.count == 1)
    }

    @Test func aStillBannersStillIsItsOwnBytes() async throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 9])
        let transport = FakeTransport { [bytes] _, _ in .init(raw: bytes) }
        let cache = AvatarCache(directory: directory, transport: transport)
        let user = ArchivedUser(id: "42", displayName: "Alice", isBot: false)
        let banner = try #require(ProfileArt(userID: "42", guildID: "g1", user: user,
                                             profile: UserProfile(bannerHash: "plain")).banner())

        #expect(await cache.stillData(for: banner) == bytes)
        #expect(cache.cachedStillData(for: banner) == bytes)
        #expect(cache.stillFileURL(for: banner) == cache.fileURL(for: banner))
    }

    @MainActor @Test func aSnapshotDrawsTheAnimatedBannersMostVisibleFrame() async throws {
        let gif = try Self.gif(grays: [0, 0.9, 0.2])
        let cache = AvatarCache(directory: directory, transport: FakeTransport { [gif] _, _ in .init(raw: gif) })
        let banner = try animatedBanner()
        _ = await cache.imageData(for: banner)
        let avatars = StageAvatars(guildID: "g1", users: [:], profiles: [:], cache: cache)

        let image = try #require(avatars.cachedImage(banner)?.cgImage(forProposedRect: nil, context: nil, hints: nil))

        #expect(BannerStill.visibility(of: image) > 0.8)
    }
}
