import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DiscordRecapBot

/// Turning a downloaded GIF or MP4 into frames the stage animates.
struct GIFFramesTests {

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func image(width: Int, height: Int, gray: CGFloat) -> CGImage? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(gray: gray, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }

    @Test func picksTheFrameShowingAtATimeAndLoops() throws {
        let frame = try #require(Self.image(width: 2, height: 2, gray: 0.5))
        let frames = GIFFrames(images: [frame, frame, frame], delays: [0.125, 0.25, 0.125])

        #expect(frames.duration == 0.5)
        #expect(frames.index(at: 0) == 0)
        #expect(frames.index(at: 0.2) == 1)
        #expect(frames.index(at: 0.4) == 2)
        #expect(frames.index(at: 0.5) == 0)
        #expect(frames.index(at: 1.05) == 0)
        #expect(frames.index(at: 1.2) == 1)
    }

    @Test func readsAGIFsFramesAndDelaysShrinkingBigOnes() async throws {
        let file = directory.appending(path: "three.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, 3, nil))
        for (delay, gray) in [(0.1, 0.1), (0.05, 0.5), (0.01, 0.9)] {
            let frame = try #require(Self.image(width: 800, height: 400, gray: gray))
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, frame, properties)
        }
        #expect(CGImageDestinationFinalize(destination))

        let frames = try #require(await GIFFrames.load(file))

        #expect(frames.images.count == 3)
        #expect(frames.delays.map { ($0 * 100).rounded() / 100 } == [0.1, 0.05, 0.1], "a near-zero delay plays like a browser's 0.1 s")
        #expect(frames.images[0].width == GIFFrames.maxPixelSize)
        #expect(frames.images[0].height == GIFFrames.maxPixelSize / 2)
    }

    @Test func readsAnMP4sFramesAtAnEvenRate() async throws {
        let file = directory.appending(path: "clip.mp4")
        try await Self.writeVideo(to: file, frames: 30, fps: 30)

        let frames = try #require(await GIFFrames.load(file))

        #expect((12...16).contains(frames.images.count), "about one second at \(GIFFrames.videoFPS) fps")
        #expect(frames.delays.allSatisfy { abs($0 - 1 / GIFFrames.videoFPS) < 0.001 })
        #expect(frames.images[0].width == 320)
    }

    @Test func aFileThatIsntAGIFOrVideoHasNoFrames() async throws {
        let file = directory.appending(path: "junk.gif")
        try Data("not a gif".utf8).write(to: file)
        #expect(await GIFFrames.load(file) == nil)
        #expect(await GIFFrames.load(directory.appending(path: "missing.mp4")) == nil)
    }

    /// A short gray-to-white H.264 clip, 320×240.
    static func writeVideo(to url: URL, frames: Int, fps: Int32) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 240,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32ARGB, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(index * 255 / frames), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
