import Foundation
import Testing
@testable import DiscordRecapBot

/// The chat bubble with someone's top emoji that pops up by their avatar on the stage reveal and their `!recap` slide.
struct EmojiBubbleTests {

    func favorites(_ emoji: String?, count: Int = 5, custom: CustomEmoji? = nil) -> PersonalRecap.Favorites {
        var favorites = PersonalRecap.Favorites()
        favorites.emoji = emoji
        favorites.emojiCount = count
        favorites.customEmoji = custom
        return favorites
    }

    @Test func showsTheirTopEmoji() throws {
        let bubble = try #require(EmojiBubble(userID: "alice", favorites: favorites("😭")))
        #expect(bubble.label == "😭")
        #expect(bubble.custom == nil)
        #expect(bubble.userID == "alice")
    }

    @Test func keepsAServerEmojiSoItsImageCanBeDrawn() throws {
        let custom = try #require(CustomEmoji(entryID: "custom:123"))
        let bubble = try #require(EmojiBubble(userID: "alice", favorites: favorites(":pog:", custom: custom)))
        #expect(bubble.label == ":pog:")
        #expect(bubble.custom == custom)
    }

    @Test func noBubbleWithoutATopEmoji() {
        #expect(EmojiBubble(userID: "alice", favorites: nil) == nil)
        #expect(EmojiBubble(userID: "alice", favorites: favorites(nil)) == nil)
        #expect(EmojiBubble(userID: "alice", favorites: favorites("")) == nil)
        #expect(EmojiBubble(userID: "alice", favorites: favorites("😭", count: 0)) == nil)
    }

    @Test func eachPersonInAPairGetsTheirOwnBubble() {
        let pair = Leaderboard.Entry(id: "alice|bob", label: "Alice & Bob", value: 3, people: ["alice", "bob"])
        let bubbles = EmojiBubble.bubbles(for: pair, favorites: ["alice": favorites("😭"), "bob": favorites("💀")])
        #expect(bubbles.map(\.userID) == ["alice", "bob"])
        #expect(bubbles.map(\.label) == ["😭", "💀"])
    }

    @Test func aPairPartnerWithoutATopEmojiIsLeftOut() {
        let pair = Leaderboard.Entry(id: "alice|bob", label: "Alice & Bob", value: 3, people: ["alice", "bob"])
        #expect(EmojiBubble.bubbles(for: pair, favorites: ["bob": favorites("💀")]).map(\.userID) == ["bob"])
    }

    @Test func aSoloWinnerGetsOneBubble() {
        let solo = Leaderboard.Entry(id: "alice", label: "Alice", value: 3, people: ["alice"])
        #expect(EmojiBubble.bubbles(for: solo, favorites: ["alice": favorites("😭")]).map(\.label) == ["😭"])
        #expect(EmojiBubble.bubbles(for: solo, favorites: [:]).isEmpty)
    }

    @Test func aServerWideRowHasNoBubble() {
        let channel = Leaderboard.Entry(id: "general", label: "#general", value: 3)
        #expect(EmojiBubble.bubbles(for: channel, favorites: ["general": favorites("😭")]).isEmpty)
    }

    @Test func aPersonListedTwiceGetsOneBubble() {
        let jinx = Leaderboard.Entry(id: "alice|alice", label: "Alice", value: 3, people: ["alice", "alice"])
        #expect(EmojiBubble.bubbles(for: jinx, favorites: ["alice": favorites("😭")]).count == 1)
    }

    @Test func theStageBubbleShowsBrieflyButAlwaysInAPostedImage() {
        #expect(EmojiBubble.stageSeconds >= 3 && EmojiBubble.stageSeconds <= 4)
        #expect(EmojiBubble.isShown(isSnapshot: true, isPoppedUp: false))
        #expect(EmojiBubble.isShown(isSnapshot: false, isPoppedUp: true))
        #expect(!EmojiBubble.isShown(isSnapshot: false, isPoppedUp: false))
    }

    @Test func aRecapHasTheBubbleOfItsPerson() {
        var recap = PersonalRecap(userID: "alice", name: "Alice", serverName: "S")
        #expect(recap.emojiBubble == nil)
        recap.favorites = favorites("😭")
        #expect(recap.emojiBubble?.label == "😭")
    }

    @Test func stageAvatarsLookUpBubblesFromTheirFavorites() {
        let avatars = StageAvatars(favorites: ["alice": favorites("😭")])
        let solo = Leaderboard.Entry(id: "alice", label: "Alice", value: 3, people: ["alice"])
        #expect(avatars.emojiBubbles(for: solo).map(\.label) == ["😭"])
        #expect(StageAvatars().emojiBubbles(for: solo).isEmpty)
    }
}
