import Foundation

/// An award the host made up for one server, decided by one simple rule over the saved archive.
nonisolated struct CustomAward: Codable, Hashable, Sendable, Identifiable {
    enum Rule: String, Codable, CaseIterable, Sendable {
        /// Most messages containing any of the words.
        case mostWords
        /// Lowest share of messages containing any of the words, among people with 10+ messages. Zero can win.
        case leastWords
        /// Most uses of one emoji, typed in messages plus reactions given.
        case emoji
        /// Most messages in one channel.
        case channel

        var title: String {
            switch self {
            case .mostWords: "Most messages containing words"
            case .leastWords: "Least messages containing words"
            case .emoji: "Most uses of an emoji"
            case .channel: "Most messages in a channel"
            }
        }
    }

    /// Every custom award ID starts with this, so it can't collide with a built-in award or board.
    static let idPrefix = "custom-"

    /// Also the ID of the award's board.
    var id: String
    var emoji: String
    var name: String
    /// What it's for. Blank means the rule describes it, e.g. "Most messages saying bro".
    var goesTo: String
    var rule: Rule
    /// The words rules' list, as the host typed it: comma-separated, phrases allowed.
    var words: String
    /// The emoji rule's emoji: Unicode like "🔥", or a custom server emoji like ":pog:".
    var ruleEmoji: String
    /// The channel rule's channel.
    var channelID: String
    /// The channel's name when it was picked, for describing the award without the archive.
    var channelName: String

    init(id: String = CustomAward.idPrefix + UUID().uuidString, emoji: String = "🏆", name: String = "", goesTo: String = "",
         rule: Rule = .mostWords, words: String = "", ruleEmoji: String = "", channelID: String = "", channelName: String = "") {
        self.id = id
        self.emoji = emoji
        self.name = name
        self.goesTo = goesTo
        self.rule = rule
        self.words = words
        self.ruleEmoji = ruleEmoji
        self.channelID = channelID
        self.channelName = channelName
    }

    /// The word list split into entries, blanks dropped.
    var wordList: [String] {
        words.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Whether the rule has what it needs to count anything.
    var hasRuleInput: Bool {
        switch rule {
        case .mostWords, .leastWords: !CustomAwardStats.phrases(from: words).isEmpty
        case .emoji: CustomAwardStats.EmojiTarget(ruleEmoji) != nil
        case .channel: !channelID.isEmpty
        }
    }

    /// Ready to save: named, and the rule has its input.
    var isComplete: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && hasRuleInput
    }

    /// The rule in words, e.g. "Most 🔥 typed or reacted".
    var ruleSummary: String {
        let list = wordList.joined(separator: ", ")
        return switch rule {
        case .mostWords: "Most messages saying \(list)"
        case .leastWords: "Lowest share of messages saying \(list) (\(CustomAwardStats.leastMinimum)+ messages)"
        case .emoji: "Most \(ruleEmoji.trimmingCharacters(in: .whitespaces)) typed or reacted"
        case .channel: "Most messages in #\(channelName)"
        }
    }

    /// As an award, ranked on its own board (same ID).
    var award: Award {
        let description = goesTo.trimmingCharacters(in: .whitespaces)
        return Award(id: id, emoji: emoji, name: name, goesTo: description.isEmpty ? ruleSummary : description, boardID: id,
                     pick: rule == .leastWords ? .leastAllowingZero : .most)
    }

    private enum CodingKeys: String, CodingKey {
        case id, emoji, name, goesTo, rule, words, ruleEmoji, channelID, channelName
    }

    /// Only the ID and rule are required; an unknown rule fails just this award.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        rule = try container.decode(Rule.self, forKey: .rule)
        emoji = try container.decodeIfPresent(String.self, forKey: .emoji) ?? "🏆"
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        goesTo = try container.decodeIfPresent(String.self, forKey: .goesTo) ?? ""
        words = try container.decodeIfPresent(String.self, forKey: .words) ?? ""
        ruleEmoji = try container.decodeIfPresent(String.self, forKey: .ruleEmoji) ?? ""
        channelID = try container.decodeIfPresent(String.self, forKey: .channelID) ?? ""
        channelName = try container.decodeIfPresent(String.self, forKey: .channelName) ?? ""
    }
}

