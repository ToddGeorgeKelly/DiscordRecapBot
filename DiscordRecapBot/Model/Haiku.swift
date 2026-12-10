import Foundation

/// Spots messages that happen to be haikus: 17 syllables that split at word
/// boundaries into lines of 5, 7, and 5. Syllables are guessed from spelling,
/// so unusual words, slang, and names are sometimes miscounted.
nonisolated enum Haiku {

    /// A message that turned out to be a haiku, ready to show.
    struct Found: Identifiable, Hashable, Sendable {
        var id: String { messageID }
        var messageID: String
        var lines: [String]
        var author: String
        var authorID: String
        var channel: String
        var date: Date
    }

    /// The message split into its three lines, or nil when it isn't a haiku.
    /// Messages with links, mentions, custom emoji, or digits are skipped
    /// because there's no reliable way to say them out loud.
    static func lines(in text: String) -> [String]? {
        let targets = [5, 7, 5]
        var lines: [String] = []
        var line: [String] = []
        var count = 0
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            guard let syllables = syllables(in: word) else { return nil }
            // Once a line is full, the next spoken word starts the following line.
            if syllables > 0, count == targets[lines.count] {
                lines.append(line.joined(separator: " "))
                guard lines.count < targets.count else { return nil }
                line = []
                count = 0
            }
            count += syllables
            guard count <= targets[lines.count] else { return nil }   // a word straddles the line break
            line.append(word)
        }
        guard lines.count == 2, count == targets[2] else { return nil }
        return lines + [line.joined(separator: " ")]
    }

    /// Estimated syllables in one word, 0 for punctuation or emoji,
    /// nil for things that can't be read aloud as a word.
    static func syllables(in word: String) -> Int? {
        let unspeakable = ["http", "www.", "<@", "<#", "<:", "<a:"]
        if word.contains(where: \.isNumber) || unspeakable.contains(where: word.lowercased().contains) {
            return nil
        }
        var letters = word.lowercased().filter(\.isLetter)
        guard !letters.isEmpty else { return 0 }
        guard letters.count > 3 else { return 1 }

        func endsWithConsonant(before suffix: String) -> Character? {
            guard letters.hasSuffix(suffix), letters.count > suffix.count else { return nil }
            return letters.dropLast(suffix.count).last
        }
        let vowels = Set("aeiouy")
        if letters.hasSuffix("e"), !letters.hasSuffix("ee"),
           !(letters.hasSuffix("le") && endsWithConsonant(before: "le").map { !vowels.contains($0) } == true) {
            letters.removeLast()                                    // make, silence
        } else if let before = endsWithConsonant(before: "es"), !"sxzcg".contains(before),
                  !letters.hasSuffix("ches"), !letters.hasSuffix("shes") {
            letters.removeLast(2)                                   // makes (but not faces)
        } else if let before = endsWithConsonant(before: "ed"), !"td".contains(before) {
            letters.removeLast(2)                                   // jumped (but not wanted)
        }

        var groups = 0
        var previousWasVowel = false
        for letter in letters {
            let isVowel = vowels.contains(letter)
            if isVowel && !previousWasVowel { groups += 1 }
            previousWasVowel = isVowel
        }
        return max(groups, 1)
    }
}
