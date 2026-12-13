import Foundation
import Testing
@testable import DiscordRecapBot

/// Pictures in liked messages: which messages may have one, picking it from a fresh copy of the message, and the cache.
struct LikedImageTests {

    let base = MostLikedTests()

    func liked(_ edit: (inout ArchivedMessage) -> Void, text: String = "") -> LikedMessage {
        var message = base.message("1", by: "alice", text, reactions: [base.reaction("🔥", 3)])
        edit(&message)
        return try! #require(MostLiked(archive: base.archive([message]), rule: LikeRule()).message(id: "1"))
    }

    // MARK: Which messages may have a picture

    @Test func imageAttachmentsAndImageEmbedsMayHaveAPicture() {
        #expect(liked { $0.attachments = [ArchivedAttachment(filename: "cat.png", contentType: "image/png")]; $0.attachmentCount = 1 }
            .mayHaveImage)
        #expect(liked { $0.attachments = [ArchivedAttachment(filename: "CAT.JPG", contentType: nil)]; $0.attachmentCount = 1 }
            .mayHaveImage, "an image by its extension")
        #expect(liked { $0.embeds = [ArchivedEmbed(type: "gifv", url: "https://tenor.com/x")] }.mayHaveImage)
        #expect(liked { $0.embeds = [ArchivedEmbed(type: "image", url: "https://i.imgur.com/x.png")] }.mayHaveImage)
        #expect(liked { $0.attachmentCount = 1 }.mayHaveImage, "an older archive didn't keep what the file was")
    }

    @Test func textFilesVideosAndLinkPreviewsDont() {
        #expect(!liked({ _ in }, text: "just words").mayHaveImage)
        #expect(!liked { $0.attachments = [ArchivedAttachment(filename: "notes.txt", contentType: "text/plain")]; $0.attachmentCount = 1 }
            .mayHaveImage)
        #expect(!liked { $0.attachments = [ArchivedAttachment(filename: "clip.mp4", contentType: "video/mp4")]; $0.attachmentCount = 1 }
            .mayHaveImage)
        #expect(!liked({ $0.embeds = [ArchivedEmbed(type: "link", url: "https://example.org")] }, text: "https://example.org")
            .mayHaveImage)
    }

    @Test func theCaptionIsTheTextOrNothingForAPictureAlone() {
        let alone = liked { $0.attachmentCount = 1 }
        #expect(alone.quote == "🖼️ An image")
        #expect(alone.caption == nil)
        let captioned = liked({ $0.attachmentCount = 1 }, text: "look at him")
        #expect(captioned.caption == "look at him")
    }

    // MARK: On the show

    @Test func theShowPrefetchesTheBangerTilesMessagesThatMayHavePictures() {
        var messages = [
            base.message("1", by: "alice", "", reactions: [base.reaction("🔥", 9)]),
            base.message("2", by: "bob", "words", reactions: [base.reaction("😂", 7)]),
            base.message("3", by: "carl", "", reactions: [base.reaction("😂", 6)]),
            base.message("4", by: "dana", "", reactions: [base.reaction("😂", 5)]),
        ]
        for index in [0, 2, 3] { messages[index].attachmentCount = 1 }
        let liked = MostLiked(archive: base.archive(messages), rule: LikeRule())
        let show = AwardShow(boards: [liked.board], afterHoursBoards: [], users: base.archive([]).users, hidden: [],
                             hostID: "", mostLiked: liked)
        #expect(show.likedMessagesToPrefetch.map(\.id) == ["1", "3"], "winner and runners-up only; 4 isn't on the stage")
    }
}
