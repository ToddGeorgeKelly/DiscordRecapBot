import SwiftUI

/// A person's `!recap` slide, drawn at a fixed 1920×1080 in the stage's style. Left: who they are, the awards they won,
/// their most-liked message, and their favorite emoji and GIF. Right: their best ranks. Sections with nothing in them
/// are left out, so a quiet member's slide still looks finished. Behind it all: their banner, fading into their profile color.
struct RecapSlideView: View {
    static let size = StageView.size
    /// Ways to lay out the left column, roomiest first: how many award chips show before "+N more",
    /// and how many lines the quote gets (0 drops it). The first that fits is used.
    private static let leftLayouts: [(chips: Int, quoteLines: Int)] = [(6, 4), (6, 3), (4, 3), (4, 2), (2, 2), (2, 0)]

    let recap: PersonalRecap
    /// Set on the Recaps page: a favorite GIF with others to pick from gets a badge and opens the host's picker when clicked.
    /// Posted slides leave it nil, so they never show the badge.
    var onPickGIF: (() -> Void)? = nil
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @Environment(\.snapshotMotion) private var motion
    @Environment(\.animatesProfileArt) private var animates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 56) {
            ViewThatFits(in: .vertical) {
                ForEach(Self.leftLayouts.indices, id: \.self) { index in
                    let layout = Self.leftLayouts[index]
                    leftColumn(chips: layout.chips, quoteLines: layout.quoteLines)
                        .frame(width: 760, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            RecapRanks(ranks: recap.ranks)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(64)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            RecapBackdrop(backdrop: ProfileBackdrop(art: avatars.art(userID: recap.userID), animates: animates,
                                                    isSnapshot: isSnapshot, reduceMotion: reduceMotion,
                                                    isProfilePending: avatars.isProfilePending(userID: recap.userID),
                                                    postsMotion: motion != nil))
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func leftColumn(chips: Int, quoteLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            RecapHeader(recap: recap)
            if !recap.awards.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    RecapSectionLabel("AWARDS WON")
                    FlowLayout(spacing: 14, centered: false) {
                        ForEach(recap.awards.prefix(chips)) { RecapAwardChip(award: $0) }
                        if recap.awards.count > chips {
                            RecapMoreChip(count: recap.awards.count - chips)
                        }
                    }
                }
            }
            if let message = recap.likedMessage, quoteLines > 0 {
                VStack(alignment: .leading, spacing: 16) {
                    RecapSectionLabel("MOST-LIKED MESSAGE")
                    RecapQuote(message: message, countLabel: recap.likeCountLabel, lineLimit: quoteLines)
                }
            }
            Spacer(minLength: 0)
            RecapFavorites(favorites: recap.favorites, onPickGIF: onPickGIF)
        }
    }
}

/// The banner over the whole slide, aspect-filled, with a light fade into their profile color that starts low,
/// so the top of the banner shows and the color builds behind the stats. No banner: their color, with the same fade.
private struct RecapBackdrop: View {
    let backdrop: ProfileBackdrop

    var body: some View {
        let fade = Color(backdrop.fade)
        ProfileBannerView(backdrop: backdrop)
            .overlay {
                // A pale profile color with no banner is dimmed so white text on it still reads.
                if backdrop.still == nil, backdrop.isLight { Color.black.opacity(0.3) }
            }
            .overlay {
                LinearGradient(stops: [.init(color: fade.opacity(0), location: 0.3),
                                       .init(color: fade.opacity(0.45), location: 0.6),
                                       .init(color: fade.opacity(0.8), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                // A soft shade at the very top behind the name, and a little at the bottom for depth.
                LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .clear, location: 0.35),
                                       .init(color: .clear, location: 0.75), .init(color: .black.opacity(0.25), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
    }
}

/// The dark glass behind the slide's cards, so they read over any banner.
private extension View {
    func recapCard(cornerRadius: CGFloat) -> some View {
        background(.black.opacity(0.45), in: .rect(cornerRadius: cornerRadius))
    }
}

private struct RecapSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .bold))
            .tracking(2)
            .foregroundStyle(.white.opacity(0.8))
            .shadow(color: .black.opacity(0.8), radius: 4)
    }
}

