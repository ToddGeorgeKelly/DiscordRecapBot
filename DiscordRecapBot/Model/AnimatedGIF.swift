import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The moments a moving slide is drawn at: the longest moving picture played once (cut at `maxSeconds`), at
/// `framesPerSecond`. The posted GIF loops, as the pictures in it do.
nonisolated struct MotionPlan: Equatable, Sendable {
    static let framesPerSecond = 10.0
    /// Longer pictures are cut here, so a slide stays a few dozen frames.
    static let maxSeconds = 4.0

    /// How long each frame shows, in seconds.
    let delay: Double
    /// When each frame is drawn, in seconds from the start.
    let times: [Double]

    /// `durations` are the moving pictures' loop lengths, in seconds.
    init(durations: [Double]) {
        delay = 1 / Self.framesPerSecond
        let seconds = min(durations.max() ?? 0, Self.maxSeconds)
        let count = max(2, Int((seconds * Self.framesPerSecond).rounded()))
        times = (0..<count).map { Double($0) / Self.framesPerSecond }
    }
}

/// Frames encoded as a looping GIF that fits an upload limit: shrunk, then with every other frame dropped, until it
/// fits. Nil when even the smallest try is too big, so the caller posts the still PNG instead.
nonisolated enum AnimatedGIF {
    /// Discord lets bots upload 10 MiB; a little is kept back for the rest of the message.
    static let uploadLimit = 9_500_000

    /// The tries, biggest first: the frames' size scale and how many frames each kept frame stands for.
    static let steps: [(scale: Double, stride: Int)] = [(1, 1), (0.75, 1), (0.75, 2), (0.5, 2)]

    /// Whether the bytes are a GIF (rather than a PNG).
    static func isGIF(_ data: Data) -> Bool {
        data.starts(with: Data("GIF8".utf8))
    }

    /// Encoding is slow, so it runs off the main actor.
    @concurrent static func encode(_ frames: [CGImage], delay: Double, maxBytes: Int) async -> Data? {
        guard frames.count > 1 else { return nil }
        for step in steps {
            if Task.isCancelled { return nil }
            let kept = stride(from: 0, to: frames.count, by: step.stride).map { frames[$0] }
            guard kept.count > 1 else { continue }
            let resized = step.scale == 1 ? kept : kept.compactMap { resize($0, scale: step.scale) }
            if let gif = gif(resized, delay: delay * Double(step.stride)), gif.count <= maxBytes { return gif }
        }
        return nil
    }

    private static func gif(_ frames: [CGImage], delay: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil)
        else { return nil }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                          kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
        for frame in frames { CGImageDestinationAddImage(destination, frame, properties) }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func resize(_ image: CGImage, scale: Double) -> CGImage? {
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
