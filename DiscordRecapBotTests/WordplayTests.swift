import Foundation
import Testing
@testable import DiscordRecapBot

/// Pangrams, palindromes, keyboard smashes, 69s and 420s, 11:11 wishes, jinxes, and self-replies.
struct WordplayTests {

    let stats = RecapStatsTests()

    /// Noon on the test Wednesday (UTC) plus some seconds.
    func noon(plus seconds: TimeInterval) -> Date {
        stats.wednesday(hour: 12).addingTimeInterval(seconds)
    }

    func counts(_ key: String, _ server: ServerArchive, timeZone: TimeZone? = nil) -> [String: Double] {
        let boards = RecapStats.leaderboards(for: server, timeZone: timeZone ?? stats.utc)
        return Dictionary(uniqueKeysWithValues: stats.board(key, boards).entries.map { ($0.label, $0.value) })
    }

    // MARK: Accidental Pangram

    @Test func pangramsUseEveryLetterIgnoringCase() {
        #expect(Wordplay.isPangram("The quick brown fox jumps over the lazy dog"))
        #expect(Wordplay.isPangram("SPHINX OF BLACK QUARTZ, JUDGE MY VOW!"))
        #expect(!Wordplay.isPangram("The quick brown fox jumps over the lazy cat"))
        #expect(!Wordplay.isPangram(""))
    }

    @Test func pangramBoardCountsMessagesPerPerson() {
        let fox = "the quick brown fox jumps over the lazy dog"
        let server = stats.archive([
            stats.message("1", by: "alice", fox), stats.message("2", by: "alice", fox),
            stats.message("3", by: "bob", fox), stats.message("4", by: "carl", "hello there"),
        ])
        #expect(counts("pangrams", server) == ["Alice": 2, "Bob": 1, "Carl": 0])
    }

    // MARK: Accidental Palindrome

    @Test func palindromesReadTheSameBackwardOverThreeOrMoreWords() {
        #expect(Wordplay.isPalindrome("A man, a plan, a canal: Panama!"))
        #expect(Wordplay.isPalindrome("Was it a car or a cat I saw?"))
        #expect(Wordplay.isPalindrome("never odd or even"))
        #expect(!Wordplay.isPalindrome("racecar"))                 // one word
        #expect(!Wordplay.isPalindrome("step on no"))              // not a palindrome
        #expect(!Wordplay.isPalindrome("wow wow wow"))             // one word said three times
        #expect(!Wordplay.isPalindrome("123 456 321"))             // no letters
    }

    @Test func palindromeBoardCountsMessagesPerPerson() {
        let server = stats.archive([
            stats.message("1", by: "bob", "never odd or even"), stats.message("2", by: "alice", "not one at all"),
        ])
        #expect(counts("palindromes", server) == ["Alice": 0, "Bob": 1, "Carl": 0])
    }

    // MARK: Keyboard Smash

    @Test func keyboardSmashesAreOneTokenOfHomeRowGibberish() {
        for smash in ["asdfjkl", "jfkdlsjf", "ajdhskfjg", "ASDFGHJKL", "  sdkfjhsdkf  ", "fjdks;"] {
            #expect(Wordplay.isKeyboardSmash(smash), "\(smash) should be a smash")
        }
    }

    @Test func realWordsAndLaughsAreNotKeyboardSmashes() {
        for word in ["salad", "flask", "flasks", "salads", "alaska", "dashboard", "hahaha", "lol", "asdf",
                     "asdfjkl please", "qwerty", "haggadah", ""] {
            #expect(!Wordplay.isKeyboardSmash(word), "\(word) should not be a smash")
        }
    }

    @Test func keyboardSmashBoardCountsMessagesPerPerson() {
        let server = stats.archive([
            stats.message("1", by: "carl", "asdfjkl"), stats.message("2", by: "carl", "jfkdlsjf"),
            stats.message("3", by: "alice", "salads"),
        ])
        #expect(counts("keyboardSmashes", server) == ["Alice": 0, "Bob": 0, "Carl": 2])
    }

    // MARK: Nice.

    @Test func niceCountsStandalone69And420() {
        #expect(Wordplay.isNice("69"))
        #expect(Wordplay.isNice("it costs $420."))
        #expect(Wordplay.isNice("room 69, nice"))
        #expect(!Wordplay.isNice("6969"))
        #expect(!Wordplay.isNice("1420"))
        #expect(!Wordplay.isNice("4200 and 1690"))
        #expect(!Wordplay.isNice("0.69 or 69.5"))
        #expect(!Wordplay.isNice("hello there"))
    }

    @Test func niceIgnoresLinksMentionsAndCustomEmoji() {
        #expect(!Wordplay.isNice("https://example.com/69/420"))
        #expect(!Wordplay.isNice("hey <@420> look"))
        #expect(!Wordplay.isNice("<:pog:420> <a:dance:69>"))
        #expect(Wordplay.isNice("<@123> 420"))
    }

    @Test func niceBoardCountsMessagesPerPerson() {
        let server = stats.archive([
            stats.message("1", by: "bob", "69"), stats.message("2", by: "bob", "420 blaze it"),
            stats.message("3", by: "alice", "1690"),
        ])
        #expect(counts("nice", server) == ["Alice": 0, "Bob": 2, "Carl": 0])
    }

    // MARK: Make a Wish

