import SwiftUI

/// A liked message's body: its picture (with a "+N" badge when it has more) and its text as a caption underneath (or
/// beside it, with `captionBeside`), or
/// just its quote when there's no picture to show. The picture comes from `stageAvatars.likedImages`, read straight from
/// disk in a snapshot and loaded in the background otherwise; until it loads, or when it can't, the quote shows
/// ("🖼️ An image" for a picture alone). `quote` styles the text; its flag is true when the text is a caption.
/// A GIF plays where `animatesProfileArt` is on (the stage), unless Reduce Motion is; elsewhere it's its first frame.
struct LikedMessageContent<Quote: View>: View {
    let message: LikedMessage
    let maxImageHeight: CGFloat
    var maxImageWidth: CGFloat = .infinity
    var captionBeside = false
    var badgeSize: CGFloat = 18
    var cornerRadius: CGFloat = 12
    var spacing: CGFloat = 12
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder let quote: (_ text: String, _ isCaption: Bool) -> Quote
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.animatesProfileArt) private var animates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded: LoadedLikedPicture?
    @State private var frames: GIFFrames?

    var body: some View {
        Group {
            if let picture = loaded ?? (isSnapshot ? LoadedLikedPicture(avatars.likedImages?.cached(for: message)) : nil) {
                let image = LikedPicture(picture: picture, frames: frames, frame: isSnapshot ? motion?.frame(for: picture.moving) : nil,
                                         maxWidth: maxImageWidth, maxHeight: maxImageHeight,
                                         badgeSize: badgeSize, cornerRadius: cornerRadius)
                let caption = message.caption(linkTitle: picture.title)
                if captionBeside {
                    HStack(alignment: .top, spacing: spacing) {
                        image
                        if let caption {
                            quote(caption, true)
                        }
                    }
                } else {
                    VStack(alignment: alignment, spacing: spacing) {
                        image
                        if let caption {
                            quote(caption, true)
                        }
                    }
                }
            } else {
                quote(message.quote, false)
            }
        }
        .task(id: [message.id, "\(animates && !reduceMotion)"]) {
            loaded = nil
            frames = nil
            guard !isSnapshot, message.mayHaveImage, let cache = avatars.likedImages else { return }
            let cached = await cache.image(for: message)
            loaded = LoadedLikedPicture(cached)
            guard animates, !reduceMotion, let moving = cached?.moving, let decoded = await GIFFrames.load(moving),
                  decoded.images.count > 1 else { return }
            frames = decoded
        }
    }
}

/// A liked message's picture read from the cache, how many more the message has, and a link preview's title.
struct LoadedLikedPicture: Equatable {
    var image: NSImage
    var moreCount: Int
    var title: String?
    /// The file whose frames play where the picture moves.
    var moving: URL?

    init?(_ cached: LikedImageCache.Cached?) {
        guard let cached, let image = NSImage(contentsOf: cached.file) else { return nil }
        self.image = image
        moreCount = cached.moreCount
        title = cached.title
        moving = cached.moving
    }
}

/// The picture itself, fitted into `maxWidth` × `maxHeight` (never bigger than it is, so a small one isn't blown up), with
/// a "+N" badge in its corner for the message's other pictures. Drawn at an exact size so the corners and badge sit on the
/// picture rather than on empty space beside it; shrinks in steps when its row is narrower than that.
private struct LikedPicture: View {
    let picture: LoadedLikedPicture
    /// A GIF's frames, played in place of the still once loaded.
    let frames: GIFFrames?
    /// A moving post's frame of the moment, drawn in place of the still.
    let frame: CGImage?
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let badgeSize: CGFloat
    let cornerRadius: CGFloat

    /// The biggest size with the picture's shape inside the limits.
    static func fittedSize(of size: CGSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = min(1, maxWidth / size.width, maxHeight / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    var body: some View {
        let fitted = Self.fittedSize(of: picture.image.size, maxWidth: maxWidth, maxHeight: maxHeight)
        ViewThatFits(in: .horizontal) {
            ForEach([1, 0.75, 0.5, 0.3], id: \.self) { step in
                sized(CGSize(width: fitted.width * step, height: fitted.height * step))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(picture.moreCount > 0 ? "Picture, \(picture.moreCount) more" : "Picture")
    }

    private func sized(_ size: CGSize) -> some View {
        Group {
            if let frames {
                // The video's frame may be a little off the still's shape; filling keeps the corners on the picture.
                AnimatedFrames(frames: frames, isPaused: false, contentMode: .fill)
            } else if let frame {
                Image(decorative: frame, scale: 1).resizable().scaledToFill()
            } else {
                Image(nsImage: picture.image)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay(alignment: .bottomTrailing) {
            if picture.moreCount > 0 {
                Text("+\(picture.moreCount)")
                    .font(.system(size: badgeSize, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, badgeSize * 0.6)
                    .padding(.vertical, badgeSize * 0.25)
                    .background(.black.opacity(0.65), in: .capsule)
                    .padding(badgeSize * 0.5)
                    .fixedSize()
            }
        }
    }
}