/// Avatar, "<Name>'s 2026", and "in <server>".
private struct RecapHeader: View {
    let recap: PersonalRecap

    var body: some View {
        HStack(spacing: 28) {
            AvatarCircle(userID: recap.userID, name: recap.name, colorID: recap.userID, size: 130)
                .overlay { Circle().strokeBorder(.yellow, lineWidth: 6) }
                .shadow(color: .yellow.opacity(0.4), radius: 20)
                // Their top emoji in a chat bubble, always up on the slide.
                .emojiBubbles(recap.emojiBubble.map { [$0] } ?? [], avatarSize: 130, hugsCorner: true)
                .environment(\.showsEmojiBubbles, true)
                .zIndex(1)
            VStack(alignment: .leading, spacing: 6) {
                Text(twemoji: "\(recap.name)'s 2026", size: 68)
                    .font(.system(size: 68, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.7), radius: 10)
                Text(twemoji: "in \(recap.serverName)", size: 32)
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .black.opacity(0.8), radius: 6)
            }
        }
    }
}

private struct RecapAwardChip: View {
    let award: PersonalRecap.WonAward

    var body: some View {
        HStack(spacing: 12) {
            EmojiImage(award.emoji, size: 30)
            Text(twemoji: award.name, size: 26)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.yellow)
                .lineLimit(1)
            if let shared {
                Text(twemoji: shared, size: 20)
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 700, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(.yellow.opacity(0.12), in: .capsule)
        .background(.black.opacity(0.5), in: .capsule)
        .overlay { Capsule().strokeBorder(.yellow.opacity(0.6), lineWidth: 2) }
    }

    /// "with Bob", or "with 3 others" for a big tie.
    private var shared: String? {
        switch award.sharedWith.count {
        case 0: nil
        case 1: "with \(award.sharedWith[0])"
        default: "with \(award.sharedWith.count) others"
        }
    }
}

private struct RecapMoreChip: View {
    let count: Int

    var body: some View {
        Text("+\(count) more")
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.black.opacity(0.45), in: .capsule)
    }
}

/// The most-liked message in a quote card, with its top reaction and count.
private struct RecapQuote: View {
    let message: LikedMessage
    let countLabel: String
    let lineLimit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The picture sits beside its caption and is about as tall as the quote's lines would be, so the layouts still fit.
            LikedMessageContent(message: message, maxImageHeight: CGFloat(lineLimit) * 40, maxImageWidth: 320, captionBeside: true,
                                badgeSize: 22, cornerRadius: 14, spacing: 20) { text, isCaption in
                Text(twemoji: "“\(text)”", size: 30)
                    .font(.system(size: 30, weight: .semibold))
                    .lineLimit(lineLimit)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                if let top = message.topReaction {
                    EmojiImage(top, size: 36)
                }
                Text(countLabel)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.yellow)
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recapCard(cornerRadius: 26)
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.yellow.opacity(0.5), lineWidth: 3) }
    }
}

/// A favorite emoji: a server emoji's image from the avatar cache (read straight from disk in a snapshot), or Twemoji
/// artwork. Shows the `:name:` text until a server emoji's image loads, and keeps it if there's no cache or the download fails.
struct RecapEmoji: View {
    let label: String
    let custom: CustomEmoji?
    let size: CGFloat
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.stageIsSnapshot) private var isSnapshot
    @State private var loaded: NSImage?

    var body: some View {
        Group {
            if let image = loaded ?? (isSnapshot ? custom.flatMap { avatars.cachedImage($0.cdnImage) } : nil) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * 1.2, height: size * 1.2)
                    .accessibilityLabel(label)
            } else {
                EmojiImage(label, size: size)
            }
        }
        .task(id: custom) {
            loaded = nil
            guard !isSnapshot, let custom, let cache = avatars.cache,
                  let data = await cache.imageData(for: custom.cdnImage) else { return }
            loaded = NSImage(data: data)
        }
    }
}

