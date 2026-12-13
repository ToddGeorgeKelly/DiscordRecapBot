import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DiscordRecapBot

/// Posting slides that move as animated GIFs: when they move, how many frames, keeping under Discord's upload limit,
/// and drawing one slide at a time.
struct AnimatedSlideTests {

    /// `count` frames of random noise, which barely compresses, so the GIF's size follows its pixels and frames.
    static func noise(_ count: Int, width: Int = 160, height: Int = 90) -> [CGImage] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in
            var pixels = (0..<(width * height * 4)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            return pixels.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
            }
        }
    }

    static func frameCount(_ gif: Data) -> Int {
        CGImageSourceCreateWithData(gif as CFData, nil).map(CGImageSourceGetCount) ?? 0
    }

    static func pixelWidth(_ gif: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(gif as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        return properties[kCGImagePropertyPixelWidth] as? Int ?? 0
    }

    // MARK: Frames

    @Test func playsTheLongestMovingPictureOnceAtTenFramesASecond() {
        let plan = MotionPlan(durations: [0.8, 2.0, 1.5])
        #expect(plan.delay == 0.1)
        #expect(plan.times.count == 20)
        #expect(plan.times.first == 0)
        #expect(abs(plan.times[1] - 0.1) < 0.0001)
    }

    @Test func aLongGIFIsCutAndATinyOneStillLoops() {
        #expect(MotionPlan(durations: [30]).times.count == Int(MotionPlan.maxSeconds * MotionPlan.framesPerSecond))
        #expect(MotionPlan(durations: [0.05]).times.count == 2, "at least two frames, so it moves")
    }

    // MARK: Encoding

    @Test func encodesEveryFrameAsALoopingGIF() async throws {
        let gif = try #require(await AnimatedGIF.encode(Self.noise(4), delay: 0.1, maxBytes: 10_000_000))
        #expect(gif.starts(with: Data("GIF8".utf8)))
        #expect(Self.frameCount(gif) == 4)
        #expect(Self.pixelWidth(gif) == 160)
        #expect(AnimatedGIF.isGIF(gif))
        #expect(!AnimatedGIF.isGIF(Data([0x89, 0x50, 0x4E, 0x47])))
    }

    @Test func tooBigShrinksAndDropsFramesUntilItFits() async throws {
        let frames = Self.noise(8)
        let full = try #require(await AnimatedGIF.encode(frames, delay: 0.1, maxBytes: 10_000_000))

        let budget = full.count / 2
        let smaller = try #require(await AnimatedGIF.encode(frames, delay: 0.1, maxBytes: budget))

        #expect(smaller.count <= budget)
        #expect(Self.pixelWidth(smaller) < 160 || Self.frameCount(smaller) < 8)
        #expect(Self.frameCount(smaller) >= 2, "still moves")
    }

    @Test func givesUpWhenEvenTheSmallestIsTooBig() async {
        #expect(await AnimatedGIF.encode(Self.noise(8), delay: 0.1, maxBytes: 500) == nil, "the caller posts the still PNG")
    }

    // MARK: One at a time

    @Test @MainActor func drawsOneSlideAtATime() async {
        let queue = RenderQueue()
        var running = 0
        var most = 0
        var order: [Int] = []
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<4 {
                group.addTask { @MainActor in
                    await queue.run {
                        running += 1
                        most = max(most, running)
                        try? await Task.sleep(for: .milliseconds(20))
                        order.append(index)
                        running -= 1
                    }
                }
            }
        }
        #expect(most == 1)
        #expect(order.count == 4)
    }

    @Test @MainActor func handsBackWhatItDrew() async {
        let queue = RenderQueue()
        #expect(await queue.run { 42 } == 42)
        #expect(await queue.run { "next" } == "next", "free again after the first")
    }
}
