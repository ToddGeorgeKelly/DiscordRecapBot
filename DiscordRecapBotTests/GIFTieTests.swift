import Foundation
import Testing
@testable import DiscordRecapBot

/// When several GIFs tie for someone's most posted, the host can pick which one is their favorite on the Recaps page.
/// The pick is saved per person per server and used by `!recap`; a pick that's no longer tied is ignored.
struct GIFTieTests {

    let noon = Date(timeIntervalSince1970: 1_772_625_600)
    let cat = "https://tenor.com/view/cat-dance-gif-111"
    let dog = "https://tenor.com/view/dog-spin-gif-222"
    let owl = "https://tenor.com/view/owl-blink-gif-333"

    func message(_ id: String, by author: String, _ content: String, in channel: String = "general",
                 reactions: Int = 0) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: channel, authorID: author, timestamp: noon.addingTimeInterval(Double(Int(id) ?? 0) * 60),
                        content: content, attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                        isEdited: false, isPinned: false,
                        reactions: reactions == 0 ? [] : [ArchivedReaction(emoji: "😂", emojiKey: "😂", count: reactions)])
    }

    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server", rangeStart: noon, rangeEnd: noon.addingTimeInterval(86400))
        for user in ["alice", "bob"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.channels = [ArchivedChannel(id: "general", name: "general", status: .complete)]
        archive.messages = messages
        return archive
    }

    /// Alice posts dog, owl, and cat twice each, first posted in that order. Bob posts cat twice and dog once.
    var tiedMessages: [ArchivedMessage] {
        [message("1", by: "alice", dog), message("2", by: "alice", owl), message("3", by: "alice", cat),
         message("4", by: "alice", cat), message("5", by: "alice", owl), message("6", by: "alice", dog),
         message("7", by: "bob", cat), message("8", by: "bob", cat), message("9", by: "bob", dog)]
    }

    // MARK: Tie detection

    @Test func tiedGIFsAreListedFirstPostedFirstAndTheFirstIsTheDefault() {
        let favorites = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])
        let alice = favorites["alice"]
        #expect(alice?.hasGIFTie == true)
        #expect(alice?.tiedGIFs.map(\.key) == ["tenor:222", "tenor:333", "tenor:111"])
        #expect(alice?.gif?.key == "tenor:222")
        #expect(alice?.gifCount == 2)
    }

    @Test func aClearFavoriteIsNotATie() {
        let favorites = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])
        #expect(favorites["bob"]?.hasGIFTie == false)
        #expect(favorites["bob"]?.tiedGIFs.isEmpty == true)
        #expect(favorites["bob"]?.gif?.key == "tenor:111")
    }

    @Test func gifsBelowTheTopCountAreNotAmongTheTied() {
        let favorites = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog), message("2", by: "alice", cat), message("3", by: "alice", owl),
            message("4", by: "alice", cat), message("5", by: "alice", dog),
        ]), excludingChannels: [])
        #expect(favorites["alice"]?.tiedGIFs.map(\.key) == ["tenor:222", "tenor:111"])
    }

    @Test func gifsPostedOnceEachAreNotATie() {
        let favorites = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog), message("2", by: "alice", cat), message("3", by: "alice", owl),
        ]), excludingChannels: [])
        let alice = favorites["alice"]!
        #expect(alice.tiedGIFs.isEmpty)
        #expect(!alice.hasGIFTie)
        #expect(alice.gifPickBadge == "click to change")
        // Nobody reacted, so the most recent one is the favorite.
        #expect(alice.gif?.key == "tenor:333")
        #expect(alice.gifCount == 1)
        #expect(alice.gifDetail == "1 time")
    }

    @Test func aSavedPickOfAOnePostGIFIsUsed() throws {
        let results = ServerResults(archive: archive([
            message("1", by: "alice", dog), message("2", by: "alice", cat),
        ]), omitted: [], nsfwOverride: nil, gifPicks: ["alice": "tenor:222"])
        let favorites = try #require(results.recap(for: "alice")).favorites
        #expect(favorites.gif?.key == "tenor:222")
        #expect(favorites.gifDetail == "1 time")
    }

    // MARK: Picking any of their GIFs

    @Test func choicesAreSortedByPostsThenReactionsThenMostRecent() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", owl, reactions: 9),
            message("2", by: "alice", dog), message("3", by: "alice", dog, reactions: 1),
            message("4", by: "alice", cat, reactions: 2),
            message("5", by: "alice", "https://tenor.com/view/fox-gif-444", reactions: 2),
        ]), excludingChannels: [])["alice"]!
        #expect(alice.gifChoices.map(\.ref.key) == ["tenor:222", "tenor:333", "tenor:444", "tenor:111"])
        #expect(alice.gifChoices.map(\.count) == [2, 1, 1, 1])
        #expect(alice.gifChoices.map(\.reactions) == [1, 9, 2, 2])
        #expect(alice.gifChoices.first?.detail == "2 times · 1 reaction")
        #expect(alice.gifChoices.last?.detail == "1 time · 2 reactions")
    }

    @Test func aChoiceWithNoReactionsSaysOnlyItsPosts() {
        let alice = PersonalRecap.favorites(in: archive([message("1", by: "alice", dog), message("2", by: "alice", cat)]),
                                            excludingChannels: [])["alice"]!
        #expect(alice.gifChoices.map(\.detail) == ["1 time", "1 time"])
    }

    @Test func aSingleGIFHasNothingToPick() {
        let alice = PersonalRecap.favorites(in: archive([message("1", by: "alice", dog), message("2", by: "alice", dog)]),
                                            excludingChannels: [])["alice"]!
        #expect(alice.gifChoices.isEmpty)
        #expect(!alice.canPickGIF)
        #expect(alice.gifPickBadge == nil)
    }

    @Test func withoutATieTheBadgeOffersAChange() {
        let bob = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])["bob"]!
        #expect(bob.canPickGIF)
        #expect(bob.gifPickBadge == "click to change")
    }

    @Test func pickingAnyOfTheirGIFsMakesItTheFavorite() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog, reactions: 2), message("2", by: "alice", cat, reactions: 5),
        ]), excludingChannels: [])["alice"]!
        let picked = alice.pickingGIF("tenor:222")
        #expect(picked.gif?.key == "tenor:222")
        #expect(picked.gifCount == 1)
        #expect(picked.gifReactions == nil)
        #expect(picked.gifDetail == "1 time")
        // Picking the one already shown changes nothing, so it stays the crowd favorite.
        #expect(alice.pickingGIF("tenor:111") == alice)
    }

    // MARK: Crowd favorite (no GIF posted twice)

    @Test func withNoRepeatsTheMostReactedGIFIsTheCrowdFavorite() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog, reactions: 2), message("2", by: "alice", cat, reactions: 5),
            message("3", by: "alice", owl, reactions: 1),
        ]), excludingChannels: [])["alice"]!
        #expect(alice.gif?.key == "tenor:111")
        #expect(alice.gifReactions == 5)
        #expect(alice.gifDetail == "Crowd favorite · 5 reactions")
        #expect(!alice.hasGIFTie)
    }

    @Test func aReactionTieGoesToTheMostRecentGIF() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog, reactions: 3), message("2", by: "alice", cat, reactions: 3),
            message("3", by: "alice", owl, reactions: 1),
        ]), excludingChannels: [])["alice"]!
        #expect(alice.gif?.key == "tenor:111")
        #expect(alice.gifDetail == "Crowd favorite · 3 reactions")
    }

    @Test func oneReactionReadsSingular() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog, reactions: 1), message("2", by: "alice", cat),
        ]), excludingChannels: [])["alice"]!
        #expect(alice.gif?.key == "tenor:222")
        #expect(alice.gifDetail == "Crowd favorite · 1 reaction")
    }

    @Test func aSingleGIFIsNotACrowdFavorite() {
        let alice = PersonalRecap.favorites(in: archive([message("1", by: "alice", dog, reactions: 4)]),
                                            excludingChannels: [])["alice"]!
        #expect(alice.gif?.key == "tenor:222")
        #expect(alice.gifReactions == nil)
        #expect(alice.gifDetail == "1 time")
    }

    @Test func aRepeatedGIFBeatsAHeavilyReactedOne() {
        let alice = PersonalRecap.favorites(in: archive([
            message("1", by: "alice", dog), message("2", by: "alice", dog), message("3", by: "alice", cat, reactions: 50),
        ]), excludingChannels: [])["alice"]!
        #expect(alice.gif?.key == "tenor:222")
        #expect(alice.gifReactions == nil)
        #expect(alice.gifDetail == "2 times")
    }

    // MARK: Resolving the favorite

    @Test func aPickAmongTheTiedBecomesTheFavorite() {
        let alice = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])["alice"]!
        let picked = alice.pickingGIF("tenor:111")
        #expect(picked.gif?.key == "tenor:111")
        #expect(picked.gif?.sources.map(\.messageID) == ["3", "4"])
        #expect(picked.gifCount == 2)
        #expect(picked.tiedGIFs == alice.tiedGIFs)
    }

    @Test func theBadgeSaysWhichOfTheTiedIsShowing() {
        let alice = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])["alice"]!
        #expect(alice.gifPickBadge == "1 of 3 tied · click to pick")
        #expect(alice.pickingGIF("tenor:111").gifPickBadge == "3 of 3 tied · click to pick")
        #expect(PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])["bob"]?.gifPickBadge == "click to change")
    }

    @Test func noPickOrAStalePickKeepsTheDefault() {
        let favorites = PersonalRecap.favorites(in: archive(tiedMessages), excludingChannels: [])
        let alice = favorites["alice"]!
        #expect(alice.pickingGIF(nil) == alice)
        #expect(alice.pickingGIF("tenor:999") == alice)
        // Bob never posted the owl.
        let bob = favorites["bob"]!
        #expect(bob.pickingGIF("tenor:333") == bob)
    }

    @Test func theRecapUsesTheSavedPickWhileTheyStillHaveThatGIF() throws {
        var results = ServerResults(archive: archive(tiedMessages), omitted: [], nsfwOverride: nil,
                                    gifPicks: ["alice": "tenor:333", "bob": "tenor:222"])
        #expect(try #require(results.recap(for: "alice")).favorites.gif?.key == "tenor:333")
        #expect(try #require(results.recap(for: "bob")).favorites.gif?.key == "tenor:222")
        results.setGIFPick("tenor:111", for: "alice")
        #expect(results.gifPicks["alice"] == "tenor:111")
        #expect(try #require(results.recap(for: "alice")).favorites.gif?.key == "tenor:111")
        results.setGIFPick(nil, for: "alice")
        #expect(results.gifPicks["alice"] == nil)
        #expect(try #require(results.recap(for: "alice")).favorites.gif?.key == "tenor:222")
    }

    // MARK: Saving picks

    func store() -> ArchiveStore {
        ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }

    @Test func picksAreSavedPerServerAndNoPicksDeletesTheFile() throws {
        let store = store()
        #expect(store.gifPicks(guildID: "g1").isEmpty)
        let picks = ["111": "tenor:222", "222": "file:party time.gif"]
        try store.saveGIFPicks(picks, guildID: "g1")
        #expect(store.gifPicks(guildID: "g1") == picks)
        #expect(store.gifPicks(guildID: "g2").isEmpty)
        try store.saveGIFPicks([:], guildID: "g1")
        #expect(store.gifPicks(guildID: "g1").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appending(path: "g1-gif-picks.txt").path))
    }

    @Test func corruptLinesAreSkipped() throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try "111\ttenor:222\nnonsense\n\t\n333\t\n\t444\n555\tupload:9\n"
            .write(to: store.directory.appending(path: "g1-gif-picks.txt"), atomically: true, encoding: .utf8)
        #expect(store.gifPicks(guildID: "g1") == ["111": "tenor:222", "555": "upload:9"])
    }
}
