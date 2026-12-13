import Foundation
import Testing
@testable import DiscordRecapBot

/// Per-message rates for the Per message and Both scoring modes: "53% of their messages", "1.4 replies per message".
struct RateBoardTests {

    let stats = RecapStatsTests()

    // MARK: Messages with at least one

    @Test func countsMessagesWithAtLeastOneImageEmojiOrMention() {
        let png = ArchivedAttachment(filename: "a.png", contentType: "image/png")
        let boards = RecapStats.leaderboards(for: stats.archive([
            stats.message("1", by: "alice", "two pics 😂😂 <:pog:123>", mentions: ["bob", "carl"], files: [png, png]),
            stats.message("2", by: "alice", "one more", mentions: ["alice"], files: [png]),
            stats.message("3", by: "alice", "nothing here"),
            stats.message("4", by: "bob", "hey 👋", mentions: ["alice", "alice"]),
        ]), timeZone: stats.utc)
        #expect(stats.value("Alice", in: stats.board("images", boards)) == 3)
        #expect(stats.value("Alice", in: stats.board("imageMessages", boards)) == 2)
        #expect(stats.value("Alice", in: stats.board("emojis", boards)) == 3)
        #expect(stats.value("Alice", in: stats.board("emojiMessages", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("emojiMessages", boards)) == 1)
        // Mentions follow Ping Machine's rule: distinct humans, never yourself.
        #expect(stats.value("Alice", in: stats.board("mentionMessages", boards)) == 1)
        #expect(stats.value("Bob", in: stats.board("mentionMessages", boards)) == 1)
        #expect(stats.value("Carl", in: stats.board("mentionMessages", boards)) == 0)
    }

    @Test func theMessagesWithAtLeastOneBoardsNeverRankOnTheRecapSlide() {
        let png = ArchivedAttachment(filename: "a.png", contentType: "image/png")
        let boards = RecapStats.leaderboards(for: stats.archive([
            stats.message("1", by: "alice", "pic 😂", mentions: ["bob"], files: [png]),
        ]), timeZone: stats.utc)
        let ranked = Set(PersonalRecap.bestRanks(for: "alice", boards: boards, awards: [], limit: 100).map(\.boardID))
        #expect(ranked.contains("images"))
        #expect(ranked.isDisjoint(with: ["imageMessages", "emojiMessages", "mentionMessages"]))
    }
}
