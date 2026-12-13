import AVFoundation
import AppKit
import Foundation

/// Downloads the GIFs the show plays once and keeps them on disk next to the archives, so the stage plays them
/// smoothly and a posted slide can draw them. A GIF whose file link isn't known up front is found by fetching a
/// message that posted it again (its links are fresh then). Media servers get no bot token.
nonisolated struct GIFCache: Sendable {
    typealias FetchMessage = @Sendable (_ channelID: String, _ messageID: String) async throws -> DiscordMessage
    /// A video's first frame as PNG bytes, for the posted slide (which can't draw a playing video).
    typealias MakeStill = @Sendable (_ video: URL) async -> Data?

    let directory: URL
    var transport: HTTPTransport = URLSessionTransport()
    /// Nil without a bot token: only GIFs with a direct link can be downloaded.
    var fetchMessage: FetchMessage?
    var makeStill: MakeStill = { _ in nil }

    static let standardDirectory = ArchiveStore.standard.directory.appending(path: "GIFs")

    /// Extensions a cached file can have, videos first.
    private static let extensions = ["mp4", "webm", "mov", "m4v", "gif", "png", "webp", "jpg", "jpeg"]

    /// A file name for a GIF key: the key's letters and digits (anything else becomes "-", so it can't leave the folder),
    /// cut to 60 characters, plus a stable hash of the whole key so two keys never share a file.
    static func fileStem(for key: String) -> String {
        let safe = key.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") ? $0 : "-" }
        // FNV-1a: unlike `hashValue`, the same on every launch.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(safe.prefix(60)) + "-" + String(hash, radix: 16)
    }

    /// Where a GIF downloaded from `mediaURL` is kept: its stem plus the media's extension (".gif" when it has none).
    func fileURL(for ref: GIFRef, mediaURL: URL) -> URL {
        let found = mediaURL.pathExtension.lowercased()
        let ext = Self.extensions.contains(found) ? found : "gif"
        return directory.appending(path: Self.fileStem(for: ref.key) + "." + ext)
    }

    /// The GIF's file if it's already downloaded.
    func cachedFile(for ref: GIFRef) -> URL? {
        let stem = Self.fileStem(for: ref.key)
        return Self.extensions.lazy
            .map { directory.appending(path: stem + "." + $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// What a posted slide draws for the GIF: a video's saved first frame, or the image itself (a GIF's first frame).
    /// Nil until it's downloaded.
    func stillFile(for ref: GIFRef) -> URL? {
        guard let file = cachedFile(for: ref) else { return nil }
        return GIFMedia.Kind(url: file) == .video ? stillURL(forStem: Self.fileStem(for: ref.key)) : file
    }

    private func stillURL(forStem stem: String) -> URL {
        directory.appending(path: stem + "-still.png")
    }

    /// The GIF's file, from disk if cached, else downloaded and cached. Nil when it can't be found or downloaded;
    /// failures aren't remembered, so the next call tries again.
    @concurrent func media(for ref: GIFRef) async -> URL? {
        if let cached = cachedFile(for: ref) {
            await saveStillIfNeeded(for: cached, ref: ref)
            return cached
        }
        guard let url = await resolve(ref),
              let (data, response) = try? await transport.data(for: URLRequest(url: url)),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        let file = fileURL(for: ref, mediaURL: url)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            return nil
        }
        await saveStillIfNeeded(for: file, ref: ref)
        return file
    }

    /// Downloads every GIF that isn't cached yet, one at a time so Discord isn't asked for many messages at once,
    /// telling `onEvent` how many need downloading and then how each went. Cached ones aren't counted (they're still
    /// passed through `media(for:)`, which saves a video's missing still).
    @concurrent func prefetch(_ refs: [GIFRef], onEvent: @Sendable (DownloadEvent) async -> Void = { _ in }) async {
        var seen = Set<GIFRef>()
        let unique = refs.filter { seen.insert($0).inserted }
        let missing = Set(unique.filter { cachedFile(for: $0) == nil })
        await onEvent(.started(total: missing.count))
        for ref in unique {
            if Task.isCancelled { return }
            let file = await media(for: ref)
            if missing.contains(ref) { await onEvent(.item(succeeded: file != nil)) }
        }
    }

    /// The GIF's playable link: straight from its key or link when possible, else from the first message
    /// that still has it.
    private func resolve(_ ref: GIFRef) async -> URL? {
        if let direct = GIFMedia.directURL(for: ref) { return direct }
        guard let fetchMessage else { return nil }
        for source in ref.sources {
            guard let message = try? await fetchMessage(source.channelID, source.messageID) else { continue }
            if let url = GIFMedia.mediaURL(for: ref, in: message) { return url }
        }
        return nil
    }

    private func saveStillIfNeeded(for file: URL, ref: GIFRef) async {
        guard GIFMedia.Kind(url: file) == .video else { return }
        let still = stillURL(forStem: Self.fileStem(for: ref.key))
        guard !FileManager.default.fileExists(atPath: still.path), let data = await makeStill(file) else { return }
        try? data.write(to: still, options: .atomic)
    }
}

nonisolated extension GIFCache {
    /// A video's first frame as PNG, via AVFoundation.
    static let videoStill: MakeStill = { video in
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.appliesPreferredTrackTransform = true
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        return NSBitmapImageRep(cgImage: frame.image).representation(using: .png, properties: [:])
    }
}
