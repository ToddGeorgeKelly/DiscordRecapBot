import Foundation

/// Spots the accidental wordplay behind the pangram, palindrome, keyboard smash,
/// Nice., and Jinx! awards. Each check looks at one message's text.
nonisolated enum Wordplay {

    private static let alphabet = Set("abcdefghijklmnopqrstuvwxyz")
    private static let homeRow = Set("asdfghjkl;")
    /// Pairs of home-row keys that show up in real words made only of home-row letters
    /// ("flasks", "salads", "haggadah"). Any other pair of different home-row consonants
    /// ("sd", "jf", "kd"…) is something only a keyboard smash types.
    private static let wordlikePairs: Set<String> = [
        "sh", "sk", "sl", "ds", "ks", "ls", "fs", "gs", "hs", "ld", "lf", "lk", "gh", "gl", "fl", "gf", "dg",
    ]
    /// Links, mentions, channels, and custom emoji, whose numbers aren't something anyone typed.
    private static let linksAndTagsPattern = /https?:\/\/\S+|<[^<>\s]*>/

    /// Uses every letter from a to z at least once, ignoring case.
    static func isPangram(_ text: String) -> Bool {
        alphabet.isSubset(of: Set(text.lowercased()))
    }

    /// Three or more words whose letters read the same backward, like "never odd or even".
    /// One word said over and over ("wow wow wow") doesn't count.
    static func isPalindrome(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard words.count >= 3, Set(words).count > 1 else { return false }
        let letters = text.lowercased().filter { alphabet.contains($0) }
        return !letters.isEmpty && letters == String(letters.reversed())
    }

    /// A whole message that's one run of 6+ home-row keys ("asdfjkl", "jfkdlsjf") containing
    /// at least one pair of keys real words never put side by side.
    static func isKeyboardSmash(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard token.count >= 6, token.allSatisfy(homeRow.contains) else { return false }
        return zip(token, token.dropFirst()).contains { first, second in
            first != second && !"a;".contains(first) && !"a;".contains(second)
                && !wordlikePairs.contains(String([first, second]))
        }
    }

    /// Has a 69 or 420 standing on its own, not inside a bigger number ("6969", "1420", "0.69"),
    /// a link, a mention, or a custom emoji's ID.
    static func isNice(_ text: String) -> Bool {
        let numbers = text.replacing(linksAndTagsPattern, with: " ")
            .split { !($0.isASCII && $0.isNumber) && $0 != "." && $0 != "," }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,")) }
        return numbers.contains("69") || numbers.contains("420")
    }

    /// The message as it counts for a jinx: lowercased, spaces collapsed, trailing punctuation dropped.
    /// Nil when nothing is left, e.g. an attachment with no text.
    static func jinxText(_ text: String) -> String? {
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while let last = words.last, last.isPunctuation || last == " " { words.removeLast() }
        return words.isEmpty ? nil : words
    }
}
