import SwiftUI

/// Draws a stage slide as a 1920×1080 PNG to post in the post channel: the stage as it stands in `session`,
/// fully settled (no drumroll, confetti, or controls), with cached avatars and initials for the rest.
/// With `animated`, a slide where something moves (a GIF, a liked GIF, an animated banner or frame) becomes an animated
/// GIF instead (see `MotionPlan`, `AnimatedGIF`), at half size; it stays the PNG when nothing moves or the GIF won't fit.
enum SlideRenderer {
    /// A moving slide's frames are drawn at this share of the stage's size (960×540), to keep the GIF small.
    static let motionScale = 0.5

    /// GIFs are drawn as their first frame, from `gifs` when they're already downloaded.
    static func png(of session: ShowSession, serverName: String, avatars: StageAvatars, gifs: GIFCache? = nil) async -> Data? {
        await image(of: session, serverName: serverName, avatars: avatars, gifs: gifs, animated: false)
    }

    /// A person's `!recap` slide, drawn the same way.
    static func png(of recap: PersonalRecap, avatars: StageAvatars, gifs: GIFCache? = nil) async -> Data? {
        await image(of: recap, avatars: avatars, gifs: gifs, animated: false)
    }

    /// The slide as a PNG, or as an animated GIF when `animated` and something on it moves.
    static func image(of session: ShowSession, serverName: String, avatars: StageAvatars, gifs: GIFCache? = nil,
                      animated: Bool) async -> Data? {
        await image(of: StageContent(session: session, serverName: serverName), avatars: avatars, gifs: gifs, animated: animated)
    }

    /// A person's `!recap` slide as a PNG, or as an animated GIF when `animated` and something on it moves.
    static func image(of recap: PersonalRecap, avatars: StageAvatars, gifs: GIFCache? = nil, animated: Bool) async -> Data? {
        await image(of: RecapSlideView(recap: recap), avatars: avatars, gifs: gifs, animated: animated)
    }

    private static func image(of content: some View, avatars: StageAvatars, gifs: GIFCache?, animated: Bool) async -> Data? {
        // The first pass draws every moving piece still (no frames yet) and finds out what moves.
        let motion = animated ? SnapshotMotion() : nil
        guard let still = draw(content, avatars: avatars, gifs: gifs, motion: motion, scale: 1) else { return nil }
        guard let motion, !motion.files.isEmpty else { return await encode(SendableImage(image: still)) }
        motion.frames = await SnapshotMotion.load(motion.files)
        guard !motion.frames.isEmpty else { return await encode(SendableImage(image: still)) }
        let plan = MotionPlan(durations: motion.frames.values.map(\.duration))
        var frames: [CGImage] = []
        for time in plan.times {
            motion.time = time
            guard let frame = draw(content, avatars: avatars, gifs: gifs, motion: motion, scale: motionScale) else { break }
            frames.append(frame)
            // Lets the live stage draw between frames, so it doesn't stutter while a slide is drawn.
            try? await Task.sleep(for: .milliseconds(8))
        }
        if frames.count == plan.times.count,
           let gif = await AnimatedGIF.encode(frames, delay: plan.delay, maxBytes: AnimatedGIF.uploadLimit) {
            return gif
        }
        return await encode(SendableImage(image: still))
    }

    private static func draw(_ content: some View, avatars: StageAvatars, gifs: GIFCache?, motion: SnapshotMotion?,
                             scale: Double) -> CGImage? {
        let renderer = ImageRenderer(content: content
            .frame(width: StageView.size.width, height: StageView.size.height)
            .environment(\.stageAvatars, avatars)
            .environment(\.stageGIFs, gifs)
            .environment(\.stageIsSnapshot, true)
            .environment(\.snapshotMotion, motion)
            // A moving post moves what the stage moves.
            .environment(\.animatesProfileArt, motion != nil))
        renderer.proposedSize = ProposedViewSize(StageView.size)
        renderer.scale = scale
        return renderer.cgImage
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
