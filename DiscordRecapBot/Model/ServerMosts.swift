import Foundation

/// Server Mosts: the whole server's favorites, like its most-used emoji, most popular game, and busiest day.
/// Each stat is a ranked `Leaderboard` (category `.mosts`): the first entry is the top pick, the rest are runners-up.
/// Bots' messages and reactions are left out. Omitted people still count, like the other server-wide boards,
/// since no row is about one person.
nonisolated struct ServerMosts: Hashable, Sendable {

    enum Stat: String, CaseIterable, Sendable {
        case mostUsedEmoji, popularGames, pingedGames, busiestChats, busiestDay, busiestMonth, topSites, topGIFs, topWords

        var title: String {
            switch self {
            case .mostUsedEmoji: "Most-used emoji"
            case .popularGames: "Most popular game"
            case .pingedGames: "Most-pinged game"
            case .busiestChats: "Busiest chat"
            case .busiestDay: "Busiest day"
            case .busiestMonth: "Busiest month"
            case .topSites: "Most-linked site"
            case .topGIFs: "Most-posted GIF"
            case .topWords: "Most-used word"
            }
        }

        var blurb: String {
            switch self {
            case .mostUsedEmoji: "Emoji typed in messages plus reactions, custom server emoji included."
            case .popularGames: "Game roles held by the most members."
            case .pingedGames: "Game roles @-pinged in the most messages."
            case .busiestChats: "Messages per channel."
            case .busiestDay: "The single day with the most messages."
            case .busiestMonth: "The month with the most messages."
            case .topSites: "Websites linked the most."
            case .topGIFs: "GIFs posted the most, from Tenor, Giphy, or uploads."
            case .topWords: "Words typed the most, skipping filler like “the” and “lol”."
            }
        }
    }

    /// Each stat keeps at most this many entries.
    static let maxEntries = 50

    /// Stats with data, in `Stat.allCases` order. Each board's ID is its `Stat`'s raw value.
    private(set) var stats: [Leaderboard] = []
    /// The two halves of Most-used emoji: emoji typed in messages, and reactions.
    private(set) var typedEmoji: Leaderboard?
    private(set) var reactionEmoji: Leaderboard?
    /// The GIFs behind Most-posted GIF's rows and each person's go-to GIF, for the show's GIF slides.
    private(set) var gifs = ShowGIFs()

    func board(_ stat: Stat) -> Leaderboard? {
        stats.first { $0.id == stat.rawValue }
    }

    static func compute(archive: ServerArchive, gameRoleIDs: Set<String>, excludedChannelIDs: Set<String>,
                        timeZone: TimeZone) -> ServerMosts {
        ServerMosts(counts: Counts(archive: archive, timeZone: timeZone), gameRoleIDs: gameRoleIDs,
                    excludedChannelIDs: excludedChannelIDs)
    }

    /// No stats at all.
    init() {}

    /// Ranks the counts with the host's game roles and excluded chats. Cheap: no messages are read.
    init(counts: Counts, gameRoleIDs: Set<String>, excludedChannelIDs: Set<String>) {
        typedEmoji = counts.typedEmoji
        reactionEmoji = counts.reactionEmoji
        gifs = counts.gifs
        func games(_ values: [String: Int]) -> [Leaderboard.Entry] {
            gameRoleIDs.compactMap { id in
                counts.roleNames[id].map { Leaderboard.Entry(id: id, label: $0, value: Double(values[id] ?? 0)) }
            }
        }
        let chats = counts.channelMessages.filter { !excludedChannelIDs.contains($0.key) }.map { id, count in
            Leaderboard.Entry(id: id, label: "#" + (counts.channelNames[id] ?? id), value: Double(count))
        }
        let boards: [Stat: Leaderboard?] = [
            .mostUsedEmoji: counts.emoji,
            .popularGames: Self.board(.popularGames, games(counts.roleHolders)),
            .pingedGames: Self.board(.pingedGames, games(counts.rolePings)),
            .busiestChats: Self.board(.busiestChats, chats),
            .busiestDay: counts.busiestDay,
            .busiestMonth: counts.busiestMonth,
            .topSites: counts.topSites,
            .topGIFs: counts.topGIFs,
            .topWords: counts.topWords,
        ]
        stats = Stat.allCases.compactMap { boards[$0] ?? nil }
    }

    /// A stat's board without zero rows, highest first, capped at `maxEntries`. Nil when nothing's left.
    /// Ties go alphabetically by label, or by ID with `tiesByID` (dates, so the earlier one wins).
    fileprivate static func board(_ stat: Stat, _ entries: [Leaderboard.Entry], tiesByID: Bool = false,
                                  id: String? = nil, title: String? = nil, blurb: String? = nil) -> Leaderboard? {
        let ranked = entries.filter { $0.value > 0 }.sorted { one, other in
            if one.value != other.value { return one.value > other.value }
            return tiesByID ? one.id < other.id : one.label.localizedStandardCompare(other.label) == .orderedAscending
        }
        guard !ranked.isEmpty else { return nil }
        return Leaderboard(id: id ?? stat.rawValue, title: title ?? stat.title, blurb: blurb ?? stat.blurb, category: .mosts,
                           entries: Array(ranked.prefix(maxEntries)))
    }
}

