import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import DiscordRecapBot

/// Drawing stage slides to 1920×1080 PNGs for posting, avatars included when they're cached.
@MainActor
struct SlideRendererTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// A solid square PNG standing in for a downloaded avatar.
    func avatarPNG(_ color: NSColor, size: Int = 64, height: Int? = nil) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: height ?? size, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: size, height: height ?? size).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    /// The preview people, with Alice (the Yapper winner) given a cached avatar.
    func avatars() throws -> StageAvatars {
        let session = StagePreviewData.session(revealing: "yapper")
        var users = session.show.voters.reduce(into: [String: ArchivedUser]()) { users, voter in
            users[voter.id] = ArchivedUser(id: voter.id, displayName: voter.names.first ?? voter.id, isBot: false)
        }
        users["alice"] = ArchivedUser(id: "alice", displayName: "Alice", isBot: false, avatarHash: "abc")
        let cache = AvatarCache(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try avatarPNG(.systemRed).write(to: try #require(cache.fileURL(for: users["alice"]!)))
        return StageAvatars(guildID: "g1", users: users, cache: cache)
    }

    @Test func readsCachedAvatarsStraightFromDisk() throws {
        let avatars = try avatars()
        #expect(avatars.cachedImage(userID: "alice") != nil)
        #expect(avatars.cachedImage(userID: "bob") == nil)
        #expect(avatars.cachedImage(userID: nil) == nil)
        #expect(StageAvatars().cachedImage(userID: "alice") == nil)
    }

    @Test func drawsTheWinnerSlideAtStageSizeWithCachedAvatars() async throws {
        let session = StagePreviewData.session(revealing: "yapper")

        let withAvatar = try #require(await SlideRenderer.png(of: session, serverName: "The Group Chat", avatars: try avatars()))
        let initialsOnly = try #require(await SlideRenderer.png(of: session, serverName: "The Group Chat", avatars: StageAvatars()))

        let image = try #require(NSBitmapImageRep(data: withAvatar))
        #expect(image.pixelsWide == 1920)
        #expect(image.pixelsHigh == 1080)
        #expect(withAvatar != initialsOnly)
        // To look at it: TEST_RUNNER_DRB_PRINT_SLIDE=1 xcodebuild test …, then base64-decode the line after the marker.
        // (The test host is sandboxed, so a file it writes isn't readable from outside.)
        if ProcessInfo.processInfo.environment["DRB_PRINT_SLIDE"] != nil {
            print("DRB-SLIDE-PNG-BASE64")
            print(withAvatar.base64EncodedString())
        }
    }

    /// How many of the PNG's pixels (every fourth, both ways) are bright green, like `avatarPNG(.green)` as drawn.
    func greenPixels(_ png: Data) throws -> Int {
        let image = try #require(NSBitmapImageRep(data: png))
        var count = 0
        for x in stride(from: 0, to: image.pixelsWide, by: 4) {
            for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.greenComponent > 0.9, color.redComponent < 0.6, color.blueComponent < 0.5 { count += 1 }
            }
        }
        return count
    }

    @Test func drawsCachedPicturesInTheBangerSlide() async throws {
        let session = StagePreviewData.likedSession(pictures: true)
        let likedImages = LikedImageCache(directory: directory)
        for id in ["1", "2"] {
            let message = LikedMessage(id: id, channelID: "general", authorID: "", authorName: "", timestamp: .now, quote: "", likes: 1)
            // A wide photo, like most.
            #expect(likedImages.store(avatarPNG(.green, size: 1200, height: 600), pathExtension: "png", moreCount: 2, for: message) != nil)
        }

        let withPictures = try #require(await SlideRenderer.png(of: session, serverName: "The Group Chat",
                                                                avatars: StageAvatars(likedImages: likedImages)))
        let textOnly = try #require(await SlideRenderer.png(of: session, serverName: "The Group Chat", avatars: StageAvatars()))

        #expect(try greenPixels(withPictures) > 1000)
        #expect(try greenPixels(textOnly) == 0, "no picture on disk: the quote stands in")
    }

    @Test func drawsTheCachedPictureInARecapSlide() async throws {
        let recap = RecapPreviewData.full
        let message = try #require(recap.likedMessage)
        let likedImages = LikedImageCache(directory: directory)
        #expect(likedImages.store(avatarPNG(.green, size: 400), pathExtension: "png", moreCount: 1, for: message) != nil)

        let slide = try #require(await SlideRenderer.png(of: recap, avatars: StageAvatars(likedImages: likedImages)))

        #expect(try greenPixels(slide) > 1000)
    }

    // MARK: Moving slides

    /// A looping GIF flashing green and blue, `count` frames a tenth of a second each.
    func flashingGIF(count: Int = 6, size: Int = 200) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, count, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for index in 0..<count {
            let frame = try #require(NSBitmapImageRep(data: avatarPNG(index.isMultiple(of: 2) ? .green : .blue, size: size))?.cgImage)
            CGImageDestinationAddImage(destination, frame,
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func likedImages(_ data: Data, pathExtension: String, ids: [String]) -> LikedImageCache {
        let cache = LikedImageCache(directory: directory)
        for id in ids {
            let message = LikedMessage(id: id, channelID: "general", authorID: "", authorName: "", timestamp: .now, quote: "", likes: 1)
            #expect(cache.store(data, pathExtension: pathExtension, moreCount: 0, for: message) != nil)
        }
        return cache
    }

    @Test func aSlideWithALikedGIFIsPostedAsAnAnimatedGIFWhenTheHostWantsIt() async throws {
        let session = StagePreviewData.likedSession(pictures: true)
        let avatars = StageAvatars(likedImages: likedImages(try flashingGIF(), pathExtension: "gif", ids: ["1", "2"]))

        let moving = try #require(await SlideRenderer.image(of: session, serverName: "The Group Chat", avatars: avatars, animated: true))
        let still = try #require(await SlideRenderer.image(of: session, serverName: "The Group Chat", avatars: avatars, animated: false))

        #expect(AnimatedGIF.isGIF(moving))
        let source = try #require(CGImageSourceCreateWithData(moving as CFData, nil))
        #expect(CGImageSourceGetCount(source) >= 2)
        #expect(moving.count <= AnimatedGIF.uploadLimit)
        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let second = try #require(CGImageSourceCreateImageAtIndex(source, 1, nil))
        #expect(first.dataProvider?.data as Data? != second.dataProvider?.data as Data?, "the GIF moves from frame to frame")
        #expect(!AnimatedGIF.isGIF(still), "switch off: the PNG, as before")
        #expect(try greenPixels(still) > 1000)
        if ProcessInfo.processInfo.environment["DRB_PRINT_SLIDE"] != nil {
            print("GIFB64 " + moving.base64EncodedString())
        }
    }

    @Test func aSlideWithNothingMovingStaysAPNG() async throws {
        let session = StagePreviewData.likedSession(pictures: true)
        let stillPictures = StageAvatars(likedImages: likedImages(avatarPNG(.green, size: 400), pathExtension: "jpg", ids: ["1", "2"]))
        let singleFrame = StageAvatars(likedImages: likedImages(try flashingGIF(count: 1), pathExtension: "gif", ids: ["1", "2"]))

        for avatars in [stillPictures, singleFrame, StageAvatars()] {
            let slide = try #require(await SlideRenderer.image(of: session, serverName: "The Group Chat", avatars: avatars, animated: true))
            #expect(!AnimatedGIF.isGIF(slide))
            #expect(NSBitmapImageRep(data: slide)?.pixelsWide == 1920)
        }
    }

    @Test func aRecapWithALikedGIFIsAnAnimatedGIF() async throws {
        let recap = RecapPreviewData.full
        let message = try #require(recap.likedMessage)
        let avatars = StageAvatars(likedImages: likedImages(try flashingGIF(), pathExtension: "gif", ids: [message.id]))

        let slide = try #require(await SlideRenderer.image(of: recap, avatars: avatars, animated: true))

        #expect(AnimatedGIF.isGIF(slide))
        #expect(CGImageSourceCreateWithData(slide as CFData, nil).map(CGImageSourceGetCount) ?? 0 >= 2)
    }
}
