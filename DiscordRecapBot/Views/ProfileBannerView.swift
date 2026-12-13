import ImageIO
import os
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(_ rgb: ProfileBackdrop.RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// A person's banner covering whatever frame it's given (cropped to fill), on their profile color, which is all that
/// shows when they have no banner. Loaded from the cache in the background, or read straight from it in a snapshot.
/// The moving banner plays over the still once loaded, when `backdrop` allows it. A soft shimmer runs over the fill while
/// the banner downloads, or while their profile is still being fetched; never in a snapshot.
struct ProfileBannerView: View {
    let backdrop: ProfileBackdrop
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var still: NSImage?
    @State private var frames: GIFFrames?
    /// True while the still banner is coming from the network (not while it's read from disk).
    @State private var isDownloading = false

    var body: some View {
        Color(backdrop.fill)
            .overlay {
                if let frames {
                    AnimatedFrames(frames: frames, isPaused: reduceMotion, contentMode: .fill)
                } else if isSnapshot, let frame = motion?.frame(for: backdrop.moving.flatMap { avatars.cache?.fileURL(for: $0) }) {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else if let image = still ?? (isSnapshot ? backdrop.still.flatMap(avatars.cachedImage) : nil) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .overlay {
                if !isSnapshot, still == nil, backdrop.showsLoading(isDownloadingBanner: isDownloading) {
                    LoadingShimmer()
                        .transition(.opacity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: [backdrop.still, backdrop.moving]) {
                still = nil
                frames = nil
                isDownloading = false
                guard !isSnapshot, let cache = avatars.cache, let image = backdrop.still else { return }
                // Only a banner that isn't on disk yet shimmers, so cached ones don't flash.
                isDownloading = !FileManager.default.fileExists(atPath: cache.fileURL(for: image).path)
                // An animated banner's still is its most visible frame, not the GIF's first.
                let data = await cache.stillData(for: image)
                let decoded = data.flatMap(NSImage.init(data:))
                if let data, decoded == nil {
                    profileLog.error("banner won't decode: \(image.fileName, privacy: .public), \(data.count) bytes")
                }
                withAnimation(.easeIn(duration: 0.2)) {
                    still = decoded
                    isDownloading = false
                }
                guard let moving = backdrop.moving, let file = await cache.file(for: moving),
                      let loaded = await GIFFrames.load(file) else { return }
                frames = loaded
            }
    }
}

/// A soft band of light sweeping across, over a banner that's still loading. Holds still as a faint wash with
/// Reduce Motion on.
private struct LoadingShimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Color.white.opacity(0.06)
        } else {
            TimelineView(.animation) { timeline in
                // One sweep every 1.6 s, from fully left of the frame to fully right.
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                GeometryReader { proxy in
                    let band = max(proxy.size.width * 0.5, 80)
                    LinearGradient(colors: [.white.opacity(0), .white.opacity(0.14), .white.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: band)
                        .offset(x: -band + (proxy.size.width + band) * phase)
                }
            }
            .background(Color.white.opacity(0.04))
        }
    }
}

// MARK: Previews

#Preview("Banners loading") {
    // Alice's banner is still downloading (it never arrives in the preview); Bob's profile hasn't been fetched yet;
    // Carl's profile is in and has no banner, so his fill is final.
    let users = ["alice": ArchivedUser(id: "alice", displayName: "Alice", isBot: false),
                 "bob": ArchivedUser(id: "bob", displayName: "Bob", isBot: false),
                 "carl": ArchivedUser(id: "carl", displayName: "Carl", isBot: false)]
    let avatars = StageAvatars(guildID: "g", users: users,
                               profiles: ["alice": UserProfile(bannerHash: "loading", accentColor: 0x861FC0),
                                          "carl": UserProfile(accentColor: 0x2D6A4F)],
                               cache: AvatarCache(directory: FileManager.default.temporaryDirectory
                                   .appending(path: "DiscordRecapBot-preview-loading"), transport: NeverTransport()),
                               pendingProfileIDs: ["bob"])
    VStack(alignment: .leading, spacing: 8) {
        ForEach(["alice", "bob", "carl"], id: \.self) { id in
            RecapMemberRow(user: users[id]!)
        }
    }
    .padding()
    .frame(width: 260)
    .environment(\.stageAvatars, avatars)
}

/// A transport whose requests never finish, so a preview can show something mid-download.
nonisolated private struct NeverTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await Task.sleep(for: .seconds(3600))
        throw CancellationError()
    }
}

extension StagePreviewData {
    /// Alice has a banner and a purple profile color, Bob a pale yellow color and no banner, Carl neither;
    /// Alice's banner is drawn into a temporary cache (a sunset with hills).
    static var bannerAvatars: StageAvatars {
        let cache = AvatarCache(directory: FileManager.default.temporaryDirectory.appending(path: "DiscordRecapBot-preview-banners"))
        let users = ["alice": ArchivedUser(id: "alice", displayName: "Alice", isBot: false),
                     "bob": ArchivedUser(id: "bob", displayName: "Bob", isBot: false),
                     "carl": ArchivedUser(id: "carl", displayName: "Carl", isBot: false)]
        let profiles = ["alice": UserProfile(bannerHash: "preview_banner", accentColor: 0x861FC0),
                        "bob": UserProfile(accentColor: 0xFFE66D)]
        let avatars = StageAvatars(guildID: "g", users: users, profiles: profiles, cache: cache)
        try? FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        if let banner = avatars.art(userID: "alice")?.banner() {
            writeSampleBanner(to: cache.fileURL(for: banner))
        }
        return avatars
    }

    private static func writeSampleBanner(to file: URL) {
        let width = 1024, height = 361
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [CGColor(red: 1, green: 0.62, blue: 0.3, alpha: 1),
                                            CGColor(red: 0.45, green: 0.3, blue: 0.85, alpha: 1)] as CFArray,
                                   locations: [0, 1]) else { return }
        // Core Graphics draws from the bottom up: the warm horizon at the bottom, purple sky above.
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        context.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.55, alpha: 1))
        context.fillEllipse(in: CGRect(x: 640, y: 90, width: 150, height: 150))
        context.setFillColor(CGColor(red: 0.2, green: 0.12, blue: 0.35, alpha: 1))
        context.fillEllipse(in: CGRect(x: -200, y: -260, width: 900, height: 420))
        context.fillEllipse(in: CGRect(x: 450, y: -300, width: 900, height: 420))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
