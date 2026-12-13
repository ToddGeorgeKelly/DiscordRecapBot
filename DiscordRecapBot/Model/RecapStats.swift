import Foundation

/// Turns a raw `ServerArchive` into leaderboards. Pure and synchronous so it's easy to test.
nonisolated enum RecapStats {

    private struct Tally {
        var messages = 0, words = 0, longestMessage = 0, attachments = 0, links = 0
        var mentionsGiven = 0, mentionsReceived = 0, repliesSent = 0, repliesReceived = 0, edits = 0
        var nightOwl = 0, earlyBird = 0, weekend = 0
        var allCaps = 0, questions = 0, laughs = 0, oneWord = 0, exclamations = 0, stickers = 0, pins = 0
        var reactionsGiven = 0, reactionsReceived = 0, selfReacts = 0
        var characters = 0, workHours = 0, images = 0, gifs = 0, emojis = 0
        var monologues = 0, chatKills = 0, chatRevivals = 0, haikus = 0
        var pangrams = 0, palindromes = 0, keyboardSmashes = 0, nice = 0, wishes = 0, selfReplies = 0
        /// Messages with at least one image, emoji, or @mention: the per-message rates' numerators, so they never pass 100%.
        var imageMessages = 0, emojiMessages = 0, mentionMessages = 0
        var channels = Set<String>()
        /// Messages per day, keyed by day number, with the first timestamp seen that day.
        var days: [Int: (count: Int, date: Date)] = [:]
        var dayCount: Int { days.count }
        var channelCount: Int { channels.count }

        /// Most days in a row with at least one message.
        var longestStreak: Int {
            var longest = 0, current = 0, previous: Int?
            for day in days.keys.sorted() {
                current = previous.map { day == $0 + 1 } == true ? current + 1 : 1
                longest = max(longest, current)
                previous = day
            }
            return longest
        }
    }

    /// A channel silent at least this long counts as a dead chat (Conversation Killer / Defibrillator).
    static let deadChatGap: TimeInterval = 4 * 3600
    /// A monologue is this many messages in a row in one channel…
    static let monologueLength = 5
    /// …with no gap between them longer than this.
    static let monologueGap: TimeInterval = 10 * 60
    /// Minimum messages for the per-message averages and rates.
    static let rateMinimum = 50
    /// Two people saying the same thing in one channel this close together is a jinx.
    static let jinxWindow: TimeInterval = 10

    private static let customEmojiPattern = /<a?:\w+:\d+>/
    static let gifHosts = ["tenor.com/", "giphy.com/"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]

    private static let laughPattern = /(?i)\b(lol+|lmf?ao+|haha[ha]*|rofl|xd)\b|😂|🤣|💀/

    static func leaderboards(for archive: ServerArchive, timeZone: TimeZone) -> [Leaderboard] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var tallies: [String: Tally] = [:]
        for (id, user) in archive.users where !user.isBot { tallies[id] = Tally() }
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }

        var channelCounts: [String: Int] = [:]
        var hourCounts: [Int: Int] = [:]
        var emojiCounts: [String: Int] = [:]
        var hasReactors = false

        for message in archive.messages {
            channelCounts[message.channelID, default: 0] += 1
            hourCounts[calendar.component(.hour, from: message.timestamp), default: 0] += 1

            for reaction in message.reactions {
                emojiCounts[reaction.emoji, default: 0] += reaction.count
                guard let reactors = reaction.userIDs else { continue }
                hasReactors = true
                for reactor in reactors where isHuman(reactor) {
                    tallies[reactor, default: Tally()].reactionsGiven += 1
                    if reactor == message.authorID { tallies[reactor, default: Tally()].selfReacts += 1 }
                }
            }

            for mentioned in Set(message.mentionedUserIDs) where isHuman(mentioned) && mentioned != message.authorID {
                tallies[mentioned, default: Tally()].mentionsReceived += 1
            }
            if let replyTo = message.replyToAuthorID, isHuman(replyTo), replyTo != message.authorID {
                tallies[replyTo, default: Tally()].repliesReceived += 1
            }

            guard isHuman(message.authorID) else { continue }
            var tally = tallies[message.authorID] ?? Tally()
            let content = message.content
            let wordCount = content.split(whereSeparator: \.isWhitespace).count
            let hour = calendar.component(.hour, from: message.timestamp)
            let isWeekend = calendar.isDateInWeekend(message.timestamp)

            tally.messages += 1
            tally.words += wordCount
            tally.characters += content.count
            tally.longestMessage = max(tally.longestMessage, content.count)
            let images = imageCount(message), emojis = emojiCount(content)
            tally.images += images
            if images > 0 { tally.imageMessages += 1 }
            if containsGIF(message) { tally.gifs += 1 }
            tally.emojis += emojis
            if emojis > 0 { tally.emojiMessages += 1 }
            tally.channels.insert(message.channelID)
            if !isWeekend && (9..<17).contains(hour) { tally.workHours += 1 }
            tally.attachments += message.attachmentCount
            tally.stickers += message.stickerCount
            // Counted like Got @'d (once per person per message, no self, no bots), so both boards share one total.
            let mentions = Set(message.mentionedUserIDs).count { isHuman($0) && $0 != message.authorID }
            tally.mentionsGiven += mentions
            if mentions > 0 { tally.mentionMessages += 1 }
            tally.reactionsReceived += message.reactions.reduce(0) { $0 + $1.count }
            if message.replyToAuthorID != nil { tally.repliesSent += 1 }
            if message.replyToAuthorID == message.authorID { tally.selfReplies += 1 }
            if message.isEdited { tally.edits += 1 }
            if message.isPinned { tally.pins += 1 }
            if content.contains("http://") || content.contains("https://") { tally.links += 1 }
            if hour < 5 { tally.nightOwl += 1 }
            if (5..<8).contains(hour) { tally.earlyBird += 1 }
            if isWeekend { tally.weekend += 1 }
            if content.contains("?") { tally.questions += 1 }
            if content.contains("!") { tally.exclamations += 1 }
            if wordCount == 1 { tally.oneWord += 1 }
            if Haiku.lines(in: content) != nil { tally.haikus += 1 }
            if Wordplay.isPangram(content) { tally.pangrams += 1 }
            if Wordplay.isPalindrome(content) { tally.palindromes += 1 }
            if Wordplay.isKeyboardSmash(content) { tally.keyboardSmashes += 1 }
            if Wordplay.isNice(content) { tally.nice += 1 }
            if hour % 12 == 11 && calendar.component(.minute, from: message.timestamp) == 11 { tally.wishes += 1 }
            if content.contains(laughPattern) { tally.laughs += 1 }
            let letters = content.filter(\.isLetter)
            if letters.count >= 5 && letters == letters.uppercased() && letters != letters.lowercased() { tally.allCaps += 1 }
            if let day = calendar.ordinality(of: .day, in: .era, for: message.timestamp) {
                let previous = tally.days[day]
                tally.days[day] = ((previous?.count ?? 0) + 1, min(previous?.date ?? message.timestamp, message.timestamp))
            }
            tallies[message.authorID] = tally
        }

        // Monologues and dead chats depend on message order within each channel.
        for channelMessages in Dictionary(grouping: archive.messages, by: \.channelID).values {
            let ordered = channelMessages.sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
            var runLength = 1
            func endRun(by author: String) {
                if runLength >= monologueLength && isHuman(author) { tallies[author, default: Tally()].monologues += 1 }
            }
            for (previous, message) in zip(ordered, ordered.dropFirst()) {
                let gap = message.timestamp.timeIntervalSince(previous.timestamp)
                if gap >= deadChatGap {
                    if isHuman(previous.authorID) { tallies[previous.authorID, default: Tally()].chatKills += 1 }
                    if isHuman(message.authorID) { tallies[message.authorID, default: Tally()].chatRevivals += 1 }
                }
                if message.authorID == previous.authorID && gap <= monologueGap {
                    runLength += 1
                } else {
                    endRun(by: previous.authorID)
                    runLength = 1
                }
            }
            if let last = ordered.last { endRun(by: last.authorID) }
        }

        func name(_ id: String) -> String { archive.users[id]?.displayName ?? "Unknown (\(id.suffix(4)))" }

        /// One entry per person. With `minMessages`, people below it are left out and the blurb says so.
        func userBoard(_ id: String, _ title: String, _ blurb: String, _ category: Leaderboard.Category,
                       minMessages: Int = 0, detail: (Tally) -> String? = { _ in nil },
                       _ value: (Tally) -> Double) -> Leaderboard {
            let entries = tallies.filter { $0.value.messages >= minMessages }.map { userID, tally in
                Leaderboard.Entry(id: userID, label: name(userID), value: value(tally), detail: detail(tally), people: [userID])
            }
            let blurb = minMessages > 0 ? "\(blurb) (min. \(minMessages) messages)" : blurb
            return Leaderboard(id: id, title: title, blurb: blurb, category: category, entries: sorted(entries))
        }

        typealias Spec = (id: String, title: String, blurb: String, category: Leaderboard.Category, value: KeyPath<Tally, Int>)
        let specs: [Spec] = [
            ("messages", "Messages sent", "Who talked the most (and the least).", .activity, \.messages),
            ("words", "Words typed", "Total words across all messages.", .activity, \.words),
            ("activeDays", "Days active", "Distinct days they posted at least once.", .activity, \.dayCount),
            ("attachments", "Files & images posted", "Attachments uploaded.", .activity, \.attachments),
            ("links", "Links shared", "Messages containing a link.", .activity, \.links),
            ("mentionsGiven", "@ mentions made", "Who pings people the most.", .activity, \.mentionsGiven),
            ("mentionsReceived", "Got @'d", "Who gets pinged the most.", .activity, \.mentionsReceived),
            ("repliesSent", "Replies sent", "Messages sent as a reply.", .activity, \.repliesSent),
            ("repliesReceived", "Replies received", "Whose messages get replied to most.", .activity, \.repliesReceived),
            ("reactionsReceived", "Reactions received", "Reactions on their messages.", .reactions, \.reactionsReceived),
            ("longestMessage", "Longest single message", "Characters in their biggest wall of text.", .style, \.longestMessage),
            ("stickers", "Stickers sent", "Sticker enthusiasts.", .style, \.stickers),
            ("edits", "Messages edited", "Typo fixers and history rewriters.", .style, \.edits),
            ("pins", "Messages pinned", "Messages of theirs that got pinned.", .style, \.pins),
            ("allCaps", "ALL CAPS", "Messages typed entirely in capitals.", .style, \.allCaps),
            ("questions", "Question asker", "Messages containing a question mark.", .style, \.questions),
            ("exclamations", "Exclaimer!", "Messages containing an exclamation mark.", .style, \.exclamations),
            ("laughs", "Laugh track", "Messages with lol, lmao, haha, 😂, 💀…", .style, \.laughs),
            ("oneWord", "One-word wonder", "Messages that are exactly one word.", .style, \.oneWord),
            ("nightOwl", "Night owl", "Messages sent between midnight and 5 AM.", .timing, \.nightOwl),
            ("earlyBird", "Early bird", "Messages sent between 5 and 8 AM.", .timing, \.earlyBird),
            ("weekend", "Weekend warrior", "Messages sent on Saturday or Sunday.", .timing, \.weekend),
            ("workHours", "Work-hours messages", "Messages sent Monday to Friday, 9 AM to 5 PM.", .timing, \.workHours),
            ("images", "Images posted", "Pictures uploaded or linked (GIFs not included).", .style, \.images),
            ("gifs", "GIFs posted", "Messages with a GIF: uploads, Tenor, or Giphy.", .style, \.gifs),
            ("emojis", "Emoji typed", "Emoji in message text, including custom server emoji.", .style, \.emojis),
            ("monologues", "Monologues", "Runs of 5+ messages in a row in one channel, each within 10 minutes.", .activity, \.monologues),
            ("chatKills", "Chat killer", "Times a channel went quiet for 4+ hours right after their message.", .activity, \.chatKills),
            ("chatRevivals", "Chat reviver", "Times they posted first after a channel was quiet for 4+ hours.", .activity, \.chatRevivals),
            ("streak", "Longest daily streak", "Most days in a row with at least one message.", .activity, \.longestStreak),
            ("channelsPosted", "Channels posted in", "Different channels and threads they posted in.", .activity, \.channelCount),
            ("haikus", "Accidental haikus", "Messages that happen to be 5-7-5 haikus.", .style, \.haikus),
            ("pangrams", "Accidental pangrams", "Messages that use every letter from A to Z.", .style, \.pangrams),
            ("palindromes", "Accidental palindromes", "Messages of 3+ words whose letters read the same backward.", .style, \.palindromes),
            ("keyboardSmashes", "Keyboard smashes", "Messages that are pure home-row gibberish, like asdfjkl.", .style, \.keyboardSmashes),
            ("nice", "Nice.", "Messages with a 69 or 420 in them.", .style, \.nice),
            ("wishes", "11:11 wishes", "Messages sent at exactly 11:11, AM or PM.", .timing, \.wishes),
            ("selfReplies", "Self-replies", "Replies to their own messages.", .activity, \.selfReplies),
            ("imageMessages", "Messages with images", "Messages with at least one image (GIFs not included).", .style, \.imageMessages),
            ("emojiMessages", "Messages with emoji", "Messages with at least one emoji typed in the text.", .style, \.emojiMessages),
            ("mentionMessages", "Messages with @mentions", "Messages that @ at least one other person.", .activity, \.mentionMessages),
        ]
        var boards = specs.map { spec in
            userBoard(spec.id, spec.title, spec.blurb, spec.category) { Double($0[keyPath: spec.value]) }
        }
        boards.append(userBoard("averageWords", "Average words per message",
                                "Essay writers vs. one-word repliers (min. 10 messages).", .style) { tally in
            tally.messages >= 10 ? Double(tally.words) / Double(tally.messages) : 0
        })
        boards.append(userBoard("averageLength", "Average message length", "Characters per message.", .style,
                                minMessages: rateMinimum) { Double($0.characters) / Double($0.messages) })
        boards.append(userBoard("reactionsPerMessage", "Reactions per message", "Average reactions on each message.", .reactions,
                                minMessages: rateMinimum) { Double($0.reactionsReceived) / Double($0.messages) })
        boards.append(userBoard("editRate", "% of messages edited", "Share of their messages they went back and edited.", .style,
                                minMessages: rateMinimum) { Double($0.edits) * 100 / Double($0.messages) })
        boards.append(userBoard("messagesTenPlus", "Messages sent (10+ club)", "Message counts, leaving out people who barely posted.", .activity,
                                minMessages: 10) { Double($0.messages) })
        let dayFormat = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: timeZone)
        boards.append(userBoard("bestDay", "Biggest single day", "Most messages they sent in one day.", .activity,
                                detail: { bestDay($0)?.date.formatted(dayFormat) }) { Double(bestDay($0)?.count ?? 0) })

        if hasReactors {
            boards.append(userBoard("reactionsGiven", "Reactions given", "Who reacts the most.", .reactions) { Double($0.reactionsGiven) })
            boards.append(userBoard("selfReacts", "Self-reactor", "Reacted to their own message.", .reactions) { Double($0.selfReacts) })
        }

        boards.append(Leaderboard(id: "duos", title: "Duos", blurb: "Pairs who reply to and @ each other the most.",
                                  category: .pairs, entries: sorted(duoEntries(archive, name: name))))
        boards.append(Leaderboard(id: "jinxes", title: "Jinxes", blurb: "Pairs who sent the same message within 10 seconds of each other.",
                                  category: .pairs, entries: sorted(jinxEntries(archive, name: name))))

        let channelNames = Dictionary(archive.channels.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        boards.append(Leaderboard(
            id: "topChannels", title: "Busiest channels", blurb: "Messages per channel.", category: .server,
            entries: sorted(channelCounts.map { .init(id: $0.key, label: "#" + (channelNames[$0.key] ?? $0.key), value: Double($0.value)) })))
        boards.append(Leaderboard(
            id: "busiestHours", title: "Busiest hours", blurb: "Messages by hour of day (\(timeZone.identifier)).", category: .server,
            entries: sorted(hourCounts.map { .init(id: String($0.key), label: hourLabel($0.key), value: Double($0.value)) })))
        boards.append(Leaderboard(
            id: "topReactionEmojis", title: "Top reaction emoji", blurb: "Most-used reactions.", category: .server,
            entries: sorted(emojiCounts.map { .init(id: $0.key, label: $0.key, value: Double($0.value)) })))

        let reactedMessages: [(message: ArchivedMessage, count: Int)] = archive.messages.compactMap { message in
            let count = message.reactions.reduce(0) { $0 + $1.count }
            return count > 0 ? (message, count) : nil
        }
        let mostReacted: [Leaderboard.Entry] = reactedMessages
            .sorted { $0.count > $1.count }
            .prefix(25)
            .map { item in
                Leaderboard.Entry(id: item.message.id, label: name(item.message.authorID), value: Double(item.count),
                                  detail: String(item.message.content.prefix(120)), people: [item.message.authorID])
            }
        let longest: [Leaderboard.Entry] = archive.messages
            .filter { isHuman($0.authorID) }
            .map { message in
                Leaderboard.Entry(id: message.id, label: name(message.authorID), value: Double(message.content.count),
                                  detail: String(message.content.prefix(120)), people: [message.authorID])
            }
        boards.append(Leaderboard(id: "longestMessages", title: "Longest messages",
                                  blurb: "The single longest messages, in characters.", category: .style,
                                  entries: Array(sorted(longest).prefix(25))))
        boards.append(Leaderboard(id: "mostReactedMessages", title: "Most-reacted messages",
                                  blurb: "The messages that got the biggest response.", category: .server, entries: mostReacted))
        return boards + trendBoards(for: archive)
    }

    /// Trendsetter boards: one row per person who started something 3+ others copied, ranked by their best one.
    static func trendBoards(for archive: ServerArchive) -> [Leaderboard] {
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }
        func name(_ id: String) -> String { archive.users[id]?.displayName ?? "Unknown (\(id.suffix(4)))" }
        let ordered = archive.messages
            .filter { isHuman($0.authorID) }
            .sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }

        let phraseUses = ordered.lazy.map { Trendsetter.Use($0.authorID, $0.timestamp, Trendsetter.phrases(in: $0.content)) }
        // Reactions have no time of their own, so a reactor counts as using the emoji when the message was sent.
        let emojiUses = ordered.lazy.flatMap { message in
            let reactions = message.reactions.filter { $0.emojiKey.contains(":") }.flatMap { reaction in
                (reaction.userIDs ?? []).filter(isHuman).map { Trendsetter.Use($0, message.timestamp, [reaction.emojiKey]) }
            }
            return [Trendsetter.Use(message.authorID, message.timestamp, Trendsetter.emojiAndGIFs(in: message))] + reactions
        }

        func board(_ id: String, _ title: String, _ blurb: String, _ trends: [Trendsetter.Trend]) -> Leaderboard {
            let entries = Trendsetter.bestPerPerson(trends).map { trend in
                Leaderboard.Entry(id: trend.originator, label: name(trend.originator), value: Double(trend.adopters),
                                  detail: "started \(Trendsetter.display(trend.item)) — picked up by \(trend.adopters) people",
                                  people: [trend.originator])
            }
            return Leaderboard(id: id, title: title, blurb: blurb, category: .style, entries: sorted(entries))
        }
        return [
            board("trendsetters", "Trendsetters", "Started a 2–4-word phrase that 3+ other people said later. Ranked by their best one.",
                  Trendsetter.trends(phraseUses, rangeStart: archive.rangeStart)),
            board("emojiTrendsetters", "Emoji & GIF trendsetters",
                  "First to use a custom emoji or GIF that 3+ other people used later. Ranked by their best one.",
                  Trendsetter.trends(emojiUses, rangeStart: archive.rangeStart)),
        ]
    }

    /// Every message by a person that happens to be a haiku, oldest first.
    static func haikus(for archive: ServerArchive) -> [Haiku.Found] {
        let channelNames = Dictionary(archive.channels.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return archive.messages
            .filter { archive.users[$0.authorID]?.isBot != true }
            .sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
            .compactMap { message in
                Haiku.lines(in: message.content).map { lines in
                    Haiku.Found(messageID: message.id, lines: lines,
                                author: archive.users[message.authorID]?.displayName ?? "Unknown (\(message.authorID.suffix(4)))",
                                authorID: message.authorID,
                                channel: "#" + (channelNames[message.channelID] ?? message.channelID), date: message.timestamp)
                }
            }
    }

    // MARK: After Hours

    /// No Shame only ranks people with at least this many messages across the whole server.
    static let noShameMinimum = 20
    /// Silent Witness only ranks people who reacted at least this many times in NSFW channels.
    static let silentWitnessMinimum = 10
    /// Emoji with their own After Hours award, by board ID.
    private static let spicyEmoji: [(boardID: String, emoji: Character)] = [
        ("nsfwEggplant", "🍆"), ("nsfwPeach", "🍑"), ("nsfwSplash", "💦"),
    ]

    private struct AfterHoursTally {
        var messages = 0, allMessages = 0, images = 0, reactionsReceived = 0, afterDark = 0, reactionsGiven = 0
        var emoji: [Character: Int] = [:]
    }

    /// Boards for the 🔞 After Hours awards, counting only messages in `nsfwChannels`.
    /// The reactor boards are empty when the archive has no reactor data for those channels.
    static func afterHoursBoards(for archive: ServerArchive, nsfwChannels: Set<String>, timeZone: TimeZone) -> [Leaderboard] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var tallies: [String: AfterHoursTally] = [:]
        for (id, user) in archive.users where !user.isBot { tallies[id] = AfterHoursTally() }
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }
        var hasReactors = false

        for message in archive.messages {
            let isAuthorHuman = isHuman(message.authorID)
            if isAuthorHuman { tallies[message.authorID, default: AfterHoursTally()].allMessages += 1 }
            guard nsfwChannels.contains(message.channelID) else { continue }

            for reaction in message.reactions {
                guard let reactors = reaction.userIDs else { continue }
                hasReactors = true
                let spicy = reaction.emoji.count == 1 ? reaction.emoji.first : nil
                for reactor in reactors where isHuman(reactor) {
                    tallies[reactor, default: AfterHoursTally()].reactionsGiven += 1
                    if let spicy { tallies[reactor, default: AfterHoursTally()].emoji[spicy, default: 0] += 1 }
                }
            }

            guard isAuthorHuman else { continue }
            var tally = tallies[message.authorID] ?? AfterHoursTally()
            tally.messages += 1
            tally.images += imageCount(message) + (containsGIF(message) ? 1 : 0)
            tally.reactionsReceived += message.reactions.reduce(0) { $0 + $1.count }
            if calendar.component(.hour, from: message.timestamp) < 4 { tally.afterDark += 1 }
            for character in message.content where spicyEmoji.contains(where: { $0.emoji == character }) {
                tally.emoji[character, default: 0] += 1
            }
            tallies[message.authorID] = tally
        }

        func name(_ id: String) -> String { archive.users[id]?.displayName ?? "Unknown (\(id.suffix(4)))" }
        func board(_ id: String, _ title: String, _ blurb: String,
                   including: (AfterHoursTally) -> Bool = { _ in true }, _ value: (AfterHoursTally) -> Double) -> Leaderboard {
            let entries = tallies.filter { including($0.value) }.map { userID, tally in
                Leaderboard.Entry(id: userID, label: name(userID), value: value(tally), people: [userID])
            }
            return Leaderboard(id: id, title: title, blurb: blurb, category: .afterHours, entries: sorted(entries))
        }

        var boards = [
            board("nsfwMessages", "NSFW messages", "Messages posted in NSFW channels.") { Double($0.messages) },
            board("nsfwImages", "NSFW images & GIFs", "Images and GIFs posted in NSFW channels.") { Double($0.images) },
            board("nsfwReactionsReceived", "NSFW reactions received", "Reactions on their messages in NSFW channels.") {
                Double($0.reactionsReceived)
            },
            board("nsfwAfterDark", "NSFW after dark", "NSFW-channel messages sent between midnight and 4 AM.") { Double($0.afterDark) },
            board("nsfwShare", "% of messages in NSFW", "Share of all their messages that went to NSFW channels (min. \(noShameMinimum) messages)",
                  including: { $0.allMessages >= noShameMinimum }) { Double($0.messages) * 100 / Double($0.allMessages) },
            board("nsfwLurker", "NSFW lurker", "Reactions given in NSFW channels per message posted there, plus one "
                  + "(min. \(silentWitnessMinimum) reactions given)",
                  including: { hasReactors && $0.reactionsGiven >= silentWitnessMinimum }) {
                Double($0.reactionsGiven) / Double($0.messages + 1)
            },
            board("nsfwReactionsGiven", "NSFW reactions given", "Reactions they gave in NSFW channels.",
                  including: { _ in hasReactors }) { Double($0.reactionsGiven) },
        ]
        for (id, emoji) in spicyEmoji {
            boards.append(board(id, "\(emoji) used", "\(emoji) typed or reacted with in NSFW channels.") { Double($0.emoji[emoji] ?? 0) })
        }
        return boards
    }

    /// The day with the most messages; ties go to the earlier day.
    private static func bestDay(_ tally: Tally) -> (count: Int, date: Date)? {
        tally.days.values.max { $0.count != $1.count ? $0.count < $1.count : $0.date > $1.date }
    }

    /// Replies and @mentions between two people, counted once per message.
    private static func duoEntries(_ archive: ServerArchive, name: (String) -> String) -> [Leaderboard.Entry] {
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }
        var pairs: [String: Int] = [:]
        for message in archive.messages where isHuman(message.authorID) {
            let partners = Set(message.mentionedUserIDs + [message.replyToAuthorID].compactMap { $0 })
            for partner in partners where partner != message.authorID && isHuman(partner) {
                pairs[pairKey(message.authorID, partner), default: 0] += 1
            }
        }
        return pairEntries(pairs, name: name)
    }

    /// Two people sending the same text in one channel within `jinxWindow`, one pair per jinx.
    private static func jinxEntries(_ archive: ServerArchive, name: (String) -> String) -> [Leaderboard.Entry] {
        var pairs: [String: Int] = [:]
        for jinx in jinxes(in: archive) {
            pairs[pairKey(jinx.earlier.authorID, jinx.later.authorID), default: 0] += 1
        }
        return pairEntries(pairs, name: name)
    }

    /// Every jinx: a message and the closest earlier one by someone else in the same channel, within `jinxWindow`,
    /// that says the same thing. Each message jinxes at most once, so a pile-on of "lol" doesn't count every pair.
    static func jinxes(in archive: ServerArchive) -> [(earlier: ArchivedMessage, later: ArchivedMessage)] {
        let said = archive.messages.compactMap { message -> (message: ArchivedMessage, text: String)? in
            guard archive.users[message.authorID]?.isBot != true, let text = Wordplay.jinxText(message.content) else { return nil }
            return (message, text)
        }
        var found: [(earlier: ArchivedMessage, later: ArchivedMessage)] = []
        for channelSaid in Dictionary(grouping: said, by: \.message.channelID).values {
            let ordered = channelSaid.sorted { ($0.message.timestamp, $0.message.id) < ($1.message.timestamp, $1.message.id) }
            for (index, current) in ordered.enumerated() {
                let earlier = ordered[..<index].reversed()
                    .prefix { current.message.timestamp.timeIntervalSince($0.message.timestamp) <= jinxWindow }
                guard let match = earlier.first(where: { $0.text == current.text && $0.message.authorID != current.message.authorID })
                else { continue }
                found.append((match.message, current.message))
            }
        }
        return found
    }

    /// The same key whichever way round the two people come.
    private static func pairKey(_ one: String, _ other: String) -> String {
        [one, other].sorted().joined(separator: "|")
    }

    /// One row per pair, labeled "Alice & Bob" in alphabetical order, about both people.
    private static func pairEntries(_ counts: [String: Int], name: (String) -> String) -> [Leaderboard.Entry] {
        counts.map { key, count in
            let ids = key.split(separator: "|").map(String.init)
            let names = ids.map(name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return Leaderboard.Entry(id: key, label: names.joined(separator: " & "), value: Double(count), people: ids)
        }
    }

    /// Images uploaded (by type or file extension) plus image link previews. GIFs are counted separately.
    private static func imageCount(_ message: ArchivedMessage) -> Int {
        let uploads = message.attachments.filter { attachment in
            if let type = attachment.contentType { return type.hasPrefix("image/") && type != "image/gif" }
            return imageExtensions.contains((attachment.filename as NSString).pathExtension.lowercased())
        }
        return uploads.count + message.embeds.filter { $0.type == "image" }.count
    }

    private static func containsGIF(_ message: ArchivedMessage) -> Bool {
        message.attachments.contains { $0.contentType == "image/gif" || $0.filename.lowercased().hasSuffix(".gif") }
            || message.embeds.contains { $0.type == "gifv" }
            || gifHosts.contains { message.content.localizedCaseInsensitiveContains($0) }
    }

    /// Custom emoji like `<:pog:123>` plus Unicode emoji (skin tones and ZWJ families count as one).
    /// Plain digits, `#` and `*` are technically emoji, so those only count with the emoji variation selector.
    private static func emojiCount(_ content: String) -> Int {
        let custom = content.matches(of: customEmojiPattern).count
        let unicode = content.replacing(customEmojiPattern, with: "").filter { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation
                || (first.properties.isEmoji && character.unicodeScalars.contains("\u{FE0F}"))
        }.count
        return custom + unicode
    }

    /// Highest value first; ties broken alphabetically so results are stable.
    static func sorted(_ entries: [Leaderboard.Entry]) -> [Leaderboard.Entry] {
        entries.sorted { $0.value != $1.value ? $0.value > $1.value : $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    private static func hourLabel(_ hour: Int) -> String {
        let suffix = hour < 12 ? "AM" : "PM"
        let display = hour % 12 == 0 ? 12 : hour % 12
        return "\(display) \(suffix)"
    }
}
