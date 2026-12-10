import AppKit
import Foundation
import Testing
@testable import DiscordRecapBot

/// Drawing stage slides to 1920×1080 PNGs for posting, avatars included when they're cached.
@MainActor
struct SlideRendererTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// A solid square PNG standing in for a downloaded avatar.
    func avatarPNG(_ color: NSColor) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: 64, height: 64).fill()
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
}
