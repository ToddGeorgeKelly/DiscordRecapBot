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
        #expect(!liked({ $0.embeds = [ArchivedEmbed(type: "link", url: "https://example.org")] }, text: "look https://example.org")
            .mayHaveImage, "a link preview under someone's own words: their words are the joke")
    }

    @Test func aMessageThatIsOnlyALinkMayHaveItsPreviewsThumbnail() {
        for type in ["link", "video", "rich", "article"] {
            #expect(liked({ $0.embeds = [ArchivedEmbed(type: type, url: "https://youtu.be/x")] }, text: "https://youtu.be/x")
                .mayHaveImage, "\(type)")
        }
        #expect(!liked({ _ in }, text: "https://youtu.be/x").mayHaveImage, "no preview at all")
    }

    @Test func onlyLinksAndSpaceCountAsLinkOnly() {
        #expect(LikedMessage.isLinkOnly("https://youtu.be/dQw4w9WgXcQ"))
        #expect(LikedMessage.isLinkOnly("  https://a.example/x?y=1\nhttp://b.example  "))
        #expect(LikedMessage.isLinkOnly("<https://a.example/x>"), "a link with its preview hidden is still just a link")
        #expect(!LikedMessage.isLinkOnly("lmao https://a.example"))
        #expect(!LikedMessage.isLinkOnly("https://a.example 😂"))
        #expect(!LikedMessage.isLinkOnly(""))
        #expect(!LikedMessage.isLinkOnly("   "))
        #expect(!LikedMessage.isLinkOnly("www.example.org"), "Discord only previews links with a scheme")
    }

    @Test func theCaptionIsTheTextOrNothingForAPictureAlone() {
        let alone = liked { $0.attachmentCount = 1 }
        #expect(alone.quote == "🖼️ An image")
        #expect(alone.caption == nil)
        let captioned = liked({ $0.attachmentCount = 1 }, text: "look at him")
        #expect(captioned.caption == "look at him")
    }

    @Test func aLinkPreviewsTitleReplacesTheBareLinkAsTheCaption() {
        let link = liked({ $0.embeds = [ArchivedEmbed(type: "video", url: "https://youtu.be/x")] }, text: "https://youtu.be/x")
        #expect(link.caption(linkTitle: "Cat plays piano") == "Cat plays piano")
        #expect(link.caption(linkTitle: nil) == "https://youtu.be/x", "no title: the link itself")
        #expect(liked { $0.attachmentCount = 1 }.caption(linkTitle: nil) == nil)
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

    // MARK: Picking the picture from a fresh copy

    func discordMessage(_ content: String = "hi", attachments: [[String: Any]] = [], embeds: [[String: Any]] = []) throws -> DiscordMessage {
        let json = messageJSON(id: "1", content: content, extra: ["attachments": attachments, "embeds": embeds])
        return try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func picksTheFirstImageFileAndCountsTheRest() throws {
        let message = try discordMessage(attachments: [
            ["filename": "notes.txt", "content_type": "text/plain", "url": "https://cdn.discordapp.com/notes.txt"],
            ["filename": "a.png", "content_type": "image/png", "url": "https://cdn.discordapp.com/a.png?ex=1"],
            ["filename": "b.JPG", "url": "https://cdn.discordapp.com/b.JPG"],
        ], embeds: [["type": "gifv", "thumbnail": ["url": "https://media.tenor.com/x.png"]]])
        let picture = try #require(LikedImage.pick(from: message))
        #expect(picture.url.absoluteString == "https://cdn.discordapp.com/a.png?ex=1")
        #expect(picture.moreCount == 2, "the second file and the GIF")
    }

    @Test func withoutImageFilesPicksAnImageOrGIFPreviewsStill() throws {
        let gif = try discordMessage(embeds: [
            ["type": "link", "url": "https://example.org", "thumbnail": ["url": "https://example.org/og.png"]],
            ["type": "gifv", "url": "https://tenor.com/view/x", "video": ["url": "https://media.tenor.com/x.mp4"],
             "thumbnail": ["url": "https://media.tenor.com/x.png", "proxy_url": "https://images-ext-1.discordapp.net/x.png"]],
        ])
        let picture = try #require(LikedImage.pick(from: gif))
        #expect(picture.url.absoluteString == "https://images-ext-1.discordapp.net/x.png", "Discord's copy of the still")
        #expect(picture.moreCount == 0, "a link preview isn't a picture")

        let image = try discordMessage(embeds: [["type": "image", "url": "https://i.imgur.com/x.png"]])
        #expect(LikedImage.pick(from: image)?.url.absoluteString == "https://i.imgur.com/x.png", "the link itself, with no preview")
    }

    @Test func aLinkOnlyMessageShowsItsPreviewsThumbnailWithItsTitle() throws {
        let youtube = try discordMessage("https://youtu.be/x", embeds: [
            ["type": "video", "url": "https://youtu.be/x", "title": "Cat plays piano",
             "thumbnail": ["url": "https://i.ytimg.com/x.jpg", "proxy_url": "https://images-ext-1.discordapp.net/x.jpg"]],
        ])
        let picture = try #require(LikedImage.pick(from: youtube))
        #expect(picture.url.absoluteString == "https://images-ext-1.discordapp.net/x.jpg")
        #expect(picture.title == "Cat plays piano")

        let untitled = try discordMessage("https://example.org", embeds: [
            ["type": "link", "url": "https://example.org", "thumbnail": ["url": "https://example.org/og.png"]],
        ])
        #expect(LikedImage.pick(from: untitled)?.url.absoluteString == "https://example.org/og.png")
        #expect(LikedImage.pick(from: untitled)?.title == nil, "no title: the link itself is the caption")

        let noThumbnail = try discordMessage("https://example.org", embeds: [["type": "rich", "title": "Words only"]])
        #expect(LikedImage.pick(from: noThumbnail) == nil)
    }

    @Test func aLinkWithTheirOwnWordsKeepsJustTheWords() throws {
        let message = try discordMessage("this is so me https://youtu.be/x", embeds: [
            ["type": "video", "title": "Cat plays piano", "thumbnail": ["url": "https://i.ytimg.com/x.jpg"]],
        ])
        #expect(LikedImage.pick(from: message) == nil)
    }

    @Test func aGIFPreviewAlsoKeepsItsMovingVersion() throws {
        let gif = try discordMessage("https://tenor.com/view/x", embeds: [
            ["type": "gifv", "url": "https://tenor.com/view/x",
             "video": ["url": "https://media.tenor.com/x.mp4", "proxy_url": "https://images-ext-1.discordapp.net/x.mp4"],
             "thumbnail": ["url": "https://media.tenor.com/x.png"]],
        ])
        let picture = try #require(LikedImage.pick(from: gif))
        #expect(picture.movingURL?.absoluteString == "https://images-ext-1.discordapp.net/x.mp4")
        #expect(picture.title == nil, "a GIF isn't a link card")

        let file = try discordMessage(attachments: [["filename": "a.png", "content_type": "image/png", "url": "https://cdn.discordapp.com/a.png"]],
                                      embeds: [["type": "gifv", "video": ["url": "https://media.tenor.com/x.mp4"]]])
        #expect(LikedImage.pick(from: file)?.movingURL == nil, "the picture shown is the file, which has its own frames")
    }

    @Test func noPictureInVideosOrText() throws {
        #expect(LikedImage.pick(from: try discordMessage()) == nil)
        #expect(LikedImage.pick(from: try discordMessage(attachments: [
            ["filename": "clip.mp4", "content_type": "video/mp4", "url": "https://cdn.discordapp.com/clip.mp4"],
        ])) == nil)
    }

    // MARK: The cache

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let png = Data("PNGDATA".utf8)

    /// Discord's API answers with `attachments` for every message except `missing`; anything else is the picture.
    func transport(attachments: [[String: Any]] = [["filename": "a.png", "content_type": "image/png",
                                                     "url": "https://cdn.discordapp.com/a.png"],
                                                    ["filename": "b.png", "content_type": "image/png",
                                                     "url": "https://cdn.discordapp.com/b.png"]],
                   missing: Set<String> = []) -> FakeTransport {
        let png = png
        return FakeTransport { request, _ in
            let url = request.url!
            if url.host == "discord.com" {
                if missing.contains(url.lastPathComponent) { return .init(status: 404, body: ["message": "Unknown Message"]) }
                return .init(body: messageJSON(id: url.lastPathComponent, extra: ["attachments": attachments]))
            }
            return .init(raw: png)
        }
    }

    func cache(_ transport: FakeTransport) -> LikedImageCache {
        let client = DiscordClient(token: "t", transport: transport, sleep: SleepRecorder().sleep)
        return LikedImageCache(directory: directory, transport: transport,
                               fetchMessage: { try await client.message(channelID: $0, messageID: $1) })
    }

    var pictureMessage: LikedMessage { liked { $0.attachmentCount = 2 } }

    @Test func downloadsThePictureOnceFromAFreshCopyThenReadsFromDisk() async throws {
        let transport = transport()
        let cache = cache(transport)
        let message = pictureMessage
        #expect(cache.cached(for: message) == nil)

        let first = try #require(await cache.image(for: message))
        let second = await cache.image(for: message)

        #expect(first.moreCount == 1)
        #expect(try Data(contentsOf: first.file) == png)
        #expect(second == first)
        #expect(cache.cached(for: message) == first, "a snapshot reads it straight from disk")
        #expect(transport.requests.map { $0.url?.absoluteString } == [
            "https://discord.com/api/v10/channels/general/messages/1", "https://cdn.discordapp.com/a.png",
        ])
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == nil, "the bot token stays with Discord")
    }

    @Test func aMessageWithNoPictureIsRememberedSoItIsntFetchedAgain() async {
        let transport = transport(attachments: [])
        let cache = cache(transport)
        #expect(await cache.image(for: pictureMessage) == nil)
        #expect(await cache.image(for: pictureMessage) == nil)
        #expect(transport.requests.count == 1)
    }

    @Test func aFailedFetchFallsBackAndIsTriedAgainLater() async {
        let transport = transport(missing: ["1"])
        let cache = cache(transport)
        #expect(await cache.image(for: pictureMessage) == nil)
        #expect(await cache.image(for: pictureMessage) == nil)
        #expect(transport.requests.count == 2)
        #expect(cache.cached(for: pictureMessage) == nil)
    }

    @Test func withoutATokenOrAPictureNothingIsFetched() async {
        let transport = transport()
        #expect(await LikedImageCache(directory: directory, transport: transport).image(for: pictureMessage) == nil)
        #expect(await cache(transport).image(for: liked({ _ in }, text: "words")) == nil)
        var odd = pictureMessage
        odd.id = "../../etc"
        #expect(await cache(transport).image(for: odd) == nil, "only a real message ID names a file")
        #expect(transport.requests.isEmpty)
    }

    @Test func aLinkPreviewsTitleIsKeptWithItsPicture() throws {
        let message = pictureMessage
        let stored = try #require(LikedImageCache(directory: directory)
            .store(png, pathExtension: "jpg", moreCount: 0, title: "Cat plays piano", for: message))
        #expect(stored.title == "Cat plays piano")
        #expect(LikedImageCache(directory: directory).cached(for: message)?.title == "Cat plays piano")
    }

    @Test func aGIFPreviewsMovingVersionIsDownloadedNextToItsStill() async throws {
        let mp4 = Data("MP4DATA".utf8)
        let transport = FakeTransport { request, _ in
            let url = request.url!
            if url.host == "discord.com" {
                return .init(body: messageJSON(id: url.lastPathComponent, content: "https://tenor.com/view/x", extra: ["embeds": [
                    ["type": "gifv", "video": ["url": "https://media.tenor.com/x.mp4"], "thumbnail": ["url": "https://media.tenor.com/x.png"]],
                ]]))
            }
            return .init(raw: url.pathExtension == "mp4" ? mp4 : Data("PNGDATA".utf8))
        }
        let cache = cache(transport)
        let message = liked({ $0.embeds = [ArchivedEmbed(type: "gifv", url: "https://tenor.com/view/x")] }, text: "https://tenor.com/view/x")

        let cached = try #require(await cache.image(for: message))

        let moving = try #require(cached.moving)
        #expect(moving.pathExtension == "mp4")
        #expect(try Data(contentsOf: moving) == mp4)
        #expect(cache.cached(for: message)?.moving == moving)
    }

    @Test func aGIFFileIsItsOwnMovingVersion() throws {
        let cache = LikedImageCache(directory: directory)
        let gif = try #require(cache.store(png, pathExtension: "gif", moreCount: 0, for: pictureMessage))
        #expect(gif.moving == gif.file)
        var other = pictureMessage
        other.id = "2"
        #expect(cache.store(png, pathExtension: "jpg", moreCount: 0, for: other)?.moving == nil)
    }

    @Test func prefetchDownloadsEachMessageOnce() async {
        let transport = transport()
        let cache = cache(transport)
        var other = pictureMessage
        other.id = "2"
        await cache.prefetch([pictureMessage, other, pictureMessage, liked({ _ in }, text: "words")])
        #expect(cache.cached(for: pictureMessage) != nil)
        #expect(cache.cached(for: other) != nil)
        #expect(transport.requests.count == 4)
    }
}
