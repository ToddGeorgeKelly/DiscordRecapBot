import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The still picture of an animated banner. Discord's still PNG of one is its first frame, and many banners fade in
/// from black, so that frame can be all but empty. This picks the most visible frame of the GIF instead.
nonisolated enum BannerStill {
    /// At most this many frames are scored, so a long GIF stays quick.
    static let maxSamples = 12
    /// Frames are scored on a gray copy this many pixels on a side.
    static let sampleSize = 32

    /// Up to `maxSamples` frame indices spread evenly from the first, or every frame when there are fewer.
    static func sampleIndices(frameCount: Int) -> [Int] {
        guard frameCount > maxSamples else { return Array(0..<max(0, frameCount)) }
        return (0..<maxSamples).map { $0 * frameCount / maxSamples }
    }

    /// How much of a picture a frame shows: its mean brightness plus its contrast (standard deviation), both 0...1,
    /// on a small gray copy. Black scores 0; a flat gray scores its brightness; detail scores higher than a wash.
    static func visibility(of image: CGImage) -> Double {
        let side = sampleSize
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return 0 }
        let values = pixels.map { Double($0) / 255 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return mean + variance.squareRoot()
    }

    /// The position of the highest score, the earliest on a tie. Nil when there are none.
    static func mostVisible(_ scores: [Double]) -> Int? {
        scores.indices.reduce(nil) { best, index in
            guard let best else { return index }
            return scores[index] > scores[best] ? index : best
        }
    }

    /// The index of the most visible of the sampled frames; 0 when none can be read.
    static func mostVisibleFrame(in source: CGImageSource) -> Int {
        let indices = sampleIndices(frameCount: CGImageSourceGetCount(source))
        // Shrunk while decoding: scoring only needs a small copy, and a 1024 px banner decodes faster this way.
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleSize * 4,
        ] as CFDictionary
        let scores = indices.map { index in
            CGImageSourceCreateThumbnailAtIndex(source, index, options).map(visibility(of:)) ?? -1
        }
        return mostVisible(scores).map { indices[$0] } ?? 0
    }

    /// The most visible frame of an animated image as PNG bytes. Nil when it can't be read.
    static func png(fromAnimated data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, mostVisibleFrame(in: source), nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, frame, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
