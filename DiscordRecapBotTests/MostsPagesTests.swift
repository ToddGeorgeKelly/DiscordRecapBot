import Foundation
import Testing
@testable import DiscordRecapBot

/// The logic behind the Server Mosts, Game roles, and excluded-chats pages.
struct MostsPagesTests {

    func board(_ id: String, _ values: [Double]) -> Leaderboard {
        Leaderboard(id: id, title: "Title", blurb: "Blurb", category: .mosts,
                    entries: values.enumerated().map { .init(id: "e\($0.offset)", label: "E\($0.offset)", value: $0.element) })
    }

    // MARK: Cards

    @Test func cardSplitsTheTopPickFromTheNextFourRunnersUp() throws {
        let card = try #require(MostsCard(board: board("busiestChats", [90, 80, 70, 60, 50, 40, 30])))

        #expect(card.stat == .busiestChats)
        #expect(card.top.id == "e0")
        #expect(card.runnersUp.map(\.id) == ["e1", "e2", "e3", "e4"])
    }

    @Test func cardWithOneEntryHasNoRunnersUp() throws {
        let card = try #require(MostsCard(board: board("topWords", [3])))

        #expect(card.top.id == "e0")
        #expect(card.runnersUp.isEmpty)
    }

    @Test func emptyBoardMakesNoCard() {
        #expect(MostsCard(board: board("topWords", [])) == nil)
    }

    @Test func valueLabelsUseEachStatsUnitAndSingular() {
        #expect(ServerMosts.Stat.mostUsedEmoji.valueLabel(1) == "1 use")
        #expect(ServerMosts.Stat.mostUsedEmoji.valueLabel(12) == "12 uses")
        #expect(ServerMosts.Stat.popularGames.valueLabel(4) == "4 members")
        #expect(ServerMosts.Stat.pingedGames.valueLabel(1) == "1 ping")
        #expect(ServerMosts.Stat.busiestChats.valueLabel(1204) == "\(1204.formatted()) messages")
        #expect(ServerMosts.Stat.busiestDay.valueLabel(1) == "1 message")
        #expect(ServerMosts.Stat.topSites.valueLabel(7) == "7 links")
        #expect(ServerMosts.Stat.topGIFs.valueLabel(2) == "2 posts")
        #expect(ServerMosts.Stat.topWords.valueLabel(1) == "1 time")
    }

    // MARK: Games notice

    @Test func gamesNoticeAsksForARefreshWhenRolesWereNeverRecorded() {
        #expect(GamesNotice(roles: nil, gameRoleIDs: []) == .refreshRoles)
    }

    @Test func gamesNoticePointsToGameRolesWhenNoneArePicked() {
        let roles = [ArchivedRole(id: "r1", name: "Minecraft", color: 0, position: 1)]
        #expect(GamesNotice(roles: roles, gameRoleIDs: []) == .pickGameRoles)
        #expect(GamesNotice(roles: [], gameRoleIDs: []) == .pickGameRoles)
    }

    @Test func noGamesNoticeOnceRolesArePicked() {
        let roles = [ArchivedRole(id: "r1", name: "Minecraft", color: 0, position: 1)]
        #expect(GamesNotice(roles: roles, gameRoleIDs: ["r1"]) == nil)
    }

    // MARK: Game role rows

    func rolesArchive(memberRoleIDs: [String: [String]]?, memberIDs: Set<String>? = nil) -> ServerArchive {
        var archive = ServerArchive(guildID: "g", guildName: "G", rangeStart: .now, rangeEnd: .now)
        archive.users = [
            "alice": ArchivedUser(id: "alice", displayName: "Alice", isBot: false),
            "bob": ArchivedUser(id: "bob", displayName: "Bob", isBot: false),
            "robot": ArchivedUser(id: "robot", displayName: "Robot", isBot: true),
        ]
        archive.roles = [
            ArchivedRole(id: "val", name: "Valorant", color: 0, position: 2),
            ArchivedRole(id: "mc", name: "Minecraft", color: 0x2ECC71, position: 5),
            ArchivedRole(id: "among", name: "Among Us", color: 0, position: 2),
        ]
        archive.memberRoleIDs = memberRoleIDs
        archive.memberIDs = memberIDs
        return archive
    }

    @Test func roleRowsGoHighestPositionFirstThenByName() {
        let rows = GameRoleRow.rows(in: rolesArchive(memberRoleIDs: [:]))

        #expect(rows.map(\.id) == ["mc", "among", "val"])
    }

    @Test func roleRowsCountHumanMembersHoldingEachRole() {
        let archive = rolesArchive(memberRoleIDs: ["alice": ["mc", "val", "mc"], "bob": ["mc"], "robot": ["mc"], "newbie": ["val"]])

        let counts = Dictionary(uniqueKeysWithValues: GameRoleRow.rows(in: archive).map { ($0.id, $0.memberCount) })

        #expect(counts["mc"] == 2)
        #expect(counts["val"] == 2)
        #expect(counts["among"] == 0)
    }

    @Test func roleRowsSkipPeopleWhoLeft() {
        let archive = rolesArchive(memberRoleIDs: ["alice": ["mc"], "bob": ["mc"]], memberIDs: ["alice"])

        #expect(GameRoleRow.rows(in: archive).first { $0.id == "mc" }?.memberCount == 1)
    }

    @Test func roleRowsHaveNoCountsWithoutMemberRoles() {
        let rows = GameRoleRow.rows(in: rolesArchive(memberRoleIDs: nil))

        #expect(rows.allSatisfy { $0.memberCount == nil })
    }

    @Test func noRolesMeansNoRows() {
        var archive = rolesArchive(memberRoleIDs: nil)
        archive.roles = nil

        #expect(GameRoleRow.rows(in: archive).isEmpty)
    }

    @Test func roleColorSplitsIntoChannelsAndZeroMeansNone() throws {
        let color = try #require(ArchivedRole(id: "mc", name: "Minecraft", color: 0x2ECC71, position: 1).rgb)

        #expect(color == RoleColor(red: 0x2E / 255, green: 0xCC / 255, blue: 0x71 / 255))
        #expect(ArchivedRole(id: "x", name: "X", color: 0, position: 1).rgb == nil)
    }

    // MARK: Custom emoji

    @Test func customEmojiEntryIDsGiveTheirCDNImage() throws {
        let emoji = try #require(CustomEmoji(entryID: "pog:123456"))

        #expect(emoji.name == "pog")
        #expect(emoji.id == "123456")
        #expect(emoji.imageURL.absoluteString == "https://cdn.discordapp.com/emojis/123456.png")
    }

    @Test func unicodeEmojiAreNotCustom() {
        #expect(CustomEmoji(entryID: "🔥") == nil)
        #expect(CustomEmoji(entryID: "pog:notdigits") == nil)
        #expect(CustomEmoji(entryID: ":123") == nil)
    }

    // MARK: Excluded chats

    @Test func excludedChatPickerListsBusiestChannelsFirstThenByName() {
        let channels = [
            ArchivedChannel(id: "1", name: "memes", status: .complete, messageCount: 10),
            ArchivedChannel(id: "2", name: "general", status: .complete, messageCount: 500),
            ArchivedChannel(id: "3", name: "bots", status: .complete, messageCount: 10),
        ]

        #expect(MostsChatPicker.sorted(channels).map(\.id) == ["2", "3", "1"])
    }
}
