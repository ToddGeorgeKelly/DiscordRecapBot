import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// Where the stage's GIF slides get their GIFs. Nil shows each GIF's name instead.
    @Entry var stageGIFs: GIFCache?
}

/// A GIF on a GIF slide, looping once it's downloaded and decoded. Its name shows until then, and stays when it
/// can't be had (offline, deleted message, no bot token). In a posted slide it's its first frame, read from the cache,
/// or its frame of the moment in a moving post (`snapshotMotion`).
struct StageGIF: View {
    let ref: GIFRef?
    let width: CGFloat
    let height: CGFloat
    @Environment(\.stageGIFs) private var cache
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames: GIFFrames?
    @State private var failed = false

    var body: some View {
        ZStack {
            if isSnapshot {
                if let frame = motion?.frame(for: ref.flatMap { cache?.cachedFile(for: $0) }) {
                    Image(decorative: frame, scale: 1).resizable().scaledToFit()
                } else if let still = ref.flatMap({ cache?.stillFile(for: $0) }).flatMap(NSImage.init(contentsOf:)) {
                    Image(nsImage: still).resizable().scaledToFit()
                } else {
                    placeholder
                }
            } else if let frames {
                AnimatedFrames(frames: frames, isPaused: reduceMotion)
                    .transition(.opacity)
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .background(.white.opacity(0.06))
        .clipShape(.rect(cornerRadius: 14))
        .task(id: ref) {
            frames = nil
            failed = false
            guard !isSnapshot else { return }
            guard let ref, let cache, let file = await cache.media(for: ref), let loaded = await GIFFrames.load(file) else {
                failed = true
                return
            }
            withAnimation(.easeIn(duration: 0.2)) { frames = loaded }
        }
    }

    private var placeholder: some View {
        VStack(spacing: height * 0.05) {
            EmojiImage("🎞️", size: min(width, height) * 0.28)
                .opacity(failed || isSnapshot ? 0.6 : 0.35)
            Text(ref?.label ?? "GIF")
                .font(.system(size: max(14, min(height * 0.11, 30)), weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 12)
        }
    }
}

/// Decoded frames played on a loop, timed by each frame's delay. Paused shows the first frame.
struct AnimatedFrames: View {
    let frames: GIFFrames
    let isPaused: Bool
    /// `.fill` covers the frame (cropping), as banners do.
    var contentMode: ContentMode = .fit
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isPaused || frames.images.count < 2)) { context in
            let index = isPaused ? 0 : frames.index(at: context.date.timeIntervalSince(start))
            Image(decorative: frames.images[index], scale: 1)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        }
    }
}

// MARK: Previews

extension StagePreviewData {
    static let catGIF = GIFRef(key: "tenor:1", label: "cat dance", link: "https://tenor.com/view/cat-dance-gif-1", sources: [])
    static let previewGIFs: [GIFRef] = [
        catGIF,
        GIFRef(key: "giphy:2", label: "happy dog", link: "https://giphy.com/gifs/happy-dog-2", sources: []),
        GIFRef(key: "tenor:3", label: "this is fine", link: "https://tenor.com/view/this-is-fine-gif-3", sources: []),
        GIFRef(key: "file:party.gif", label: "party.gif", link: nil, sources: []),
        GIFRef(key: "tenor:5", label: "mind blown", link: "https://tenor.com/view/mind-blown-gif-5", sources: []),
    ]

    /// The Most-posted GIF board for the preview GIFs, most posts first.
    static var gifBoard: Leaderboard {
        let stat = ServerMosts.Stat.topGIFs
        return Leaderboard(id: stat.rawValue, title: stat.title, blurb: stat.blurb, category: .mosts,
                           entries: previewGIFs.enumerated().map { index, ref in
                               Leaderboard.Entry(id: ref.key, label: ref.label, value: Double(48 - index * 9))
                           })
    }

    /// The preview GIFs by key, and one each for the preview people.
    static var showGIFs: ShowGIFs {
        let people = ["alice", "bob", "carl", "dana", "eve"]
        return ShowGIFs(byKey: Dictionary(uniqueKeysWithValues: previewGIFs.map { ($0.key, $0) }),
                        byPerson: Dictionary(uniqueKeysWithValues: zip(people, previewGIFs)))
    }

    /// A cache in a temporary folder holding a made-up animated GIF per preview GIF (bars sweeping across a color),
    /// leaving out the last one so its placeholder shows too.
    static var gifCache: GIFCache {
        let cache = GIFCache(directory: FileManager.default.temporaryDirectory.appending(path: "DiscordRecapBot-preview-gifs"))
        try? FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.9, 0.4, 0.2), (0.2, 0.6, 0.9), (0.6, 0.3, 0.8), (0.2, 0.7, 0.4)]
        for (ref, color) in zip(previewGIFs.dropLast(), colors) {
            let file = cache.fileURL(for: ref, mediaURL: URL(filePath: "/preview.gif"))
            if !FileManager.default.fileExists(atPath: file.path) { writeSampleGIF(to: file, color: color) }
        }
        return cache
    }

    private static func writeSampleGIF(to file: URL, color: (CGFloat, CGFloat, CGFloat)) {
        let (width, height, count) = (480, 270, 12)
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, count, nil)
        else { return }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in 0..<count {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(gray: 1, alpha: 0.8))
            let x = CGFloat(frame) / CGFloat(count) * CGFloat(width)
            context.fill(CGRect(x: x, y: 0, width: 60, height: CGFloat(height)))
            context.fillEllipse(in: CGRect(x: CGFloat(width) / 2 - 50, y: CGFloat(height) / 2 - 50, width: 100, height: 100))
            guard let image = context.makeImage() else { return }
            CGImageDestinationAddImage(destination, image,
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
    }
}
