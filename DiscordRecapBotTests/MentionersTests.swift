import Foundation
import Testing
@testable import DiscordRecapBot

/// Most Wanted's "pinged most by": who @mentioned a person the most.
struct MentionersTests {

    let noon = Date(timeIntervalSince1970: 1_772_625_600)

    func message(_ id: String, by author: String, mentions: [String]) -> ArchivedMessage {
        ArchivedMessage(id: id, channelID: "general", authorID: author, timestamp: noon, content: "hey",
                        attachmentCount: 0, stickerCount: 0, mentionedUserIDs: mentions, replyToAuthorID: nil,
                        isEdited: false, isPinned: false, reactions: [])
    }

    func archive(_ messages: [ArchivedMessage]) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "Test Server", rangeStart: noon, rangeEnd: noon.addingTimeInterval(86400))
        for user in ["alice", "bob", "carl", "dana", "eve"] {
            archive.users[user] = ArchivedUser(id: user, displayName: user.capitalized, isBot: false)
        }
        archive.users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        archive.messages = messages
        return archive
    }

    func summary(_ entries: [Leaderboard.Entry]) -> [String] {
        entries.map { "\($0.label) \(Int($0.value))" }
    }

    @Test func topThreeMentionersMostFirst() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "bob", mentions: ["alice"]),
            message("2", by: "bob", mentions: ["alice"]),
            message("3", by: "bob", mentions: ["alice"]),
            message("4", by: "carl", mentions: ["alice"]),
            message("5", by: "dana", mentions: ["alice"]),
            message("6", by: "dana", mentions: ["alice"]),
            message("7", by: "eve", mentions: ["bob"]),
        ]))
        let top = mentioners.top(for: "alice")
        #expect(summary(top) == ["Bob 3", "Dana 2", "Carl 1"])
        #expect(top.map(\.people) == [["bob"], ["dana"], ["carl"]])
        #expect(top.map(\.id) == ["bob", "dana", "carl"])
    }

    @Test func onlyThreeAreKept() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "bob", mentions: ["alice"]),
            message("2", by: "carl", mentions: ["alice"]),
            message("3", by: "dana", mentions: ["alice"]),
            message("4", by: "eve", mentions: ["alice"]),
        ]))
        #expect(mentioners.top(for: "alice").count == 3)
    }

    @Test func tiesGoByNameThenID() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "dana", mentions: ["alice"]),
            message("2", by: "bob", mentions: ["alice"]),
            message("3", by: "eve", mentions: ["alice"]),
            message("4", by: "carl", mentions: ["alice"]),
        ]))
        #expect(summary(mentioners.top(for: "alice")) == ["Bob 1", "Carl 1", "Dana 1"])
    }

    @Test func selfMentionsDontCount() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "alice", mentions: ["alice"]),
            message("2", by: "alice", mentions: ["alice"]),
            message("3", by: "bob", mentions: ["alice"]),
        ]))
        #expect(summary(mentioners.top(for: "alice")) == ["Bob 1"])
    }

    /// Like the Got @'d board: one mention per message, however many times it pings the same person.
    @Test func aMessageCountsOnce() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "bob", mentions: ["alice", "alice", "alice"]),
        ]))
        #expect(summary(mentioners.top(for: "alice")) == ["Bob 1"])
    }

    @Test func botsAreNotMentioners() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "robo", mentions: ["alice"]),
            message("2", by: "robo", mentions: ["alice"]),
            message("3", by: "bob", mentions: ["alice"]),
        ]))
        #expect(summary(mentioners.top(for: "alice")) == ["Bob 1"])
    }

    @Test func hiddenPeopleAreLeftOutAndTheNextOneMovesUp() {
        let mentioners = Mentioners(archive: archive([
            message("1", by: "bob", mentions: ["alice"]),
            message("2", by: "bob", mentions: ["alice"]),
            message("3", by: "carl", mentions: ["alice"]),
            message("4", by: "dana", mentions: ["alice"]),
            message("5", by: "eve", mentions: ["alice"]),
        ]))
        #expect(summary(mentioners.top(for: "alice", hiding: ["bob"])) == ["Carl 1", "Dana 1", "Eve 1"])
    }

    @Test func nobodyMentionedThemIsEmpty() {
        let mentioners = Mentioners(archive: archive([message("1", by: "bob", mentions: ["carl"])]))
        #expect(mentioners.top(for: "alice").isEmpty)
        #expect(Mentioners().top(for: "alice").isEmpty)
    }

    @Test func formerMembersStillGetANameStandIn() {
        let mentioners = Mentioners(archive: archive([message("1", by: "gone1234", mentions: ["alice"])]))
        #expect(summary(mentioners.top(for: "alice")) == ["Unknown (1234) 1"])
    }

    // MARK: On the show

    func show(hidden: Set<String> = [], mostsReceived: [(String, Double)]) -> AwardShow {
        let board = Leaderboard(id: "mentionsReceived", title: "Got @'d", blurb: "", category: .activity,
                                entries: mostsReceived.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) })
        let yapper = Leaderboard(id: "messages", title: "Messages", blurb: "", category: .activity,
                                 entries: [Leaderboard.Entry(id: "alice", label: "Alice", value: 9, people: ["alice"])])
        let mentioners = Mentioners(archive: archive([
            message("1", by: "bob", mentions: ["alice"]),
            message("2", by: "bob", mentions: ["alice"]),
            message("3", by: "carl", mentions: ["alice"]),
            message("4", by: "dana", mentions: ["alice"]),
            message("5", by: "eve", mentions: ["alice"]),
        ]))
        return AwardShow(boards: [board, yapper], afterHoursBoards: [], users: archive([]).users, hidden: hidden, hostID: "",
                         mentioners: mentioners)
    }

    @Test func mostWantedRevealShowsWhoPingedTheWinner() throws {
        let show = show(mostsReceived: [("alice", 5), ("bob", 1)])
        let tile = try #require(show.tile("most_wanted"))
        let winner = try #require(tile.winners.first)
        #expect(summary(show.topMentioners(of: winner, on: tile)) == ["Bob 2", "Carl 1", "Dana 1"])
    }

    @Test func showLeavesHiddenPeopleOutOfMentioners() throws {
        let show = show(hidden: ["bob"], mostsReceived: [("alice", 5)])
        let tile = try #require(show.tile("most_wanted"))
        let winner = try #require(tile.winners.first)
        #expect(summary(show.topMentioners(of: winner, on: tile)) == ["Carl 1", "Dana 1", "Eve 1"])
    }

    @Test func otherAwardsHaveNoMentioners() throws {
        let show = show(mostsReceived: [("alice", 5)])
        let tile = try #require(show.tile("yapper"))
        let winner = try #require(tile.winners.first)
        #expect(show.topMentioners(of: winner, on: tile).isEmpty)
    }
}
