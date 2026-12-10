import SwiftUI

/// Twemoji artwork read from the app bundle, once per file and size. Loads synchronously, so ImageRenderer
/// slides include it and long lists scroll without a flicker.
enum TwemojiImages {
    private static var images: [String: NSImage] = [:]

    /// The artwork for one file, drawn `side` points square. The SVG stays vector, so any size is sharp.
    static func image(file: String, side: CGFloat) -> NSImage? {
        let key = "\(file)@\(side)"
        if let image = images[key] { return image }
        guard let url = Twemoji.bundled.url(forFile: file), let original = NSImage(contentsOf: url),
              let image = original.copy() as? NSImage else { return nil }
        image.size = NSSize(width: side, height: side)
        images[key] = image
        return image
    }
}

/// One emoji drawn as Discord's artwork, `size` points square. Falls back to the system glyph when there's
/// no artwork, and to text with inline artwork for anything longer, like "🔥🔥" or ":pog:".
struct EmojiImage: View {
    let emoji: String
    let size: CGFloat

    init(_ emoji: String, size: CGFloat) {
        self.emoji = emoji
        self.size = size
    }

    var body: some View {
        let trimmed = emoji.trimmingCharacters(in: .whitespaces)
        if trimmed.count == 1, let character = trimmed.first, let file = Twemoji.bundled.file(for: character),
           let image = TwemojiImages.image(file: file, side: size) {
            Image(nsImage: image)
                .resizable()
                .frame(width: size, height: size)
                .accessibilityLabel(trimmed)
        } else {
            Text(twemoji: trimmed, size: size / Text.twemojiScale)
                .font(.system(size: size / Text.twemojiScale))
        }
    }
}

extension Text {
    /// How much bigger than the font an inline emoji is drawn, about as big as the system's emoji glyphs.
    static let twemojiScale: CGFloat = 1.2

    /// Text with its emoji drawn as Discord's artwork, sized for a font of `size` points.
    /// Pass the same size the text's font uses. Emoji without artwork, and custom server emoji, stay as text.
    init(twemoji string: String, size: CGFloat = NSFont.systemFontSize) {
        let side = (size * Self.twemojiScale).rounded()
        self = Twemoji.bundled.segments(string).reduce(Text(verbatim: "")) { text, segment in
            switch segment {
            case .text(let run):
                return Text("\(text)\(Text(verbatim: run))")
            case .emoji(let character, let file):
                guard let image = TwemojiImages.image(file: file, side: side) else {
                    return Text("\(text)\(Text(verbatim: String(character)))")
                }
                // Drop the art below the baseline the way emoji glyphs sit, so it centers on the letters.
                let emoji = Text(Image(nsImage: image)).baselineOffset(-size * 0.2).accessibilityLabel(String(character))
                return Text("\(text)\(emoji)")
            }
        }
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 16) {
            ForEach(["🏆", "❤️", "👍🏽", "🏳️‍🌈", "👩‍💻", "#️⃣", "🇺🇸", "🔞"], id: \.self) { EmojiImage($0, size: 64) }
        }
        Text(twemoji: "Certified Yapper 🗣️ goes to Sam 🔥🔥 <:pog:123> ™", size: 28).font(.system(size: 28))
        Text(twemoji: "😂 Easiest Audience")
    }
    .padding()
}
