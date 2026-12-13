import CoreGraphics
import SwiftUI

extension EnvironmentValues {
    /// Set while a posted slide is drawn as an animated GIF. Nil for the live stage and for still posts.
    @Entry var snapshotMotion: SnapshotMotion?
}

/// The moment a frame of a moving posted slide is drawn at, and the decoded frames of each moving picture in it. Each
/// moving piece (a GIF, a liked GIF, an animated banner or frame) asks for its frame here; asking also tells the
/// renderer what moves, so its first pass (with no frames yet, every piece still) finds them.
final class SnapshotMotion {
    /// Seconds from the start of the GIF.
    var time: Double = 0
    var frames: [URL: GIFFrames] = [:]
    /// The moving pictures' files asked for so far, in order.
    private(set) var files: [URL] = []

    /// The picture in `file` at `time`, or nil to draw the still (no file, or its frames aren't loaded).
    func frame(for file: URL?) -> CGImage? {
        guard let file else { return nil }
        if !files.contains(file) { files.append(file) }
        guard let frames = frames[file] else { return nil }
        return frames.images[frames.index(at: time)]
    }

    /// The frames of each file that really moves (more than one frame), decoded off the main actor.
    static func load(_ files: [URL]) async -> [URL: GIFFrames] {
        var loaded: [URL: GIFFrames] = [:]
        for file in files {
            if let frames = await GIFFrames.load(file), frames.images.count > 1 { loaded[file] = frames }
        }
        return loaded
    }
}
