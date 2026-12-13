import Foundation

/// One person's `!recap` slide: the awards they won, their best ranks, their most-liked message, and their favorite
/// emoji and GIF. Pure data; `RecapSlideView` draws it.
///
/// The rules:
/// - Ranks come from per-person boards only (every row is one person, keyed by their ID). Pair boards, server-wide
///   boards, single-message boards, After Hours, and the "10+ club" copy of Messages sent are left out, as are boards
///   whose every award the host hid.
/// - A rank counts only people above zero, and equal values share a rank (two people tied at the top are both 1st).
/// - Ranks follow the scoring mode: Totals ranks counts; Per message ranks a rate-able award's board by rate (among
///   people with the minimum messages); Both keeps whichever of the two is better (lower rank, then more people on the
///   board, then the count). Someone below the minimum keeps their count rank.
/// - The best `rankLimit` ranks are kept: lowest rank first, then the board with more people on it (1st of 30 beats
///   1st of 3), then the board's order in the results.
/// - Awards are the true winners (no per-person limit) of the shown awards, ties and pairs included, in grid order;
///   with the scoring mode, a rate-able award goes to its per-message winner too (or instead, in Per message).
/// - Favorites skip NSFW channels and bots, so the slide is safe to post anywhere.
nonisolated struct PersonalRecap: Hashable, Sendable {
    /// How many ranks the slide has room for.
    static let rankLimit = 12

    struct Rank: Identifiable, Hashable, Sendable {
        var boardID: String
        var emoji: String
        var title: String
        /// 1 for the top; people tied on a value share a rank.
        var rank: Int
        /// People on the board above zero.
        var entrants: Int
        /// The person's value with its unit, e.g. "18,402" or "96 days".
        var value: String
        /// Their slice of the server-wide total, e.g. "17% of all messages", on boards that have one. Never on a rate rank.
        var share: ShareOfTotal.Share? = nil
        /// Their per-message row when this is a rate rank ("53%", "of their messages", "412 of 777"); nil for a count rank.
        /// `value` then reads "53% of their messages".
        var rate: RateBoard.Row? = nil
        var id: String { boardID }
    }

    struct WonAward: Identifiable, Hashable, Sendable {
        var id: String
        var emoji: String
        var name: String
        /// Whoever they share it with: people tied with them, or their pair partner.
        var sharedWith: [String] = []
    }

    /// A person's most-used emoji and most-posted GIF.
    struct Favorites: Hashable, Sendable {
        /// The emoji as people see it: "😭", or ":pog:" for a custom emoji.
        var emoji: String?
        /// The server emoji behind `emoji` when it's a custom one like ":wellyes:", so its image can be drawn. Nil for Unicode.
        var customEmoji: CustomEmoji?
        /// Messages it was typed in plus reactions they added with it.
        var emojiCount = 0
        var gif: GIFRef?
        var gifCount = 0
        /// Every GIF tied with `gif` for most posted, first posted first (the default favorite leads). Empty without a tie,
        /// and when the tied GIFs were each posted only once.
        var tiedGIFs: [GIFRef] = []
        /// When they never posted a GIF twice, the reactions on the one picked as their "crowd favorite" (most reacted).
        /// Nil otherwise, including when nobody reacted to any of their GIFs (then the most recent one is shown).
        var gifReactions: Int?

        /// What the slide says under the GIF: "2 times", or "Crowd favorite · 5 reactions".
        var gifDetail: String {
            if let gifReactions {
                return "Crowd favorite · \(gifReactions.formatted()) \(gifReactions == 1 ? "reaction" : "reactions")"
            }
            return "\(gifCount.formatted()) \(gifCount == 1 ? "time" : "times")"
        }

        /// Every GIF they posted, for the host to pick from: most posted first, then most reactions, then most recent.
        /// Empty when they posted only one GIF.
        var gifChoices: [GIFChoice] = []

        /// Whether the host can pick between several equally posted GIFs.
        var hasGIFTie: Bool { tiedGIFs.count > 1 }

        /// Whether the host can swap their favorite GIF for another one they posted.
        var canPickGIF: Bool { gifChoices.count > 1 }

        /// The Recaps page's hint on a pickable GIF: "1 of 3 tied · click to pick" for a tie, else "click to change".
        /// Nil when there's nothing else to pick.
        var gifPickBadge: String? {
            if hasGIFTie, let index = tiedGIFs.firstIndex(where: { $0.key == gif?.key }) {
                return "\(index + 1) of \(tiedGIFs.count) tied · click to pick"
            }
            return canPickGIF ? "click to change" : nil
        }

        /// These favorites with the host's pick as the GIF, when it's one they posted. Otherwise (no pick, the one
        /// already shown, or a GIF they no longer have) they're unchanged.
        func pickingGIF(_ key: String?) -> Favorites {
            guard let key, key != gif?.key, let picked = gifChoices.first(where: { $0.ref.key == key }) else { return self }
            var favorites = self
            favorites.gif = picked.ref
            favorites.gifCount = picked.count
            favorites.gifReactions = nil
            return favorites
        }
    }

    /// One GIF someone posted, with how often and the reactions on those posts.
    struct GIFChoice: Hashable, Sendable {
        var ref: GIFRef
        var count: Int
        var reactions: Int

        /// "2 times · 1 reaction", or just "1 time" without reactions.
        var detail: String {
            let times = "\(count.formatted()) \(count == 1 ? "time" : "times")"
            guard reactions > 0 else { return times }
            return "\(times) · \(reactions.formatted()) \(reactions == 1 ? "reaction" : "reactions")"
        }
    }

    var userID: String
    var name: String
    var serverName: String
    var awards: [WonAward] = []
    var ranks: [Rank] = []
    var likedMessage: LikedMessage?
    /// The liked message's count with the like rule's unit, e.g. "42 reactions". Empty without a message.
    var likeCountLabel = ""
    var favorites = Favorites()

    /// Whether there's anything at all to put on the slide.
    var hasContent: Bool {
        !awards.isEmpty || !ranks.isEmpty || likedMessage != nil || favorites.emoji != nil || favorites.gif != nil
    }

    // MARK: Ranks

    /// Boards that never rank: a duplicate of Messages sent, boards of single messages, and the per-message rates'
    /// "messages with at least one" counts, which echo Images, Emoji, and @mentions.
    private static let skippedBoardIDs: Set<String> = ["messagesTenPlus", "longestMessages", "mostReactedMessages", MostLiked.boardID,
                                                       "imageMessages", "emojiMessages", "mentionMessages"]
    private static let skippedCategories: Set<Leaderboard.Category> = [.pairs, .server, .mosts, .afterHours]

    /// Emoji for boards no award uses.
    private static let boardEmoji: [String: String] = [
        "words": "📝", "activeDays": "📅", "attachments": "📎", "repliesSent": "↩️", "longestMessage": "📏",
        "stickers": "🏷️", "exclamations": "❗", "oneWord": "☝️", "averageWords": "📖", "reactionsGiven": "🫡",
        "selfReacts": "🤳",
    ]

    /// The person's best ranks, best first. `awards` supply each board's emoji (and a custom award's name);
    /// boards in `hiddenBoardIDs` are skipped. `shares` give each rank its share of the server-wide total. `scoring`
    /// decides whether a rate-able award's board ranks by count or by rate.
    static func bestRanks(for userID: String, boards: [Leaderboard], awards: [Award], hiddenBoardIDs: Set<String> = [],
                          shares: ShareOfTotal = ShareOfTotal(), scoring: ScoringSettings = ScoringSettings(),
                          limit: Int = rankLimit) -> [Rank] {
        let ranks = boards.enumerated().compactMap { index, board -> (rank: Rank, order: Int)? in
            guard !skippedCategories.contains(board.category), !skippedBoardIDs.contains(board.id),
                  !hiddenBoardIDs.contains(board.id),
                  board.entries.allSatisfy({ $0.people == [$0.id] }),
                  let mine = board.entries.first(where: { $0.id == userID }), mine.value > 0 else { return nil }
            let award = awards.first { $0.boardID == board.id }
            var rank = Rank(boardID: board.id, emoji: award?.emoji ?? boardEmoji[board.id] ?? "📊",
                            title: award.map { $0.isCustom ? $0.name : board.title } ?? board.title,
                            rank: 1 + board.entries.count { $0.value > mine.value },
                            entrants: board.entries.count { $0.value > 0 },
                            value: valueText(mine, boardID: board.id),
                            share: shares.share(value: mine.value, boardID: board.id))
            if let rated = rateRank(for: userID, boardID: board.id, boards: boards, awards: awards, scoring: scoring),
               scoring.mode == .perMessage || (rated.rank, -rated.entrants) < (rank.rank, -rank.entrants) {
                rank.rank = rated.rank
                rank.entrants = rated.entrants
                rank.rate = rated.row
                rank.value = "\(rated.row.valueText) \(rated.row.captionText)"
                rank.share = nil
            }
            return (rank, index)
        }
        return ranks
            .sorted { ($0.rank.rank, -$0.rank.entrants, $0.order) < ($1.rank.rank, -$1.rank.entrants, $1.order) }
            .prefix(limit)
            .map(\.rank)
    }

    /// The person's rank on a rate-able award's per-message board, when the mode uses rates, the board is a rate-able
    /// award's, and they have the minimum messages and a rate above zero.
    private static func rateRank(for userID: String, boardID: String, boards: [Leaderboard], awards: [Award],
                                 scoring: ScoringSettings) -> (rank: Int, entrants: Int, row: RateBoard.Row)? {
        guard scoring.mode.usesRates,
              let award = awards.first(where: { $0.boardID == boardID && RateBoard.isRateable($0.id) }),
              let board = RateBoard.board(awardID: award.id, boards: boards, minMessages: scoring.minMessages),
              let mine = board.rows.first(where: { $0.id == userID }), mine.rate > 0 else { return nil }
        return (1 + board.rows.count { $0.rate > mine.rate }, board.rows.count { $0.rate > 0 }, mine)
    }

    /// Boards every one of whose awards the host chose to hide. A board shared with a shown award stays.
    static func hiddenBoardIDs(awards: [Award], settings: AwardSettings) -> Set<String> {
        let byBoard = Dictionary(grouping: awards, by: \.boardID)
        return Set(byBoard.filter { _, awards in awards.allSatisfy { settings.overrides[$0.id] == .hide } }.keys)
    }

    /// A board value with its unit.
    static func valueText(_ entry: Leaderboard.Entry, boardID: String) -> String {
        let number = AwardShow.format(entry.value)
        func plural(_ one: String, _ many: String) -> String { "\(number) \(entry.value == 1 ? one : many)" }
        switch boardID {
        case "streak", "activeDays": return plural("day", "days")
        case "editRate": return "\(number)%"
        case "averageLength", "longestMessage": return plural("character", "characters")
        case "averageWords": return plural("word", "words")
        case "reactionsPerMessage": return "\(number) per message"
        case "channelsPosted": return plural("channel", "channels")
        case "trendsetters", "emojiTrendsetters": return "copied by \(number)"
        case "bestDay": return entry.detail.map { "\(number) on \($0)" } ?? number
        default: return number
        }
    }

    // MARK: Awards

    /// The awards this person won, in grid order. `awards` should be the shown ones; `boards` have hidden people taken out.
    /// `names` turns a partner's or co-winner's ID into their name. `scoring` decides who wins the rate-able awards;
    /// in Both, either winner has won it, and it's shared with nobody unless they tied on their side.
    static func awardsWon(by userID: String, awards: [Award], boards: [Leaderboard], names: [String: String],
                          scoring: ScoringSettings = ScoringSettings()) -> [WonAward] {
        let ordered = Award.Column.allCases.flatMap { $0.awards(from: awards) }
        let rateBoards = scoring.rateBoards(for: ordered, boards: boards)
        let outcome = AwardCap.apply(to: scoring.contests(for: ordered, boards: boards, rateBoards: rateBoards), limit: nil)
        return ordered.compactMap { award in
            let sides = [outcome.winners(of: award.id, .count), outcome.winners(of: award.id, .perMessage)]
            guard let entries = sides.first(where: { $0.contains { $0.people.contains(userID) } }) else { return nil }
            let others = entries.flatMap { entry in
                entry.people.isEmpty ? [entry.id] : entry.people
            }.filter { $0 != userID }
            return WonAward(id: award.id, emoji: award.emoji, name: award.name,
                            sharedWith: others.map { id in names[id] ?? entries.first { $0.id == id }?.label ?? id })
        }
    }

    // MARK: Most-liked message

    /// The person's most-liked message, or nil when they're hidden or none of theirs got a like.
    static func likedMessage(by userID: String, in mostLiked: MostLiked, hidden: Set<String>) -> LikedMessage? {
        hidden.contains(userID) ? nil : mostLiked.mostLikedMessage(by: userID)
    }

    // MARK: Favorites

    /// Everyone's favorite emoji and GIF, by user ID, from messages outside `excludedChannels`. Bots are left out.
    /// Emoji: each message it's typed in, plus each reaction they added with it (when the scan read reactors).
    /// Ties go to the emoji's key. GIF: most posts, then the one they posted first, then by key; GIFs tied on posts are
    /// listed in `tiedGIFs` so the host can pick (see `ServerResults.gifPicks`). Someone who never posted a GIF twice
    /// gets their most reacted one instead (see `Favorites.gifReactions`).
    static func favorites(in archive: ServerArchive, excludingChannels excluded: Set<String>) -> [String: Favorites] {
        func isHuman(_ id: String) -> Bool { archive.users[id]?.isBot != true }
        var emoji: [String: [String: (label: String, id: String, count: Int)]] = [:]
        var gifs: [String: [String: (gif: ServerMosts.FoundGIF, count: Int, first: Date, last: Date, reactions: Int,
                                     sources: [GIFSource])]] = [:]

        for message in archive.messages where !excluded.contains(message.channelID) {
            for reaction in message.reactions {
                guard let reactors = reaction.userIDs else { continue }
                let (key, id, label) = ServerMosts.emojiKey(forReaction: reaction)
                for reactor in Set(reactors) where isHuman(reactor) {
                    emoji[reactor, default: [:]][key, default: (label, id, 0)].count += 1
                }
            }
            let author = message.authorID
            guard isHuman(author) else { continue }
            for (key, id, label) in ServerMosts.typedEmoji(in: message.content) {
                emoji[author, default: [:]][key, default: (label, id, 0)].count += 1
            }
            for gif in ServerMosts.gifs(in: message) {
                var tally = gifs[author, default: [:]][gif.key] ?? (gif, 0, message.timestamp, message.timestamp, 0, [])
                tally.count += 1
                tally.reactions += message.reactions.reduce(0) { $0 + $1.count }
                if message.timestamp > tally.last { tally.last = message.timestamp }
                if tally.sources.count < 3 { tally.sources.append(GIFSource(channelID: message.channelID, messageID: message.id)) }
                if message.timestamp < tally.first { tally.first = message.timestamp }
                if tally.gif.isGeneric && !gif.isGeneric { tally.gif.label = gif.label; tally.gif.isGeneric = false }
                if tally.gif.link == nil { tally.gif.link = gif.link }
                gifs[author, default: [:]][gif.key] = tally
            }
        }

        var favorites: [String: Favorites] = [:]
        for (person, counts) in emoji {
            guard let best = counts.min(by: { ($1.value.count, $0.key) < ($0.value.count, $1.key) }) else { continue }
            favorites[person, default: Favorites()].emoji = best.value.label
            favorites[person, default: Favorites()].emojiCount = best.value.count
            favorites[person, default: Favorites()].customEmoji = CustomEmoji(entryID: best.value.id)
        }
        for (person, counts) in gifs {
            let ranked = counts.sorted { ($1.value.count, $0.value.first, $0.key) < ($0.value.count, $1.value.first, $1.key) }
            guard let top = ranked.first?.value.count else { continue }
            func ref(_ key: String, _ tally: (gif: ServerMosts.FoundGIF, count: Int, first: Date, last: Date, reactions: Int,
                                               sources: [GIFSource])) -> GIFRef {
                GIFRef(key: key, label: tally.gif.label, link: tally.gif.link, sources: tally.sources)
            }
            let tied = ranked.prefix { $0.value.count == top }.map(ref)
            favorites[person, default: Favorites()].gif = tied.first
            favorites[person, default: Favorites()].gifCount = top
            // Never posted one twice: the most reacted is their crowd favorite (tie, or no reactions → most recent).
            if top == 1, tied.count > 1, let crowd = counts.max(by: {
                ($0.value.reactions, $0.value.last, $0.key) < ($1.value.reactions, $1.value.last, $1.key)
            }) {
                favorites[person, default: Favorites()].gif = ref(crowd.key, crowd.value)
                favorites[person, default: Favorites()].gifReactions = crowd.value.reactions > 0 ? crowd.value.reactions : nil
            }
            if counts.count > 1 {
                favorites[person, default: Favorites()].gifChoices = counts.sorted {
                    ($1.value.count, $1.value.reactions, $1.value.last, $0.key) < ($0.value.count, $0.value.reactions, $0.value.last, $1.key)
                }.map { GIFChoice(ref: ref($0.key, $0.value), count: $0.value.count, reactions: $0.value.reactions) }
            }
            // GIFs posted once each aren't a real tie, so there's nothing to pick.
            favorites[person, default: Favorites()].tiedGIFs = tied.count > 1 && top >= 2 ? tied : []
        }
        return favorites
    }
}

