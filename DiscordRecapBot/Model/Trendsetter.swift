import Foundation

/// Finds who started things other people copied: phrases (Trendsetter) and custom emoji or GIFs (Started a Trend).
/// "First" means first in the scanned range and channels; someone may have said it earlier, or somewhere the bot can't read.
nonisolated enum Trendsetter {

    /// Something one person started, and how many other people used it afterward.
    struct Trend: Hashable, Sendable {
        /// A phrase, a custom emoji's `name:id`, or a GIF's link.
        var item: String
        var originator: String
        var started: Date
        /// Distinct other people who used it later. People, not uses: spamming it doesn't count extra.
        var adopters: Int
    }

    /// One person using some items at one moment.
    typealias Use = (person: String, time: Date, items: Set<String>)

    /// A trend needs at least this many people copying it.
    static let minimumAdopters = 3
    /// Used by this many people in the first `earlyWindow` of the range means it was already around: nobody started it this year.
    static let commonEarlyPeople = 3
    static let earlyWindow: TimeInterval = 14 * 86400
    static let phraseLengths = 2...4

    /// Common English and chat filler. A phrase made only of these ("i think so", "lol same") is never a trend.
    /// Apostrophes are dropped before matching, so "don't" is "dont".
    static let stopWords: Set<String> = [
        "a", "about", "after", "again", "all", "also", "am", "an", "and", "any", "are", "as", "at", "back", "be", "because",
        "been", "but", "by", "can", "cant", "could", "did", "didnt", "do", "does", "doesnt", "dont", "even", "for", "from",
        "get", "go", "going", "gonna", "good", "got", "had", "has", "have", "he", "her", "here", "him", "his", "how", "i",
        "if", "ill", "im", "in", "is", "isnt", "it", "its", "ive", "just", "know", "like", "lmao", "lol", "make", "me",
        "more", "much", "my", "no", "not", "now", "of", "oh", "ok", "okay", "on", "one", "or", "our", "out", "really",
        "right", "same", "say", "see", "she", "should", "so", "some", "still", "that", "thats", "the", "their", "them",
        "then", "there", "they", "think", "this", "to", "too", "u", "up", "us", "very", "want", "was", "wasnt", "we",
        "well", "were", "what", "when", "where", "which", "who", "why", "will", "with", "would", "yeah", "yes", "you",
        "your", "youre",
    ]

    /// Links, mentions, channels, and custom emoji, which aren't words anyone typed.
    private static let linksAndTagsPattern = /https?:\/\/\S+|<[^<>\s]*>/
    private static let linkPattern = /https?:\/\/\S+/
    private static let customEmojiPattern = /<a?:(\w+):(\d+)>/

    /// Every 2–4-word run in the message, lowercased with links, tags, and punctuation removed,
    /// skipping runs made only of `stopWords`.
    static func phrases(in text: String) -> Set<String> {
        var lowered = text.lowercased()
        // The regex is the slow part, and most messages have nothing for it to remove.
        if lowered.contains("<") || lowered.contains("http") { lowered = lowered.replacing(linksAndTagsPattern, with: " ") }
        let words = lowered
            .filter { $0 != "'" && $0 != "’" }
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        guard words.count >= phraseLengths.lowerBound else { return [] }
        let common = words.map(stopWords.contains)
        var phrases = Set<String>()
        for start in words.indices {
            for length in phraseLengths where start + length <= words.count {
                if common[start..<start + length].allSatisfy({ $0 }) { continue }
                phrases.insert(words[start..<start + length].joined(separator: " "))
            }
        }
        return phrases
    }

    /// Custom emoji typed in the message (`name:id`, the same form as a reaction's `emojiKey`) and GIF links,
    /// from gifv embeds or Tenor/Giphy links. Uploaded GIF files are left out: each upload is its own file.
    static func emojiAndGIFs(in message: ArchivedMessage) -> Set<String> {
        var items = Set(message.content.matches(of: customEmojiPattern).map { "\($0.output.1):\($0.output.2)" })
        let embedded = message.embeds.filter { $0.type == "gifv" }.compactMap(\.url)
        let linked = message.content.matches(of: linkPattern).map { String($0.output) }
            .filter { link in RecapStats.gifHosts.contains { link.localizedCaseInsensitiveContains($0) } }
        for link in embedded + linked {
            var key = link.lowercased()
            while key.hasSuffix("/") { key.removeLast() }
            items.insert(key)
        }
        return items
    }

    /// How a trend's item reads in a sentence: a phrase in quotes, `:pog:`, or "a GIF".
    static func display(_ item: String) -> String {
        if item.contains("://") { return "a GIF" }
        if let name = emojiName(item) { return ":\(name):" }
        return "“\(item)”"
    }

    /// The name part of a custom emoji key like `pog:123`.
    private static func emojiName(_ item: String) -> Substring? {
        let parts = item.split(separator: ":")
        guard parts.count == 2, parts[1].allSatisfy(\.isNumber), !item.contains(" ") else { return nil }
        return parts[0]
    }

    private struct Record {
        var originator: String
        var started: Date
        var adopters = Set<String>()
        var earlyPeople = Set<String>()

        mutating func add(_ person: String, at time: Date, _ earlyUntil: Date) {
            if person != originator { adopters.insert(person) }
            if time < earlyUntil { earlyPeople.insert(person) }
        }
    }

    /// Every item with enough adopters that wasn't already common early on. `uses` must be in time order.
    /// One dictionary lookup per item per use, so the cost is linear in the number of phrases said;
    /// memory grows with the number of distinct phrases, most of which are said once and hold empty sets.
    static func trends(_ uses: some Sequence<Use>, rangeStart: Date) -> [Trend] {
        let earlyUntil = rangeStart.addingTimeInterval(earlyWindow)
        var records: [String: Record] = [:]
        for use in uses {
            for item in use.items {
                records[item, default: Record(originator: use.person, started: use.time)].add(use.person, at: use.time, earlyUntil)
            }
        }
        return records.compactMap { item, record in
            guard record.adopters.count >= minimumAdopters, record.earlyPeople.count < commonEarlyPeople else { return nil }
            return Trend(item: item, originator: record.originator, started: record.started, adopters: record.adopters.count)
        }
    }

    /// Each originator's single best trend: most adopters, then the longest phrase (so "hard pass chief" beats
    /// its piece "hard pass" when the same people copied both), then the earliest.
    static func bestPerPerson(_ trends: [Trend]) -> [Trend] {
        func words(_ trend: Trend) -> Int { trend.item.split(separator: " ").count }
        func isBetter(_ one: Trend, than other: Trend) -> Bool {
            if one.adopters != other.adopters { return one.adopters > other.adopters }
            if words(one) != words(other) { return words(one) > words(other) }
            if one.started != other.started { return one.started < other.started }
            return one.item < other.item
        }
        var best: [String: Trend] = [:]
        for trend in trends where best[trend.originator].map({ isBetter(trend, than: $0) }) ?? true {
            best[trend.originator] = trend
        }
        return Array(best.values)
    }
}