// MARK: Counting

nonisolated extension ServerMosts {

    /// The slow part: one pass over every message. Independent of the host's game-role and excluded-chat picks,
    /// so changing those only re-ranks (see `init(counts:gameRoleIDs:excludedChannelIDs:)`).
    nonisolated struct Counts: Sendable {
        fileprivate var emoji: Leaderboard?
        fileprivate var typedEmoji: Leaderboard?
        fileprivate var reactionEmoji: Leaderboard?
        fileprivate var busiestDay: Leaderboard?
        fileprivate var busiestMonth: Leaderboard?
        fileprivate var topSites: Leaderboard?
        fileprivate var topGIFs: Leaderboard?
        fileprivate var gifs = ShowGIFs()
        fileprivate var topWords: Leaderboard?
        fileprivate var channelMessages: [String: Int] = [:]
        fileprivate var channelNames: [String: String] = [:]
        /// Human messages pinging each role, counted once per message.
        fileprivate var rolePings: [String: Int] = [:]
        /// Current human members holding each role.
        fileprivate var roleHolders: [String: Int] = [:]
        fileprivate var roleNames: [String: String] = [:]

        init(archive: ServerArchive, timeZone: TimeZone) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }

            var emoji: [String: EmojiTally] = [:]
            var days: [String: (count: Int, date: Date)] = [:]
            var months: [String: (count: Int, date: Date)] = [:]
            var sites: [String: Int] = [:]
            var gifs: [String: GIFTally] = [:]
            /// Each person's posts of each GIF, and when they first posted it.
            var personGIFs: [String: [String: (count: Int, first: Date)]] = [:]
            /// Each person's earliest unnamed GIF upload, for someone who never posted a GIF that can be told apart.
            var firstUploads: [String: (ref: GIFRef, date: Date)] = [:]
            var words: [String: Int] = [:]

            for message in archive.messages {
                // Reactions on bots' messages count (people react to polls); bots' own reactions don't.
                for reaction in message.reactions {
                    let count = reaction.userIDs.map { $0.filter(isHuman).count } ?? reaction.count
                    guard count > 0 else { continue }
                    let (key, id, label) = ServerMosts.emojiKey(forReaction: reaction)
                    emoji[key, default: EmojiTally(id: id, label: label)].reactions += count
                }

                guard isHuman(message.authorID) else { continue }
                let content = message.content
                channelMessages[message.channelID, default: 0] += 1

                let date = calendar.dateComponents([.year, .month, .day], from: message.timestamp)
                if let year = date.year, let month = date.month, let day = date.day {
                    let dayID = String(format: "%04d-%02d-%02d", year, month, day)
                    days[dayID] = ((days[dayID]?.count ?? 0) + 1, days[dayID]?.date ?? message.timestamp)
                    let monthID = String(format: "%04d-%02d", year, month)
                    months[monthID] = ((months[monthID]?.count ?? 0) + 1, months[monthID]?.date ?? message.timestamp)
                }

                for (key, id, label) in ServerMosts.typedEmoji(in: content) {
                    emoji[key, default: EmojiTally(id: id, label: label)].typed += 1
                }
                if content.contains("<@&") {
                    for role in Set(content.matches(of: ServerMosts.rolePingPattern).map { String($0.output.1) }) {
                        rolePings[role, default: 0] += 1
                    }
                }
                for host in ServerMosts.linkedHosts(in: message) {
                    sites[host, default: 0] += 1
                }
                let source = GIFSource(channelID: message.channelID, messageID: message.id)
                for gif in ServerMosts.gifs(in: message) {
                    gifs[gif.key, default: GIFTally(label: gif.label, isGeneric: gif.isGeneric, link: gif.link)].add(gif, from: source)
                    let mine = personGIFs[message.authorID, default: [:]][gif.key]
                    personGIFs[message.authorID, default: [:]][gif.key] =
                        ((mine?.count ?? 0) + 1, min(mine?.first ?? message.timestamp, message.timestamp))
                }
                if let upload = ServerMosts.unnamedUpload(in: message),
                   firstUploads[message.authorID].map({ message.timestamp < $0.date }) ?? true {
                    firstUploads[message.authorID] = (GIFRef(key: "upload:\(message.id)", label: upload, link: nil, sources: [source]),
                                                      message.timestamp)
                }
                for word in ServerMosts.words(in: content) {
                    words[word, default: 0] += 1
                }
            }

            func emojiBoard(id: String, title: String, _ value: (EmojiTally) -> Int, detail: (EmojiTally) -> String? = { _ in nil })
                -> Leaderboard? {
                ServerMosts.board(.mostUsedEmoji, emoji.values.map {
                    Leaderboard.Entry(id: $0.id, label: $0.label, value: Double(value($0)), detail: detail($0))
                }, id: id, title: title)
            }
            self.emoji = emojiBoard(id: Stat.mostUsedEmoji.rawValue, title: Stat.mostUsedEmoji.title, { $0.typed + $0.reactions },
                                    detail: { $0.detail })
            typedEmoji = emojiBoard(id: "typedEmoji", title: "Most-typed emoji", \.typed)
            reactionEmoji = emojiBoard(id: "reactionEmoji", title: "Most-used reaction", \.reactions)

            let dayFormat = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: timeZone)
            busiestDay = ServerMosts.board(.busiestDay, days.map {
                Leaderboard.Entry(id: $0.key, label: $0.value.date.formatted(dayFormat), value: Double($0.value.count))
            }, tiesByID: true)
            let monthFormat = Date.FormatStyle(timeZone: timeZone).month(.wide).year()
            busiestMonth = ServerMosts.board(.busiestMonth, months.map {
                Leaderboard.Entry(id: $0.key, label: $0.value.date.formatted(monthFormat), value: Double($0.value.count))
            }, tiesByID: true)
            topSites = ServerMosts.board(.topSites, sites.map { Leaderboard.Entry(id: $0.key, label: $0.key, value: Double($0.value)) })
            topGIFs = ServerMosts.board(.topGIFs, gifs.map {
                Leaderboard.Entry(id: $0.key, label: $0.value.label, value: Double($0.value.count), detail: $0.value.link)
            })
            if let topGIFs {
                for entry in topGIFs.entries { self.gifs.byKey[entry.id] = gifs[entry.id]?.ref(key: entry.id) }
            }
            for (person, counts) in personGIFs {
                // Most posts, then the one they posted first, then by key so it's always the same.
                let best = counts.max { one, other in
                    if one.value.count != other.value.count { return one.value.count < other.value.count }
                    if one.value.first != other.value.first { return one.value.first > other.value.first }
                    return one.key > other.key
                }
                if let best { self.gifs.byPerson[person] = gifs[best.key]?.ref(key: best.key) }
            }
            for (person, upload) in firstUploads where self.gifs.byPerson[person] == nil {
                self.gifs.byPerson[person] = upload.ref
            }
            topWords = ServerMosts.board(.topWords, words.map { Leaderboard.Entry(id: $0.key, label: $0.key, value: Double($0.value)) })

            channelNames = Dictionary(archive.channels.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            roleNames = Dictionary((archive.roles ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for (userID, roles) in archive.memberRoleIDs ?? [:]
            where isHuman(userID) && archive.memberIDs?.contains(userID) != false {
                for role in Set(roles) { roleHolders[role, default: 0] += 1 }
            }
        }
    }

    private struct EmojiTally {
        var id: String
        var label: String
        var typed = 0
        var reactions = 0

        /// e.g. "2 typed · 1 reaction", leaving out a zero half.
        var detail: String {
            var parts: [String] = []
            if typed > 0 { parts.append("\(typed) typed") }
            if reactions > 0 { parts.append(reactions == 1 ? "1 reaction" : "\(reactions) reactions") }
            return parts.joined(separator: " · ")
        }
    }

    private struct GIFTally {
        var label: String
        var isGeneric: Bool
        var link: String?
        var count = 0
        /// The first few messages that posted it, so the show can fetch it again.
        var sources: [GIFSource] = []

        /// The most messages kept per GIF, in case the first ones were deleted.
        static let maxSources = 3

        /// Counts one more post, and takes a better name or link than the first post had.
        mutating func add(_ gif: FoundGIF, from source: GIFSource) {
            count += 1
            if isGeneric && !gif.isGeneric { (label, isGeneric) = (gif.label, false) }
            if link == nil { link = gif.link }
            if sources.count < Self.maxSources { sources.append(source) }
        }

        func ref(key: String) -> GIFRef {
            GIFRef(key: key, label: label, link: link, sources: sources)
        }
    }

    /// One GIF in a message. `key` matches the same GIF however it was posted.
    fileprivate struct FoundGIF {
        var key: String
        var label: String
        /// The label is a stand-in like "Tenor GIF", not the GIF's own name.
        var isGeneric = false
        var link: String?
    }
}

