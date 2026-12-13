import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// A GIF (or a Tenor/Giphy MP4) decoded into frames, so the stage animates it in plain SwiftUI. AppKit players
/// wouldn't follow the stage's scaling or show up in a posted slide.
/// CGImages are immutable, so sharing them across threads is safe.
nonisolated struct GIFFrames: @unchecked Sendable {
    /// Frames are shrunk to fit this many pixels on their longer side; the stage never draws a GIF bigger.
    static let maxPixelSize = 640
    /// Longer GIFs keep every other frame (or fewer), so memory stays bounded.
    static let maxFrames = 150
    /// Videos are sampled at this rate.
    static let videoFPS = 15.0

    let images: [CGImage]
    /// How long each frame shows, in seconds.
    let delays: [Double]
    let duration: Double

    init(images: [CGImage], delays: [Double]) {
        self.images = images
        self.delays = delays
        duration = delays.reduce(0, +)
    }

    /// The frame showing `seconds` after it started playing, looping.
    func index(at seconds: Double) -> Int {
        guard duration > 0, images.count > 1 else { return 0 }
        var time = seconds.truncatingRemainder(dividingBy: duration)
        for (index, delay) in delays.enumerated() {
            if time < delay { return index }
            time -= delay
        }
        return images.count - 1
    }

    /// The file's frames: a video's (by extension) or an image's. Nil when it can't be read.
    @concurrent static func load(_ file: URL) async -> GIFFrames? {
        GIFMedia.Kind(url: file) == .video ? await video(file) : image(file)
    }

    /// Every frame of a GIF (or animated PNG) with its delay, like a browser plays it: delays under 0.02 s count as 0.1 s.
    private static func image(_ file: URL) -> GIFFrames? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let step = max(1, Int((Double(count) / Double(maxFrames)).rounded(.up)))
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        var images: [CGImage] = []
        var delays: [Double] = []
        for index in 0..<count {
            let delay = Self.delay(source, index)
            // A skipped frame's time goes to the frame kept before it, so the GIF keeps its speed.
            if index % step != 0, !delays.isEmpty {
                delays[delays.count - 1] += delay
                continue
            }
            guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { continue }
            images.append(frame)
            delays.append(delay)
        }
        return images.isEmpty ? nil : GIFFrames(images: images, delays: delays)
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        // GIFs and animated PNGs (like Discord's avatar decorations) keep their delays under different keys.
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let png = properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double).flatMap { $0 > 0 ? $0 : nil }
            ?? gif?[kCGImagePropertyGIFDelayTime] as? Double
            ?? (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double).flatMap { $0 > 0 ? $0 : nil }
            ?? png?[kCGImagePropertyAPNGDelayTime] as? Double ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }

    /// A video sampled at `videoFPS`, up to `maxFrames` frames.
    private static func video(_ file: URL) async -> GIFFrames? {
        let asset = AVURLAsset(url: file)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return nil }
        let count = min(maxFrames, max(1, Int((duration * videoFPS).rounded(.down))))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        let tolerance = CMTime(seconds: 0.5 / videoFPS, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let times = (0..<count).map { CMTime(seconds: Double($0) / videoFPS, preferredTimescale: 600) }
        var images: [CGImage] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image { images.append(image) }
        }
        return images.isEmpty ? nil : GIFFrames(images: images, delays: Array(repeating: 1 / videoFPS, count: images.count))
    }
}
