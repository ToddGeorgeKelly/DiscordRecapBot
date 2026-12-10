import Foundation

/// Discord's emoji artwork, Twemoji, bundled in the app as SVGs in `Twemoji.bundle` so emoji look the same
/// here as in Discord, offline too. Matches an emoji to its file and splits text into words and emoji.
nonisolated struct Twemoji: Sendable {
    /// The artwork's file names, without ".svg".
    let files: Set<String>
    /// Where the SVGs are. Nil when there's no folder, as in tests with a made-up set.
    let directory: URL?

    init(files: Set<String>, directory: URL? = nil) {
        self.files = files
        self.directory = directory
    }

    /// The set bundled in the app.
    static let bundled: Twemoji = {
        guard let directory = Bundle.main.url(forResource: "Twemoji", withExtension: "bundle"),
              let contents = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        else { return Twemoji(files: []) }
        let files = contents.filter { $0.hasSuffix(".svg") }.map { String($0.dropLast(4)) }
        return Twemoji(files: Set(files), directory: directory)
    }()

    private static let variationSelector: Unicode.Scalar = "\u{FE0F}"
    private static let textSelector: Unicode.Scalar = "\u{FE0E}"
    private static let zwj: Unicode.Scalar = "\u{200D}"
    private static let keycap: Unicode.Scalar = "\u{20E3}"
    /// Emoji in Unicode that Discord leaves as plain text unless they're followed by U+FE0F.
    private static let textSymbols: Set<Unicode.Scalar> = ["\u{A9}", "\u{AE}", "\u{2122}"]

    /// Twemoji's name for an emoji: its codepoints in lowercase hex joined with "-", leaving out U+FE0F
    /// unless the emoji is a ZWJ sequence. Nil for anything that isn't an emoji, like letters, digits, "#", or "™".
    static func name(for emoji: Character) -> String? {
        let scalars = Array(emoji.unicodeScalars)
        guard isEmoji(scalars) else { return nil }
        let kept = scalars.contains(zwj) ? scalars : scalars.filter { $0 != variationSelector }
        return kept.map { String($0.value, radix: 16) }.joined(separator: "-")
    }

    private static func isEmoji(_ scalars: [Unicode.Scalar]) -> Bool {
        guard let first = scalars.first, !scalars.contains(textSelector) else { return false }
        if scalars.contains(where: { $0 == variationSelector || $0 == zwj || $0 == keycap || $0.properties.isEmojiPresentation }) {
            return true
        }
        // A lone emoji that shows as text by default, like ❤ or ☺, still shows as an emoji in Discord.
        return scalars.count == 1 && first.properties.isEmoji && !first.isASCII && !textSymbols.contains(first)
    }

    /// The artwork's file name for an emoji, or nil when it isn't an emoji or the set has no art for it.
    func file(for emoji: Character) -> String? {
        guard let name = Self.name(for: emoji) else { return nil }
        if files.contains(name) { return name }
        // Some ZWJ sequences (👁️‍🗨️) are named without the U+FE0Fs people type in them.
        let plain = name.replacing("-fe0f", with: "")
        return files.contains(plain) ? plain : nil
    }

    /// Where an artwork file is on disk.
    func url(forFile file: String) -> URL? {
        directory?.appending(path: file + ".svg")
    }

    /// A run of plain text, or one emoji that has artwork.
    enum Segment: Equatable, Sendable {
        case text(String)
        case emoji(Character, file: String)
    }

    /// Splits text into runs of plain text and the emoji in it that have artwork. Emoji without art,
    /// and custom server emoji like <:pog:123>, stay in the text.
    func segments(_ text: String) -> [Segment] {
        var segments: [Segment] = []
        var run = ""
        for character in text {
            if let file = file(for: character) {
                if !run.isEmpty { segments.append(.text(run)) }
                run = ""
                segments.append(.emoji(character, file: file))
            } else {
                run.append(character)
            }
        }
        if !run.isEmpty { segments.append(.text(run)) }
        return segments
    }
}