// MARK: Emoji

nonisolated extension ServerMosts {
    private static let customEmojiPattern = /<a?:(\w+):(\d+)>/
    private static let rolePingPattern = /<@&(\d+)>/

    /// Each emoji in a message once, as (tally key, entry ID, label). Custom emoji are keyed by their ID,
    /// so a renamed emoji still counts as one; their entry ID is `name:id`, like a reaction's `emojiKey`.
    /// Unicode emoji are keyed by their Twemoji name, so ❤ and ❤️ are the same emoji.
    fileprivate static func typedEmoji(in content: String) -> [(key: String, id: String, label: String)] {
        var found: [(key: String, id: String, label: String)] = []
        var seen = Set<String>()
        var text = content
        if content.contains("<") {
            for match in content.matches(of: customEmojiPattern) where seen.insert("custom:\(match.output.2)").inserted {
                found.append(("custom:\(match.output.2)", "\(match.output.1):\(match.output.2)", ":\(match.output.1):"))
            }
            text = content.replacing(customEmojiPattern, with: "")
        }
        // Most messages are plain ASCII, which can't hold an emoji.
        guard !text.utf8.allSatisfy({ $0 < 0x80 }) else { return found }
        for character in text {
            guard let name = Twemoji.name(for: character), seen.insert(name).inserted else { continue }
            found.append((name, String(character), String(character)))
        }
        return found
    }

    fileprivate static func emojiKey(forReaction reaction: ArchivedReaction) -> (key: String, id: String, label: String) {
        if let separator = reaction.emojiKey.lastIndex(of: ":") {
            let name = reaction.emojiKey[..<separator]
            let id = reaction.emojiKey[reaction.emojiKey.index(after: separator)...]
            return ("custom:\(id)", reaction.emojiKey, ":\(name):")
        }
        let key = reaction.emoji.count == 1 ? reaction.emoji.first.flatMap(Twemoji.name(for:)) : nil
        return (key ?? reaction.emoji, reaction.emoji, reaction.emoji)
    }
}