    @Test func wishesAreMessagesAtExactly1111InTheChosenTimeZone() {
        let server = stats.archive([
            stats.message("1", by: "alice", at: stats.minute(11 * 60 + 11)),
            stats.message("2", by: "alice", at: stats.minute(23 * 60 + 11).addingTimeInterval(59)),
            stats.message("3", by: "bob", at: stats.minute(11 * 60 + 12)),
            stats.message("4", by: "bob", at: stats.minute(18 * 60 + 11)),   // 11:11 AM in Phoenix (UTC-7)
            stats.message("5", by: "carl", at: stats.minute(1 * 60 + 11)),
        ])
        #expect(counts("wishes", server) == ["Alice": 2, "Bob": 0, "Carl": 0])
        #expect(counts("wishes", server, timeZone: TimeZone(identifier: "America/Phoenix")!) == ["Alice": 0, "Bob": 1, "Carl": 0])
    }

    // MARK: Talking to Myself

    @Test func selfRepliesCountRepliesToTheirOwnMessages() {
        let server = stats.archive([
            stats.message("1", by: "alice", replyTo: "alice"), stats.message("2", by: "alice", replyTo: "alice"),
            stats.message("3", by: "alice", replyTo: "bob"), stats.message("4", by: "bob", replyTo: "bob"),
            stats.message("5", by: "carl"),
        ])
        #expect(counts("selfReplies", server) == ["Alice": 2, "Bob": 1, "Carl": 0])
    }

    // MARK: Jinx!

    @Test func jinxTextIgnoresCaseSpacingAndTrailingPunctuation() {
        #expect(Wordplay.jinxText("  Good   MORNING!!! ") == "good morning")
        #expect(Wordplay.jinxText("lol?") == "lol")
        #expect(Wordplay.jinxText("wait... what") == "wait... what")
        #expect(Wordplay.jinxText("   ") == nil)
        #expect(Wordplay.jinxText("?!") == nil)
    }

    @Test func jinxesArePairsSayingTheSameThingWithin10Seconds() {
        var server = stats.archive([
            stats.message("1", by: "alice", "lol", at: noon(plus: 0)),
            stats.message("2", by: "bob", "LOL!", at: noon(plus: 5)),              // jinx: Alice & Bob
            stats.message("3", by: "carl", "lol", at: noon(plus: 30)),             // too late
            stats.message("4", by: "alice", "same", at: noon(plus: 100)),
            stats.message("5", by: "alice", "same", at: noon(plus: 102)),          // same person
            stats.message("6", by: "bob", "hi", at: noon(plus: 200), channel: "random"),
            stats.message("7", by: "carl", "hi", at: noon(plus: 201)),             // different channel
            stats.message("8", by: "alice", "", at: noon(plus: 300), attachments: 1),
            stats.message("9", by: "bob", "", at: noon(plus: 301), attachments: 1), // attachment-only
            stats.message("10", by: "bob", "good morning", at: noon(plus: 400)),
            stats.message("11", by: "carl", "Good  morning.", at: noon(plus: 410)), // jinx: Bob & Carl, exactly 10s
            stats.message("12", by: "bob", "nooo", at: noon(plus: 500)),
            stats.message("13", by: "alice", "nooo", at: noon(plus: 501)),         // jinx: Alice & Bob
            stats.message("14", by: "robot", "nooo", at: noon(plus: 502)),         // bots ignored
        ])
        server.users["robot"] = ArchivedUser(id: "robot", displayName: "Robot", isBot: true)

        let jinxes = stats.board("jinxes", RecapStats.leaderboards(for: server, timeZone: stats.utc))
        #expect(jinxes.category == .pairs)
        #expect(jinxes.entries.map(\.label) == ["Alice & Bob", "Bob & Carl"])
        #expect(jinxes.entries.map(\.value) == [2, 1])
        #expect(jinxes.entries.first?.people.sorted() == ["alice", "bob"])

        let award = Award.all.first { $0.id == "jinx" }
        #expect(award?.winner(in: [jinxes])?.label == "Alice & Bob")
    }

    @Test func omittingAPersonDropsTheirJinxPairs() {
        let server = stats.archive([
            stats.message("1", by: "alice", "lol", at: noon(plus: 0)),
            stats.message("2", by: "bob", "lol", at: noon(plus: 1)),
            stats.message("3", by: "bob", "same", at: noon(plus: 100)),
            stats.message("4", by: "carl", "same", at: noon(plus: 101)),
        ])
        let jinxes = stats.board("jinxes", RecapStats.leaderboards(for: server, timeZone: stats.utc)).omitting(["alice"])
        #expect(jinxes.entries.map(\.label) == ["Bob & Carl"])
    }

    // MARK: Awards

    @Test func theNewAwardsUseTheirBoards() {
        let wired = Dictionary(uniqueKeysWithValues: Award.all.map { ($0.id, $0.boardID) })
        #expect(wired["jinx"] == "jinxes")
        #expect(wired["pangram"] == "pangrams")
        #expect(wired["palindrome"] == "palindromes")
        #expect(wired["keyboard_smash"] == "keyboardSmashes")
        #expect(wired["make_a_wish"] == "wishes")
        #expect(wired["nice"] == "nice")
        #expect(wired["talking_to_myself"] == "selfReplies")
    }
}
