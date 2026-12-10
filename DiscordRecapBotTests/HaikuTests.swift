import Foundation
import Testing
@testable import DiscordRecapBot

struct HaikuTests {

    @Test func findsAClassicHaikuWrittenOnOneLine() {
        #expect(Haiku.lines(in: "An old silent pond, a frog jumps into the pond. Splash! Silence again")
                == ["An old silent pond,", "a frog jumps into the pond.", "Splash! Silence again"])
    }

    @Test func handlesSilentEAndLeEndings() {
        #expect(Haiku.lines(in: "I am first with five then seven in the middle five again to end")
                == ["I am first with five", "then seven in the middle", "five again to end"])
        #expect(Haiku.lines(in: "Haikus are easy. But often they don't make sense. Refrigerator.")
                == ["Haikus are easy.", "But often they don't make sense.", "Refrigerator."])
    }

    @Test func rejectsTextThatIsNotAHaiku() {
        #expect(Haiku.lines(in: "hello there") == nil)
        #expect(Haiku.lines(in: "") == nil)
        // 17 syllables, but "beautiful" straddles the end of the first line.
        #expect(Haiku.lines(in: "I am so beautiful today and I went to the store and ate food") == nil)
    }

    @Test func skipsMessagesWithLinksMentionsOrNumbers() {
        #expect(Haiku.lines(in: "An old silent pond, a frog jumps into the pond. https://x.co again") == nil)
        #expect(Haiku.lines(in: "<@123> old silent pond, a frog jumps into the pond. Splash! Silence again") == nil)
        #expect(Haiku.lines(in: "An old silent pond, a frog jumps into the pond. Splash! 2 again") == nil)
    }
}