// MARK: Links

nonisolated extension ServerMosts {
    private static let linkPattern = /https?:\/\/[^\s<>]+/
    /// Hosts that are the same site under another name.
    private static let siteAliases = [
        "youtu.be": "youtube.com", "twitter.com": "x.com",
        "vxtwitter.com": "x.com", "fxtwitter.com": "x.com", "fixupx.com": "x.com", "fixvx.com": "x.com",
    ]
    /// GIF sites, which have their own stat, and Discord's file servers, which every upload goes through.
    private static let notSites = ["tenor.com", "giphy.com", "discordapp.com", "discordapp.net"]

    /// Links typed in the message, without punctuation stuck to the end, like "(see https://a.com/x)."
    fileprivate static func links(in content: String) -> [String] {
        guard content.contains("http") else { return [] }
        return content.matches(of: linkPattern).map { match in
            var link = String(match.output)
            while let last = link.last {
                if ".,!?;:'\"*_~|".contains(last) {
                    link.removeLast()
                } else if last == ")" && link.filter({ $0 == "(" }).count < link.filter({ $0 == ")" }).count {
                    link.removeLast() // A closing bracket the link didn't open, like a Markdown link's.
                } else {
                    break
                }
            }
            return link
        }
    }

    /// A link's site: lowercased, without "www." or "m.", with aliases like youtu.be merged.
    fileprivate static func site(of link: String) -> String? {
        guard var host = URLComponents(string: link)?.host?.lowercased(), !host.isEmpty else { return nil }
        for prefix in ["www.", "m.", "mobile."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        return siteAliases[host] ?? host
    }

    private static func isSite(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// The site of each distinct link in a message. A link preview (embed) only counts when the message
    /// doesn't already link that site, since Discord's preview URL can differ from the link typed (youtu.be).
    fileprivate static func linkedHosts(in message: ArchivedMessage) -> [String] {
        var seen = Set<String>()
        var hosts: [String] = []
        for link in links(in: message.content) where seen.insert(comparable(link)).inserted {
            if let host = site(of: link) { hosts.append(host) }
        }
        let typedHosts = Set(hosts)
        for link in message.embeds.compactMap(\.url) where seen.insert(comparable(link)).inserted {
            if let host = site(of: link), !typedHosts.contains(host) { hosts.append(host) }
        }
        return hosts.filter { host in !notSites.contains { isSite(host, $0) } }
    }

    /// A link lowercased without a trailing slash, for spotting the same link twice.
    private static func comparable(_ link: String) -> String {
        var link = link.lowercased()
        while link.hasSuffix("/") { link.removeLast() }
        return link
    }
}

// MARK: GIFs

nonisolated extension ServerMosts {
    /// Names apps give every GIF they save, which say nothing about which GIF it is.
    private static let genericGIFName = /(image|unknown|giphy|tenor|gif|untitled|download|ezgif.*|[\d_-]+)\d*/

    /// Each distinct GIF in a message: Tenor and Giphy links and previews, links to .gif files, and uploaded .gif files.
    fileprivate static func gifs(in message: ArchivedMessage) -> [FoundGIF] {
        var found: [FoundGIF] = []
        func add(_ gif: FoundGIF?) {
            if let gif, !found.contains(where: { $0.key == gif.key }) { found.append(gif) }
        }
        for link in links(in: message.content) { add(gif(at: link, isPreview: false)) }
        for embed in message.embeds {
            guard let url = embed.url else { continue }
            add(gif(at: url, isPreview: embed.type == "gifv"))
        }
        for file in message.attachments where file.contentType == "image/gif" || file.filename.lowercased().hasSuffix(".gif") {
            let name = file.filename.lowercased()
            guard name.dropLast(4).wholeMatch(of: genericGIFName) == nil else { continue }
            add(FoundGIF(key: "file:\(name)", label: file.filename))
        }
        return found
    }

    /// The file name of the first unnamed uploaded GIF in a message (like "image.gif"), which `gifs(in:)` leaves out
    /// because every such upload looks the same by name.
    fileprivate static func unnamedUpload(in message: ArchivedMessage) -> String? {
        message.attachments.first { file in
            let name = file.filename.lowercased()
            return (file.contentType == "image/gif" || name.hasSuffix(".gif")) && name.dropLast(4).wholeMatch(of: genericGIFName) != nil
        }?.filename
    }

    /// The Server Mosts key of the GIF at a link, or nil if it isn't one. See `gif(at:isPreview:)`.
    static func gifKey(at link: String, isPreview: Bool) -> String? {
        gif(at: link, isPreview: isPreview)?.key
    }

    /// The GIF at a link, or nil if it isn't one. Tenor and Giphy pages and their media links share one key per GIF.
    /// `isPreview` is for gifv embeds, which are GIFs wherever they're from.
    private static func gif(at link: String, isPreview: Bool) -> FoundGIF? {
        guard let components = URLComponents(string: link), var host = components.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let parts = components.path.split(separator: "/").map(String.init)
        let isGIFFile = parts.last?.lowercased().hasSuffix(".gif") == true

        if host == "tenor.com", let page = parts.last {
            // tenor.com/view/cat-dance-gif-12345, sometimes with a language like /en-GB/ first.
            var words = page.split(separator: "-").map(String.init)
            if let id = words.last, id.allSatisfy(\.isNumber) {
                words.removeLast()
                while words.last?.lowercased() == "gif" { words.removeLast() }
                return FoundGIF(key: "tenor:\(id)", label: words.isEmpty ? "Tenor GIF" : words.joined(separator: " "),
                                isGeneric: words.isEmpty, link: link)
            }
        }
        if host == "giphy.com", parts.first == "gifs", let page = parts.last {
            // giphy.com/gifs/happy-dog-AbC123: the ID is the last part. Giphy IDs are case-sensitive.
            var words = page.split(separator: "-").map(String.init)
            if let id = words.popLast() {
                return FoundGIF(key: "giphy:\(id)", label: words.isEmpty ? "Giphy GIF" : words.joined(separator: " "),
                                isGeneric: words.isEmpty, link: link)
            }
        }
        if isSite(host, "giphy.com"), parts.count >= 2, isGIFFile || isPreview {
            // media.giphy.com/media/AbC123/giphy.gif: the ID is the folder.
            return FoundGIF(key: "giphy:\(parts[parts.count - 2])", label: "Giphy GIF", isGeneric: true, link: link)
        }
        if isSite(host, "tenor.com"), parts.count >= 2, isGIFFile || isPreview {
            // media.tenor.com/<id>/tenor.gif
            return FoundGIF(key: "tenor-media:\(parts[parts.count - 2])", label: "Tenor GIF", isGeneric: true, link: link)
        }
        guard isGIFFile || isPreview, let name = parts.last else { return nil }
        return FoundGIF(key: comparable(host + "/" + parts.joined(separator: "/")), label: name, link: link)
    }
}

// MARK: Words

nonisolated extension ServerMosts {
    /// Filler that would top every server's list, on top of the Trendsetter stop words. Apostrophes are dropped first.
    static let stopWords: Set<String> = Trendsetter.stopWords.union([
        "ah", "aint", "an", "anything", "around", "bc", "being", "cause", "cuz", "did", "didnt", "each", "else", "ever",
        "every", "first", "gotta", "haha", "hahaha", "hes", "hmm", "idk", "into", "it", "its", "kinda", "last", "let",
        "lets", "lmfao", "maybe", "most", "need", "never", "nah", "off", "only", "other", "over", "own", "probably",
        "put", "rn", "shes", "since", "something", "sure", "take", "than", "theres", "theyre", "thing", "things",
        "those", "though", "tho", "thought", "through", "time", "uh", "um", "ur", "wanna", "way", "went", "whats",
        "wont", "wouldnt", "ya", "yall", "yea", "yeah", "yep", "youll", "youve",
    ])

    /// Links, mentions, channels, and custom emoji, which aren't words anyone typed.
    private static let linksAndTagsPattern = /https?:\/\/\S+|<[^<>\s]*>/

    /// The words in a message, lowercased, without filler, numbers, or one-letter words.
    fileprivate static func words(in content: String) -> [String] {
        var lowered = content.lowercased()
        // The regex is the slow part, and most messages have nothing for it to remove.
        if lowered.contains("<") || lowered.contains("http") { lowered = lowered.replacing(linksAndTagsPattern, with: " ") }
        return lowered
            .filter { $0 != "'" && $0 != "’" }
            .split { !$0.isLetter }
            .map(String.init)
            .filter { $0.count > 1 && !stopWords.contains($0) }
    }
}
