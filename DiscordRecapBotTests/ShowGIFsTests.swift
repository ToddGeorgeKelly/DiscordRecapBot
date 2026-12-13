import Foundation
import Testing
@testable import DiscordRecapBot

/// The GIF slides: which message stands in for each GIF, each person's go-to GIF, finding a playable file
/// in a freshly fetched message, the on-disk cache, and the links posted with the slides.
struct ShowGIFsTests {

    let base = ServerMostsTests()
    let game = AwardShowTests()
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let cat = "https://tenor.com/view/cat-dance-gif-12345"

    func at(_ seconds: Double) -> Date { base.noon.addingTimeInterval(seconds) }

    func ref(_ key: String, label: String? = nil, link: String? = nil, sources: [GIFSource] = [GIFSource(channelID: "c1", messageID: "m1")])
        -> GIFRef {
        GIFRef(key: key, label: label ?? key, link: link, sources: sources)
    }

    // MARK: Picking messages

    @Test func eachGIFKeepsItsFirstThreeMessagesAndItsLink() {
        let server = base.archive([
            base.message("1", cat, at: at(0), embeds: [ArchivedEmbed(type: "gifv", url: cat)]),
            base.message("2", by: "bob", "lol", at: at(1), channel: "memes",
                         embeds: [ArchivedEmbed(type: "gifv", url: "https://tenor.com/en-GB/view/cat-dance-gif-12345/")]),
            base.message("3", by: "carl", cat, at: at(2)),
            base.message("4", cat, at: at(3)),
            base.message("5", by: "bob", at: at(4), files: [ArchivedAttachment(filename: "Party.gif", contentType: "image/gif")]),
        ])

        let gifs = base.mosts(server).gifs

        let tenor = gifs.byKey["tenor:12345"]
        #expect(tenor?.label == "cat dance")
        #expect(tenor?.link == cat)
        #expect(tenor?.sources == [GIFSource(channelID: "general", messageID: "1"), GIFSource(channelID: "memes", messageID: "2"),
                                   GIFSource(channelID: "general", messageID: "3")])
        let party = gifs.byKey["file:party.gif"]
        #expect(party?.link == nil, "an upload has no lasting public link")
        #expect(party?.sources == [GIFSource(channelID: "general", messageID: "5")])
    }

    @Test func eachPersonsGoToGIFIsTheOneTheyPostedMostEarliestFirstOnATie() {
        let dog = "https://giphy.com/gifs/happy-dog-AbC123"
        let server = base.archive([
            base.message("1", cat, at: at(10)),
            base.message("2", dog, at: at(0)),
            base.message("3", by: "bob", cat, at: at(0)),
            base.message("4", by: "bob", cat, at: at(1)),
            base.message("5", by: "bob", dog, at: at(2)),
            base.message("6", by: "carl", "https://giphy.com/gifs/happy-dog-AbC123", at: at(0)),
            base.message("7", by: "carl", at: at(5), files: [ArchivedAttachment(filename: "image.gif", contentType: "image/gif")]),
            base.message("8", by: "robot", cat, at: at(0)),
        ])

        let gifs = base.mosts(server).gifs

        #expect(gifs.byPerson["alice"]?.key == "giphy:AbC123", "a one-one tie goes to the GIF she posted first")
        #expect(gifs.byPerson["bob"]?.key == "tenor:12345")
        #expect(gifs.byPerson["bob"]?.sources.first == GIFSource(channelID: "general", messageID: "1"))
        #expect(gifs.byPerson["carl"]?.key == "giphy:AbC123", "a named GIF beats an unnamed upload")
        #expect(gifs.byPerson["robot"] == nil)
    }

    @Test func someoneWhoOnlyUploadsUnnamedGIFsGetsTheirFirstOne() {
        let server = base.archive([
            base.message("7", by: "carl", at: at(5), files: [ArchivedAttachment(filename: "image.gif", contentType: "image/gif")]),
            base.message("6", by: "carl", at: at(1), channel: "memes",
                         files: [ArchivedAttachment(filename: "unknown.gif", contentType: "image/gif")]),
        ])

        let carl = base.mosts(server).gifs.byPerson["carl"]

        #expect(carl?.key == "upload:6")
        #expect(carl?.label == "unknown.gif")
        #expect(carl?.link == nil)
        #expect(carl?.sources == [GIFSource(channelID: "memes", messageID: "6")])
    }

    // MARK: Playable media

    @Test func someGIFsCanBePlayedWithoutAskingDiscord() {
        #expect(GIFMedia.directURL(for: ref("giphy:AbC123"))?.absoluteString == "https://media.giphy.com/media/AbC123/giphy.gif")
        #expect(GIFMedia.directURL(for: ref("tenor:12345", link: cat)) == nil, "a Tenor page isn't the GIF")
        #expect(GIFMedia.directURL(for: ref("tenor-media:xyz", link: "https://media.tenor.com/xyz/tenor.gif"))?.absoluteString
                == "https://media.tenor.com/xyz/tenor.gif")
        #expect(GIFMedia.directURL(for: ref("example.org/a/b.gif", link: "https://example.org/a/b.gif"))?.absoluteString
                == "https://example.org/a/b.gif")
        #expect(GIFMedia.directURL(for: ref("cdn.discordapp.com/x.gif", link: "https://cdn.discordapp.com/attachments/1/2/x.gif?ex=1")) == nil,
                "Discord's file links expire")
        #expect(GIFMedia.directURL(for: ref("file:party.gif")) == nil)
    }

    func discordMessage(embeds: [[String: Any]] = [], attachments: [[String: Any]] = []) throws -> DiscordMessage {
        let json = messageJSON(id: "m1", extra: ["embeds": embeds, "attachments": attachments])
        return try JSONDecoder.discord.decode(DiscordMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func findsTheGIFInAFreshCopyOfItsMessage() throws {
        let tenorEmbed: [String: Any] = [
            "type": "gifv", "url": cat,
            "video": ["url": "https://media.tenor.com/abc/AAAPo/cat.mp4"], "thumbnail": ["url": "https://media.tenor.com/abc/AAAAe/cat.png"],
        ]
        let otherEmbed: [String: Any] = ["type": "gifv", "url": "https://tenor.com/view/dog-gif-999",
                                         "video": ["url": "https://media.tenor.com/dog/AAAPo/dog.mp4"]]
        let message = try discordMessage(embeds: [otherEmbed, tenorEmbed])
        #expect(GIFMedia.mediaURL(for: ref("tenor:12345", link: cat), in: message)?.absoluteString
                == "https://media.tenor.com/abc/AAAPo/cat.mp4")

        let noVideo = try discordMessage(embeds: [["type": "gifv", "url": cat, "thumbnail": ["url": "https://media.tenor.com/abc/cat.gif"]]])
        #expect(GIFMedia.mediaURL(for: ref("tenor:12345"), in: noVideo)?.absoluteString == "https://media.tenor.com/abc/cat.gif")

        let files = try discordMessage(attachments: [
            ["filename": "notes.txt", "url": "https://cdn.discordapp.com/attachments/1/2/notes.txt?ex=1"],
            ["filename": "Party.gif", "content_type": "image/gif", "url": "https://cdn.discordapp.com/attachments/1/3/Party.gif?ex=2"],
        ])
        #expect(GIFMedia.mediaURL(for: ref("file:party.gif"), in: files)?.absoluteString
                == "https://cdn.discordapp.com/attachments/1/3/Party.gif?ex=2")
        #expect(GIFMedia.mediaURL(for: ref("upload:m1"), in: files)?.absoluteString
                == "https://cdn.discordapp.com/attachments/1/3/Party.gif?ex=2")
        #expect(GIFMedia.mediaURL(for: ref("file:other.gif"), in: files) == nil)
        #expect(GIFMedia.mediaURL(for: ref("tenor:1"), in: try discordMessage()) == nil)
    }

    @Test func videosPlayInAPlayerAndEverythingElseAsAnImage() {
        #expect(GIFMedia.Kind(url: URL(string: "https://media.tenor.com/a/cat.mp4")!) == .video)
        #expect(GIFMedia.Kind(url: URL(string: "https://x.org/a.WEBM?x=1")!) == .video)
        #expect(GIFMedia.Kind(url: URL(string: "https://media.giphy.com/media/a/giphy.gif")!) == .image)
        #expect(GIFMedia.Kind(url: URL(filePath: "/tmp/tenor-1.png")) == .image)
    }

    @Test func fetchesOneMessage() async throws {
        let transport = FakeTransport { request, _ in
            #expect(request.url?.path == "/api/v10/channels/c1/messages/m1")
            return .init(body: messageJSON(id: "m1", extra: ["embeds": [["type": "gifv", "url": "u", "video": ["url": "v.mp4"]]]]))
        }
        let message = try await DiscordClient(token: "t", transport: transport).message(channelID: "c1", messageID: "m1")
        #expect(message.embeds?.first?.video?.url == "v.mp4")
    }

    // MARK: Cache

    @Test func cacheFilesAreNamedSafelyAndUniquelyByGIF() {
        let tenor = GIFCache.fileStem(for: "tenor:12345")
        #expect(tenor.hasPrefix("tenor-12345-"))
        #expect(tenor == GIFCache.fileStem(for: "tenor:12345"), "stable across calls and launches")
        let odd = GIFCache.fileStem(for: "file:../../etc/passwd.gif")
        #expect(!odd.contains("/") && !odd.contains(".") && !odd.contains(":"))
        #expect(GIFCache.fileStem(for: "file:a/b") != GIFCache.fileStem(for: "file:a:b"))
        #expect(GIFCache.fileStem(for: String(repeating: "x", count: 500)).count <= 80)

        let cache = GIFCache(directory: directory)
        #expect(cache.fileURL(for: ref("tenor:12345"), mediaURL: URL(string: "https://m.tenor.com/a/cat.mp4?x=1")!)
                == directory.appending(path: tenor + ".mp4"))
        #expect(cache.fileURL(for: ref("tenor:12345"), mediaURL: URL(string: "https://example.org/gif")!)
                == directory.appending(path: tenor + ".gif"), "no extension means a GIF")
    }

    /// One fake for both Discord's API and the media servers.
    func transport(failing messageIDs: Set<String> = [], media: Data = Data("GIF89a".utf8)) -> FakeTransport {
        FakeTransport { request, _ in
            let url = request.url!
            if url.host == "discord.com" {
                let messageID = url.lastPathComponent
                if messageIDs.contains(messageID) { return .init(status: 404, body: ["message": "Unknown Message"]) }
                return .init(body: messageJSON(id: messageID, extra: [
                    "embeds": [["type": "gifv", "url": "https://tenor.com/view/cat-dance-gif-12345",
                                "video": ["url": "https://media.tenor.com/abc/AAAPo/cat.mp4"]]],
                ]))
            }
            return .init(raw: media)
        }
    }

    func cache(_ transport: FakeTransport, stills: StillRecorder? = nil) -> GIFCache {
        let client = DiscordClient(token: "t", transport: transport)
        return GIFCache(directory: directory, transport: transport,
                        fetchMessage: { try await client.message(channelID: $0, messageID: $1) },
                        makeStill: { url in stills?.record(url) })
    }

    @Test func downloadsAGIFOnceFromAFreshCopyOfItsMessageThenReadsFromDisk() async throws {
        let transport = transport()
        let stills = StillRecorder()
        let cache = cache(transport, stills: stills)
        let tenor = ref("tenor:12345", link: cat)

        let first = await cache.media(for: tenor)
        let second = await cache.media(for: tenor)

        let file = directory.appending(path: GIFCache.fileStem(for: "tenor:12345") + ".mp4")
        #expect(first == file)
        #expect(second == file)
        #expect(try Data(contentsOf: file) == Data("GIF89a".utf8))
        #expect(transport.requests.map { $0.url?.host } == ["discord.com", "media.tenor.com"])
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == nil, "the bot token stays with Discord")
        #expect(stills.urls == [file], "a video gets a still frame for the posted slide")
        #expect(cache.cachedFile(for: tenor) == file)
        #expect(cache.stillFile(for: tenor) == directory.appending(path: GIFCache.fileStem(for: "tenor:12345") + "-still.png"))
    }

    @Test func triesTheNextMessageWhenOneIsGone() async {
        let transport = transport(failing: ["m1"])
        let cache = cache(transport)
        let tenor = ref("tenor:12345", sources: [GIFSource(channelID: "c1", messageID: "m1"), GIFSource(channelID: "c1", messageID: "m2")])

        #expect(await cache.media(for: tenor) != nil)
        #expect(transport.requests.compactMap { $0.url?.lastPathComponent } == ["m1", "m2", "cat.mp4"])
    }

    @Test func giphyIsDownloadedDirectlyAndAGIFNeedsNoStill() async {
        let transport = transport()
        let stills = StillRecorder()
        let cache = cache(transport, stills: stills)
        let giphy = ref("giphy:AbC123")

        let file = await cache.media(for: giphy)

        #expect(file == directory.appending(path: GIFCache.fileStem(for: "giphy:AbC123") + ".gif"))
        #expect(transport.requests.map { $0.url?.absoluteString } == ["https://media.giphy.com/media/AbC123/giphy.gif"])
        #expect(stills.urls.isEmpty)
        #expect(cache.stillFile(for: giphy) == file, "a GIF's first frame is its still")
    }

    @Test func failuresGiveNothingAndAreTriedAgainNextTime() async {
        let transport = transport(failing: ["m1"])
        let cache = cache(transport)
        let tenor = ref("tenor:12345")

        #expect(await cache.media(for: tenor) == nil)
        #expect(await cache.media(for: tenor) == nil)
        #expect(transport.requests.count == 2)
        #expect(cache.cachedFile(for: tenor) == nil)
        #expect(GIFCache(directory: directory).cachedFile(for: ref("giphy:x")) == nil)
    }

    @Test func prefetchReportsHowManyNeedDownloadingThenEachResult() async throws {
        let transport = transport(failing: ["m1"])
        let cache = cache(transport)
        _ = await cache.media(for: ref("giphy:Cached"))
        let events = EventRecorder<DownloadEvent>()

        await cache.prefetch([ref("giphy:Cached"), ref("giphy:New"), ref("tenor:12345")]) { events.record($0) }

        #expect(events.values == [.started(total: 2), .item(succeeded: true), .item(succeeded: false)],
                "a GIF already on disk isn't counted")
    }

    // MARK: The show

    let tenorRef = GIFRef(key: "tenor:1", label: "cat dance", link: "https://tenor.com/view/cat-dance-gif-1", sources: [])
    let giphyRef = GIFRef(key: "giphy:2", label: "dog", link: "https://giphy.com/gifs/dog-2", sources: [])
    let uploadRef = GIFRef(key: "file:party.gif", label: "party.gif", link: nil, sources: [])

    func gifShow() -> AwardShow {
        let gifBoard = Leaderboard(id: ServerMosts.Stat.topGIFs.rawValue, title: ServerMosts.Stat.topGIFs.title,
                                   blurb: ServerMosts.Stat.topGIFs.blurb, category: .mosts, entries: [
                                       Leaderboard.Entry(id: "tenor:1", label: "cat dance", value: 3),
                                       Leaderboard.Entry(id: "file:party.gif", label: "party.gif", value: 2),
                                       Leaderboard.Entry(id: "giphy:2", label: "dog", value: 1),
                                   ])
        let gifs = ShowGIFs(byKey: ["tenor:1": tenorRef, "giphy:2": giphyRef, "file:party.gif": uploadRef],
                            byPerson: ["alice": tenorRef, "bob": giphyRef, "carl": uploadRef])
        return AwardShow(boards: [game.board("messages", [("alice", 50), ("bob", 30)]),
                                  game.board("gifs", [("alice", 9), ("bob", 5), ("carl", 4), ("dana", 1)])],
                         afterHoursBoards: [], users: game.users, hidden: [], hostID: "host", serverMosts: [gifBoard], gifs: gifs)
    }

    @Test func theGIFSlidesKnowWhichGIFGoesWithEachRow() throws {
        let show = gifShow()
        let mosts = try #require(show.tile("mosts-topGIFs"))
        let card = try #require(mosts.mosts)
        #expect(show.gif(for: card.top, on: mosts) == tenorRef)
        #expect(card.runnersUp.map { show.gif(for: $0, on: mosts) } == [uploadRef, giphyRef])

        let award = try #require(show.tile("gif"))
        #expect(award.winners.map { show.gif(for: $0, on: award) } == [tenorRef])
        #expect(show.runnersUp(for: "gif").map { show.gif(for: $0, on: award) } == [giphyRef, uploadRef, nil])

        let yapper = try #require(show.tile("yapper"))
        #expect(show.gif(for: yapper.winners[0], on: yapper) == nil)
        #expect(show.playsGIFs(mosts) && show.playsGIFs(award) && !show.playsGIFs(yapper))
    }

    @Test func theShowPrefetchesEveryGIFItCouldPlayOnce() {
        // Server Mosts comes before Other, where Reaction GIF Dispenser sits in this small show.
        #expect(gifShow().gifsToPrefetch.map(\.key) == ["tenor:1", "file:party.gif", "giphy:2"])

        var noMosts = gifShow()
        noMosts.includesServerMosts = false
        #expect(noMosts.gifsToPrefetch.map(\.key) == ["tenor:1", "giphy:2", "file:party.gif"], "the award still plays them")
        #expect(game.show().gifsToPrefetch.isEmpty)
    }

    // MARK: Posting

    @Test func theMostPostedGIFPostLinksTheGIFsSoDiscordPlaysThem() {
        var session = ShowSession(show: gifShow(), haikus: [])
        session.selectAndOpenVoting("mosts-topGIFs")
        let post = SlidePost(id: 0, slide: .awardRevealed("mosts-topGIFs"), session: session, channelID: "c1", channelName: "general")

        #expect(post.content == """
            🎞️ **Most-posted GIF**: **cat dance** (3 posts)
            https://tenor.com/view/cat-dance-gif-1
            3rd: https://giphy.com/gifs/dog-2
            """)
    }

    @Test func theGIFAwardPostLinksEachPersonsGoToGIF() {
        var session = ShowSession(show: gifShow(), haikus: [])
        session.selectAndOpenVoting("gif")
        session.enterPrediction(voterID: "bob", text: "alice")
        session.reveal()
        let post = SlidePost(id: 0, slide: .awardRevealed("gif"), session: session, channelID: "c1", channelName: "general")

        #expect(post.content == """
            📼 **Reaction GIF Dispenser** goes to **Alice**!
            ✅ Bob
            Alice’s go-to GIF: https://tenor.com/view/cat-dance-gif-1
            Bob: https://giphy.com/gifs/dog-2
            """)
    }

    @Test func aPostLinksAtMostFiveGIFsWithoutRepeats() {
        let links = (1...7).map { "https://tenor.com/view/g-gif-\($0)" }
        let lines = SlidePost.gifLines([("", links[0])] + links.dropFirst().map { ("x: ", $0) } + [("again: ", links[0])])
        #expect(lines.count == 5)
        #expect(lines.first == links[0])
    }
}

/// Records which videos were asked for a still frame.
final class StillRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] { lock.withLock { _urls } }

    func record(_ url: URL) -> Data? {
        lock.withLock { _urls.append(url) }
        return Data("PNG".utf8)
    }
}