// MARK: A server's recaps

nonisolated extension ServerResults {
    /// This person's recap, or nil for a bot, someone hidden from the results, or someone with nothing to show.
    /// `rareShares` is when the rare awards' ranks show their share of the total; `scoring` is the show's scoring mode.
    func recap(for userID: String, rareShares: ShareOfTotal.RareRule = ShareOfTotal.RareRule(),
               scoring: ScoringSettings = ScoringSettings()) -> PersonalRecap? {
        guard let user = archive.users[userID], !user.isBot, !hidden.contains(userID) else { return nil }
        let awards = shownAwards(self.awards)
        var recap = PersonalRecap(userID: userID, name: user.displayName, serverName: archive.guildName)
        recap.awards = PersonalRecap.awardsWon(by: userID, awards: awards, boards: boards,
                                               names: archive.users.mapValues(\.displayName), scoring: scoring)
        recap.ranks = PersonalRecap.bestRanks(for: userID, boards: boards, awards: self.awards,
                                              hiddenBoardIDs: PersonalRecap.hiddenBoardIDs(awards: self.awards, settings: awardSettings),
                                              shares: shares(rareRule: rareShares), scoring: scoring)
        if let liked = PersonalRecap.likedMessage(by: userID, in: mostLiked, hidden: hidden) {
            recap.likedMessage = liked
            recap.likeCountLabel = mostLiked.rule.countLabel(liked.likes)
        }
        recap.favorites = (recapFavorites[userID] ?? PersonalRecap.Favorites()).pickingGIF(gifPicks[userID])
        return recap.hasContent ? recap : nil
    }

    /// Everyone who gets a recap, sorted by name.
    var recapMembers: [ArchivedUser] {
        archive.users.values
            .filter { recap(for: $0.id) != nil }
            .sorted { ($0.displayName.localizedLowercase, $0.id) < ($1.displayName.localizedLowercase, $1.id) }
    }
}
