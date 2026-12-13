import SwiftUI

/// Draws a stage slide as a 1920×1080 PNG to post in the post channel: the stage as it stands in `session`,
/// fully settled (no drumroll, confetti, or controls), with cached avatars and initials for the rest.
enum SlideRenderer {
    /// GIFs are drawn as their first frame, from `gifs` when they're already downloaded.
    static func png(of session: ShowSession, serverName: String, avatars: StageAvatars, gifs: GIFCache? = nil) async -> Data? {
        await png(of: StageContent(session: session, serverName: serverName), avatars: avatars, gifs: gifs)
    }

    /// A person's `!recap` slide, drawn the same way.
    static func png(of recap: PersonalRecap, avatars: StageAvatars, gifs: GIFCache? = nil) async -> Data? {
        await png(of: RecapSlideView(recap: recap), avatars: avatars, gifs: gifs)
    }

    private static func png(of content: some View, avatars: StageAvatars, gifs: GIFCache?) async -> Data? {
        let renderer = ImageRenderer(content: content
            .frame(width: StageView.size.width, height: StageView.size.height)
            .environment(\.stageAvatars, avatars)
            .environment(\.stageGIFs, gifs)
            .environment(\.stageIsSnapshot, true))
        renderer.proposedSize = ProposedViewSize(StageView.size)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        return await encode(SendableImage(image: image))
    }

    /// CGImages are immutable, so handing one to another thread is safe.
    private struct SendableImage: @unchecked Sendable {
        let image: CGImage
    }

    /// PNG encoding is the slow part, so it runs off the main thread.
    @concurrent private static func encode(_ image: SendableImage) async -> Data? {
        NSBitmapImageRep(cgImage: image.image).representation(using: .png, properties: [:])
    }
}

extension StageAvatars {
    /// A person's avatar if it's already in the cache, read from disk right now. Nil when there's no cache,
    /// no saved profile, or it was never downloaded.
    func cachedImage(userID: String?) -> NSImage? {
        guard let userID, let user = users[userID], let file = cache?.fileURL(for: user),
              let data = try? Data(contentsOf: file) else { return nil }
        return NSImage(data: data)
    }

    /// A banner's or decoration's still picture if it's already in the cache, read from disk right now (an animated
    /// banner's most visible frame, see `BannerStill`). Nil when there's no cache or it was never downloaded.
    func cachedImage(_ image: CDNImage) -> NSImage? {
        cache?.cachedStillData(for: image).flatMap(NSImage.init(data:))
    }
}
