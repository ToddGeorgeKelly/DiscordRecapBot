import Foundation
import Testing
@testable import DiscordRecapBot

/// Matching emoji to Discord's Twemoji artwork bundled in the app, and splitting text into words and emoji.
struct TwemojiTests {

    // MARK: File names

    @Test func namesAreLowercaseHexCodepointsJoinedWithDashes() {
        #expect(Twemoji.name(for: "😂") == "1f602")
        #expect(Twemoji.name(for: "👍🏽") == "1f44d-1f3fd")
        #expect(Twemoji.name(for: "🇺🇸") == "1f1fa-1f1f8")
    }

    @Test func variationSelectorIsDroppedWhenThereIsNoZWJ() {
        #expect(Twemoji.name(for: "❤️") == "2764")
        #expect(Twemoji.name(for: "#️⃣") == "23-20e3")
        #expect(Twemoji.name(for: "✏️") == "270f")
    }

    @Test func zwjSequencesKeepTheirVariationSelectors() {
        #expect(Twemoji.name(for: "🏳️‍🌈") == "1f3f3-fe0f-200d-1f308")
        #expect(Twemoji.name(for: "👩‍💻") == "1f469-200d-1f4bb")
    }

    @Test func plainTextCharactersAreNotEmoji() {
        for character: Character in ["a", "#", "1", "™", "©", "!", " ", "é"] {
            #expect(Twemoji.name(for: character) == nil, "\(character)")
        }
    }

    // MARK: The bundled set

    @Test func bundledSetHasDiscordsArtwork() throws {
        let twemoji = Twemoji.bundled
        #expect(twemoji.files.count > 3900)
        for (emoji, file) in [("❤️", "2764"), ("😂", "1f602"), ("👍🏽", "1f44d-1f3fd"), ("🏳️‍🌈", "1f3f3-fe0f-200d-1f308"),
                              ("👩‍💻", "1f469-200d-1f4bb"), ("#️⃣", "23-20e3"), ("🇺🇸", "1f1fa-1f1f8")] as [(Character, String)] {
            #expect(twemoji.file(for: emoji) == file)
            let url = try #require(twemoji.url(forFile: file))
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), "\(file)")
        }
    }

    @Test func noFileMeansNil() {
        #expect(Twemoji.bundled.file(for: "™") == nil)
        #expect(Twemoji.bundled.file(for: "a") == nil)
        #expect(Twemoji(files: ["1f602"]).file(for: "😂") == "1f602")
        #expect(Twemoji(files: ["1f602"]).file(for: "🔥") == nil)
    }

    @Test func zwjSequenceFallsBackToItsNameWithoutVariationSelectors() {
        // Twemoji names 👁️‍🗨️ without the FE0Fs people type in it.
        #expect(Twemoji(files: ["1f441-200d-1f5e8"]).file(for: "👁️‍🗨️") == "1f441-200d-1f5e8")
    }

    // MARK: Text and emoji

    @Test func splitsTextAroundEmoji() {
        let twemoji = Twemoji(files: ["1f44b-1f3fd", "1f525"])
        #expect(twemoji.segments("Hi 👋🏽 there!") == [.text("Hi "), .emoji("👋🏽", file: "1f44b-1f3fd"), .text(" there!")])
        #expect(twemoji.segments("🔥🔥") == [.emoji("🔥", file: "1f525"), .emoji("🔥", file: "1f525")])
    }

    @Test func emojiWithoutArtworkAndCustomEmojiStayText() {
        let twemoji = Twemoji(files: ["1f525"])
        #expect(twemoji.segments("so 🦗 quiet™ <:pog:123> 🔥") == [.text("so 🦗 quiet™ <:pog:123> "), .emoji("🔥", file: "1f525")])
    }

    @Test func plainTextIsOneSegment() {
        #expect(Twemoji.bundled.segments("Certified Yapper") == [.text("Certified Yapper")])
        #expect(Twemoji.bundled.segments("").isEmpty)
    }
}