extension Award {
    /// The host's new look for a built-in award. Blank fields keep the default; the rule never changes.
    nonisolated struct Rename: Codable, Hashable, Sendable {
        var emoji = ""
        var name = ""
        var goesTo = ""

        var isEmpty: Bool { [emoji, name, goesTo].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    nonisolated var isCustom: Bool { id.hasPrefix(CustomAward.idPrefix) }
}

extension Award.Rename {
    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        emoji = try container.decodeIfPresent(String.self, forKey: .emoji) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        goesTo = try container.decodeIfPresent(String.self, forKey: .goesTo) ?? ""
    }
}

/// One server's custom awards and renamed built-ins.
nonisolated struct CustomAwardSettings: Codable, Hashable, Sendable {
    var awards: [CustomAward] = []
    /// Built-in award ID → the host's rename.
    var renames: [String: Award.Rename] = [:]

    init(awards: [CustomAward] = [], renames: [String: Award.Rename] = [:]) {
        self.awards = awards
        self.renames = renames
    }

    /// Missing keys fall back to the defaults, and an award that can't be read is skipped rather than losing the rest.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try container.decodeIfPresent([Lossy].self, forKey: .awards) ?? []
        awards = lossy.compactMap(\.award)
        renames = try container.decodeIfPresent([String: Award.Rename].self, forKey: .renames) ?? [:]
    }

    private struct Lossy: Decodable {
        var award: CustomAward?
        init(from decoder: any Decoder) throws { award = try? CustomAward(from: decoder) }
    }

    /// Replaces the custom award with the same ID, or adds it at the end.
    mutating func save(_ award: CustomAward) {
        if let index = awards.firstIndex(where: { $0.id == award.id }) {
            awards[index] = award
        } else {
            awards.append(award)
        }
    }

    mutating func delete(_ awardID: String) {
        awards.removeAll { $0.id == awardID }
    }

    /// The award with the host's rename applied, field by field.
    func renamed(_ award: Award) -> Award {
        guard let rename = renames[award.id] else { return award }
        var award = award
        func pick(_ value: String, _ fallback: String) -> String {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? fallback : trimmed
        }
        award.emoji = pick(rename.emoji, award.emoji)
        award.name = pick(rename.name, award.name)
        award.goesTo = pick(rename.goesTo, award.goesTo)
        return award
    }

    /// Saves a rename; one with every field blank resets the award to its default.
    mutating func setRename(_ rename: Award.Rename, for awardID: String) {
        renames[awardID] = rename.isEmpty ? nil : rename
    }

    /// The built-in awards as renamed, then the custom awards in the order the host made them.
    var mainAwards: [Award] { Award.all.map(renamed) + awards.map(\.award) }

    /// The 🔞 After Hours awards as renamed.
    var afterHoursAwards: [Award] { Award.afterHours.map(renamed) }
}