/// Top emoji and top GIF, side by side. Draws nothing when there's neither.
private struct RecapFavorites: View {
    let favorites: PersonalRecap.Favorites
    var onPickGIF: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            if let emoji = favorites.emoji {
                VStack(spacing: 10) {
                    RecapSectionLabel("TOP EMOJI")
                    RecapEmoji(label: emoji, custom: favorites.customEmoji, size: 100)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .frame(width: 200, height: 135)
                    Text(times(favorites.emojiCount))
                        .font(.system(size: 24))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            if let gif = favorites.gif {
                VStack(spacing: 10) {
                    RecapSectionLabel("TOP GIF")
                    gifTile(gif)
                    // Only the GIF's name is shortened to fit; "Crowd favorite · 7 reactions" always reads in full.
                    HStack(spacing: 0) {
                        Text(gif.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(" · \(favorites.gifDetail)")
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: 400)
                }
            }
        }
    }

    @ViewBuilder
    private func gifTile(_ gif: GIFRef) -> some View {
        let tile = StageGIF(ref: gif, width: 240, height: 135)
            .clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.yellow, lineWidth: 4) }
        if let onPickGIF, let badge = favorites.gifPickBadge {
            Button(action: onPickGIF) {
                tile.overlay(alignment: .bottom) {
                    Text(badge)
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.75), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1.5) }
                        .padding(.bottom, 8)
                }
            }
            .buttonStyle(.plain)
            .help("Click to pick which of their GIFs is their favorite.")
        } else {
            tile
        }
    }

    private func times(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "time" : "times")"
    }
}

