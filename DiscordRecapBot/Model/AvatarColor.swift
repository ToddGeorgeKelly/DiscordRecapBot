import CoreGraphics
import Foundation
import ImageIO
import os

/// The color behind someone who never picked a Discord profile color: the main color of their avatar (its most common
/// saturated hue, not an average, which turns muddy), kept bright enough not to look black yet dark enough for white
/// text. Greyscale avatars, and people without one, get a neutral slate.
nonisolated enum AvatarColor {
    typealias RGB = ProfileBackdrop.RGB

    /// The fallback for no avatar, a greyscale one, or one not downloaded yet: a cool neutral gray-blue.
    static let slate = RGB(red: 0x4A / 255, green: 0x52 / 255, blue: 0x63 / 255)
    /// The brightest channel stays at least this high, so the color never reads as black.
    static let minBrightness = 0.3
    /// Saturation is kept in this range: grayish colors get a little more, neon ones a little less.
    static let saturationRange = 0.3...0.85

    /// Hue buckets of 30°: shades of one color count together.
    static let hueBuckets = 12
    /// A pixel counts as colored with at least this saturation and brightness (dark pixels' hue is noise).
    static let minPixelSaturation = 0.25
    static let minPixelBrightness = 0.2
    /// The avatar has a main color only when at least this share of its visible pixels is colored.
    static let minColoredShare = 0.08
    /// Avatars are shrunk to this many pixels on a side before counting.
    static let sampleSize = 32

    // MARK: Picking

    /// The average of the pixels in the most common hue bucket of these RGBA bytes (8 bits each, not premultiplied, or
    /// opaque). Nil when too few visible pixels have any color.
    static func dominant(rgba: [UInt8]) -> RGB? {
        var sums = [(red: Double, green: Double, blue: Double, count: Int)](repeating: (0, 0, 0, 0), count: hueBuckets)
        var visible = 0
        var index = 0
        while index + 3 < rgba.count {
            defer { index += 4 }
            guard rgba[index + 3] >= 128 else { continue }
            visible += 1
            let pixel = RGB(red: Double(rgba[index]) / 255, green: Double(rgba[index + 1]) / 255, blue: Double(rgba[index + 2]) / 255)
            let hsb = pixel.hsb
            guard hsb.saturation >= minPixelSaturation, hsb.brightness >= minPixelBrightness else { continue }
            let bucket = min(hueBuckets - 1, Int(hsb.hue * Double(hueBuckets)))
            sums[bucket].red += pixel.red
            sums[bucket].green += pixel.green
            sums[bucket].blue += pixel.blue
            sums[bucket].count += 1
        }
        guard visible > 0, let best = sums.max(by: { $0.count < $1.count }), best.count > 0,
              Double(best.count) / Double(visible) >= minColoredShare else { return nil }
        let count = Double(best.count)
        return RGB(red: best.red / count, green: best.green / count, blue: best.blue / count)
    }

    /// The main color of an image file's bytes (see `dominant(rgba:)`). Nil when it can't be read or has none.
    static func dominant(imageData: Data) -> RGB? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleSize * 2,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = sampleSize
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            // Premultiplied, so a see-through pixel draws as alpha 0 and is skipped; opaque ones are unchanged.
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? dominant(rgba: pixels) : nil
    }

    // MARK: Readable

    /// The same hue, saturation kept in `saturationRange`, as bright as it can be (up to its own brightness) while
    /// white text on it reaches `ProfileBackdrop.readableContrast`, but never darker than `minBrightness`.
    static func readable(_ color: RGB) -> RGB {
        let hsb = color.hsb
        let saturation = min(max(hsb.saturation, saturationRange.lowerBound), saturationRange.upperBound)
        func shade(_ brightness: Double) -> RGB { RGB(hue: hsb.hue, saturation: saturation, brightness: brightness) }
        let top = max(hsb.brightness, minBrightness)
        if shade(top).contrastWithWhite >= ProfileBackdrop.readableContrast { return shade(top) }
        // Darken just enough: the brightest readable shade at or above the floor.
        var low = minBrightness, high = top
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if shade(mid).contrastWithWhite >= ProfileBackdrop.readableContrast { low = mid } else { high = mid }
        }
        return shade(low)
    }

    /// What fills behind someone: their profile color, else their avatar's (made readable), else slate.
    static func fill(accent: RGB?, avatar: RGB?) -> RGB {
        accent ?? avatar.map(readable) ?? slate
    }
}

/// Each cached avatar file's main color, worked out once (a small decode) and kept for the app's run. Files not
/// downloaded yet aren't remembered, so the color turns up once they are.
nonisolated final class AvatarColorCache: Sendable {
    static let shared = AvatarColorCache()

    /// By file path; nil inside means the avatar has no main color (greyscale).
    private let colors = OSAllocatedUnfairLock<[String: AvatarColor.RGB?]>(initialState: [:])

    /// The main color of the avatar at `file`. Nil when it isn't on disk yet or is greyscale.
    func color(of file: URL) -> AvatarColor.RGB? {
        let key = file.path
        if let known = colors.withLock({ $0[key] }) { return known }
        guard let data = try? Data(contentsOf: file) else { return nil }
        let color = AvatarColor.dominant(imageData: data)
        colors.withLock { $0[key] = .some(color) }
        return color
    }
}

nonisolated extension ProfileBackdrop.RGB {
    /// Hue (0..<1), saturation, and brightness (HSB/HSV), each 0...1.
    var hsb: (hue: Double, saturation: Double, brightness: Double) {
        let high = max(red, green, blue), low = min(red, green, blue), range = high - low
        guard range > 0 else { return (0, 0, high) }
        var hue: Double
        if high == red { hue = (green - blue) / range } else if high == green { hue = 2 + (blue - red) / range } else { hue = 4 + (red - green) / range }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, high == 0 ? 0 : range / high, high)
    }

    init(hue: Double, saturation: Double, brightness: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        let c = brightness * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = brightness - c
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        self.init(red: r + m, green: g + m, blue: b + m)
    }
}