/// Boards for custom awards, computed from a saved archive. Pure and synchronous so it's easy to test.
nonisolated enum CustomAwardStats {
    /// The "least" words rule only ranks people with at least this many messages.
    static let leastMinimum = 10

    private static let customEmojiPattern = /<a?:(\w+):\d+>/

    /// What the emoji rule looks for: a custom server emoji by name, or a Unicode emoji.
    enum EmojiTarget: Hashable, Sendable {
        /// Lowercased name, without colons.
        case custom(String)
        /// Without variation selectors or skin tones, so 👍🏽 counts as 👍.
        case unicode(String)

        /// Reads ":pog:", "<:pog:123>", or "pog" as a custom emoji, anything else as Unicode. nil when blank.
        init?(_ typed: String) {
            let text = typed.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            if let match = text.wholeMatch(of: CustomAwardStats.customEmojiPattern) {
                self = .custom(String(match.1).lowercased())
            } else if let match = text.wholeMatch(of: /:(\w+):/) {
                self = .custom(String(match.1).lowercased())
            } else if text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
                self = .custom(text.lowercased())
            } else {
                self = .unicode(CustomAwardStats.plainEmoji(text))
            }
        }

        /// Times it's typed in a message's text.
        func typedCount(in content: String) -> Int {
            switch self {
            case .custom(let name):
                content.matches(of: CustomAwardStats.customEmojiPattern).count { String($0.1).lowercased() == name }
            case .unicode(let emoji):
                content.replacing(CustomAwardStats.customEmojiPattern, with: "").count { CustomAwardStats.plainEmoji(String($0)) == emoji }
            }
        }

        /// Whether a reaction is this emoji. Custom reactions are stored as ":name:".
        func matches(_ reaction: ArchivedReaction) -> Bool {
            switch self {
            case .custom(let name): reaction.emoji.lowercased() == ":\(name):"
            case .unicode(let emoji): CustomAwardStats.plainEmoji(reaction.emoji) == emoji
            }
        }
    }

    /// The emoji without variation selectors and skin-tone modifiers.
    static func plainEmoji(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { $0 != "\u{FE0F}" && !(0x1F3FB...0x1F3FF).contains($0.value) })
        return String(scalars)
    }

    /// Lowercased, accent-free words: runs of letters, digits, and apostrophes. Custom emoji names aren't words.
    static func words(in text: String) -> [String] {
        text.replacing(customEmojiPattern, with: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing("’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    /// The host's comma-separated list as phrases of one or more words. Entries with no words are dropped.
    static func phrases(from list: String) -> [[String]] {
        list.split(separator: ",").map { words(in: String($0)) }.filter { !$0.isEmpty }
    }

    /// Whether a message contains any of the phrases as whole words, in order.
    static func contains(_ phrases: [[String]], in content: String) -> Bool {
        contains(phrases, inWords: words(in: content))
    }

    private static func contains(_ phrases: [[String]], inWords tokens: [String]) -> Bool {
        phrases.contains { phrase in
            tokens.count >= phrase.count
                && (0...(tokens.count - phrase.count)).contains { tokens[$0..<($0 + phrase.count)].elementsEqual(phrase) }
        }
    }

    /// One board per award, with the award's ID. An award missing its words, emoji, or channel gets an empty board.
    static func boards(for archive: ServerArchive, awards: [CustomAward]) -> [Leaderboard] {
        guard !awards.isEmpty else { return [] }
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }

        let phrases = awards.map { phrases(from: $0.words) }
        let targets = awards.map { $0.rule == .emoji ? EmojiTarget($0.ruleEmoji) : nil }
        let needsWords = awards.contains { $0.rule == .mostWords || $0.rule == .leastWords }
        var people = Set(archive.users.values.filter { !$0.isBot }.map(\.id))
        var messageCounts: [String: Int] = [:]
        var counts = Array(repeating: [String: Int](), count: awards.count)

        for message in archive.messages {
            for (index, target) in targets.enumerated() {
                guard let target else { continue }
                for reaction in message.reactions where target.matches(reaction) {
                    for reactor in reaction.userIDs ?? [] where isHuman(reactor) {
                        counts[index][reactor, default: 0] += 1
                        people.insert(reactor)
                    }
                }
            }

            let author = message.authorID
            guard isHuman(author) else { continue }
            people.insert(author)
            messageCounts[author, default: 0] += 1
            let tokens = needsWords ? words(in: message.content) : []
            for (index, award) in awards.enumerated() {
                let hits = switch award.rule {
                case .mostWords, .leastWords: contains(phrases[index], inWords: tokens) ? 1 : 0
                case .emoji: targets[index]?.typedCount(in: message.content) ?? 0
                case .channel: message.channelID == award.channelID ? 1 : 0
                }
                if hits > 0 { counts[index][author, default: 0] += hits }
            }
        }

        func name(_ id: String) -> String { archive.users[id]?.displayName ?? "Unknown (\(id.suffix(4)))" }
        return awards.enumerated().map { index, award in
            var entries: [Leaderboard.Entry] = []
            if award.hasRuleInput {
                let count = { (id: String) in counts[index][id] ?? 0 }
                if award.rule == .leastWords {
                    entries = people.filter { messageCounts[$0, default: 0] >= leastMinimum }.map { id in
                        let messages = messageCounts[id] ?? 0
                        return Leaderboard.Entry(id: id, label: name(id), value: Double(count(id)) * 100 / Double(messages),
                                                 detail: "\(count(id)) of \(messages) messages", people: [id])
                    }
                } else {
                    entries = people.map { Leaderboard.Entry(id: $0, label: name($0), value: Double(count($0)), people: [$0]) }
                }
            }
            return Leaderboard(id: award.id, title: "\(award.emoji) \(award.name)", blurb: award.ruleSummary, category: .houseRules,
                               entries: RecapStats.sorted(entries))
        }
    }
}