/// BEST RANKS: up to 12 cards in two columns. Fewer ranks get taller cards so the column stays full.
private struct RecapRanks: View {
    let ranks: [PersonalRecap.Rank]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !ranks.isEmpty {
                RecapSectionLabel("BEST RANKS")
                let rows = (ranks.count + 1) / 2
                let height: CGFloat = rows >= 6 ? 132 : rows >= 4 ? 180 : 200
                Grid(horizontalSpacing: 18, verticalSpacing: 18) {
                    ForEach(0..<rows, id: \.self) { row in
                        GridRow {
                            RecapRankCard(rank: ranks[row * 2], height: height)
                            if row * 2 + 1 < ranks.count {
                                RecapRankCard(rank: ranks[row * 2 + 1], height: height)
                            } else {
                                Color.clear.frame(height: height)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct RecapRankCard: View {
    let rank: PersonalRecap.Rank
    let height: CGFloat

    var body: some View {
        let big = height > 150
        HStack(spacing: 18) {
            VStack(spacing: 2) {
                Text("\(rank.rank)\(MostsCard.ordinalSuffix(rank.rank))")
                    .font(.system(size: big ? 56 : 44, weight: .heavy, design: .rounded))
                    .foregroundStyle(Self.color(for: rank.rank))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("of \(rank.entrants)")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(width: big ? 120 : 100)
            VStack(alignment: .leading, spacing: 6) {
                Text(twemoji: "\(rank.emoji) \(rank.title)", size: big ? 30 : 26)
                    .font(.system(size: big ? 30 : 26, weight: .semibold))
                    // A short card with a share has room for one line of title.
                    .lineLimit(rank.share == nil && rank.rate == nil || big ? 2 : 1)
                    .minimumScaleFactor(0.8)
                Text(rank.value)
                    .font(.system(size: big ? 26 : 22))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let rate = rank.rate {
                    // A rate rank's value already reads "53% of their messages"; under it, the raw count.
                    Text(rate.detailText)
                        .font(.system(size: big ? 15 : 13))
                        .foregroundStyle(.white.opacity(0.38))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else if let share = rank.share {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(twemoji: share.percentText, size: big ? 20 : 18)
                            .font(.system(size: big ? 20 : 18, weight: .semibold))
                            .foregroundStyle(Self.color(for: rank.rank).opacity(0.85))
                        Text(share.outOfText)
                            .font(.system(size: big ? 15 : 13))
                            .foregroundStyle(.white.opacity(0.38))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        .background(.white.opacity(rank.rank <= 3 ? 0.06 : 0.02), in: .rect(cornerRadius: 20))
        .recapCard(cornerRadius: 20)
        .overlay {
            if rank.rank <= 3 {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Self.color(for: rank.rank).opacity(0.5), lineWidth: 2)
            }
        }
    }

    /// Gold, silver, and bronze for the podium.
    static func color(for rank: Int) -> Color {
        switch rank {
        case 1: .yellow
        case 2: Color(white: 0.82)
        case 3: .orange
        default: .white.opacity(0.7)
        }
    }
}

/// Sample recaps for previews.
enum RecapPreviewData {
    static let full: PersonalRecap = {
        var recap = PersonalRecap(userID: "max", name: "Maximilian Fairweather-Montgomery", serverName: "The Group Chat")
        recap.awards = [
            .init(id: "yapper", emoji: "🗣️", name: "Certified Yapper"),
            .init(id: "night_owl", emoji: "🦉", name: "Night Owl", sharedWith: ["Bob"]),
            .init(id: "duo", emoji: "💞", name: "Server Couple of the Year", sharedWith: ["Alice"]),
        ]
        // Emoji, title, rank, entrants, value, and the share's value, total, and phrase (nil for no share).
        let ranks: [(String, String, Int, Int, String, (Double, Double, String)?)] = [
            ("🗣️", "Messages sent", 1, 42, "18,402", (18_402, 108_250, "of all messages")),
            ("🦉", "Night owl", 1, 37, "3,911", (3_911, 9_120, "of all late-night messages")),
            ("⭐", "Reactions received", 2, 40, "6,207", (6_207, 51_880, "of all reactions")),
            ("💌", "Got @'d", 2, 41, "1,140", (1_140, 12_519, "of all @mentions")),
            ("📼", "GIFs posted", 3, 30, "812", (812, 7_402, "of all GIFs")),
            ("🔥", "Longest daily streak", 4, 42, "96 days", nil),
            ("📜", "Average message length", 7, 28, "84.2 characters", nil),
        ]
        recap.ranks = ranks.map { rank in
            .init(boardID: rank.1, emoji: rank.0, title: rank.1, rank: rank.2, entrants: rank.3, value: rank.4,
                  share: rank.5.map { ShareOfTotal.Share(value: $0.0, total: $0.1, phrase: $0.2) })
        }
        recap.likedMessage = LikedMessage(
            id: "2", channelID: "general", authorID: "max", authorName: recap.name, timestamp: .now,
            quote: "I just want to say I love this server and every single one of you, even @Bob who keeps stealing my fries at lunch. Happy new year everyone, here's to another twelve months of chaos, memes, and the worst puns known to humankind 🎉",
            likes: 73, topReaction: "❤️")
        recap.likeCountLabel = "73 reactions"
        recap.favorites = .init(emoji: "😭", emojiCount: 2114, gif: StagePreviewData.catGIF, gifCount: 41)
        return recap
    }()

    /// Someone quiet: no awards, no liked message, a couple of ranks.
    static let quiet: PersonalRecap = {
        var recap = PersonalRecap(userID: "dana", name: "Dana", serverName: "The Group Chat")
        recap.ranks = [.init(boardID: "pins", emoji: "📌", title: "Messages pinned", rank: 3, entrants: 12, value: "2",
                             share: ShareOfTotal.Share(value: 2, total: 31, phrase: "of all pins")),
                       .init(boardID: "words", emoji: "📝", title: "Words typed", rank: 18, entrants: 40, value: "1,204")]
        recap.favorites = .init(emoji: "👍", emojiCount: 12)
        return recap
    }()
}

#Preview("Recap slide") {
    RecapSlideView(recap: RecapPreviewData.full)
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1920, height: 1080)
}

#Preview("Recap slide, liked message with pictures, as posted") {
    RecapSlideView(recap: RecapPreviewData.full)
        .environment(\.stageAvatars, StageAvatars(likedImages: LikesPreviewData.likedImages))
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

extension RecapPreviewData {
    /// The full sample recap with all 12 ranks, so the short cards have to fit a share.
    static let twelveRanks: PersonalRecap = {
        var recap = full
        let more: [(String, String, Int, Int, String, Double, Double, String)] = [
            ("📝", "Words typed", 4, 42, "201,550", 201_550, 1_402_300, "of all words"),
            ("❓", "Asks Too Many Questions", 5, 39, "1,022", 1_022, 14_880, "of all questions"),
            ("😂", "Laugh track", 5, 41, "2,310", 2_310, 19_004, "of all laughs"),
            ("🔤", "Accidental pangrams", 6, 9, "1", 1, 14, "of all pangrams"),
            ("😏", "Nice.", 8, 22, "3", 3, 2_410, "of all 69s and 420s"),
        ]
        recap.ranks += more.map { rank in
            .init(boardID: rank.1, emoji: rank.0, title: rank.1, rank: rank.2, entrants: rank.3, value: rank.4,
                  share: ShareOfTotal.Share(value: rank.5, total: rank.6, phrase: rank.7))
        }
        return recap
    }()
}

#Preview("Recap slide, twelve ranks") {
    RecapSlideView(recap: RecapPreviewData.twelveRanks)
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1920, height: 1080)
}

extension RecapPreviewData {
    /// The twelve-rank recap scored per message: Night owl and GIFs posted are rate ranks.
    static let perMessage: PersonalRecap = {
        var recap = twelveRanks
        let rates: [String: RateBoard.Row] = [
            "Night owl": RateBoard.Row(id: "max", label: "Max", people: ["max"], rate: 0.21, numerator: 3_911, denominator: 18_402,
                                       display: .percentOfMessages, unit: RateBoard.Unit(one: "message", many: "messages")),
            "Got @'d": RateBoard.Row(id: "max", label: "Max", people: ["max"], rate: 1.4, numerator: 1_140, denominator: 814,
                                     display: .perMessage, unit: RateBoard.Unit(one: "@mention", many: "@mentions")),
        ]
        recap.ranks = recap.ranks.map { rank in
            guard let rate = rates[rank.boardID] else { return rank }
            var rated = rank
            rated.rate = rate
            rated.share = nil
            rated.value = "\(rate.valueText) \(rate.captionText)"
            return rated
        }
        return recap
    }()
}

#Preview("Recap slide, per message ranks") {
    RecapSlideView(recap: RecapPreviewData.perMessage)
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1920, height: 1080)
}

#Preview("Recap slide, quiet member") {
    RecapSlideView(recap: RecapPreviewData.quiet)
        .frame(width: 1920, height: 1080)
}

extension RecapPreviewData {
    /// The full sample recap as someone in `StagePreviewData.bannerAvatars`.
    static func full(as userID: String, name: String) -> PersonalRecap {
        var recap = full
        recap.userID = userID
        recap.name = name
        return recap
    }
}

#Preview("Recap slide, banner") {
    RecapSlideView(recap: RecapPreviewData.full(as: "alice", name: "Alice"))
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .environment(\.stageAvatars, StagePreviewData.bannerAvatars)
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}

#Preview("Recap slide, pale color, no banner") {
    RecapSlideView(recap: RecapPreviewData.full(as: "bob", name: "Bob"))
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .environment(\.stageAvatars, StagePreviewData.bannerAvatars)
        .environment(\.stageIsSnapshot, true)
        .frame(width: 1920, height: 1080)
}
