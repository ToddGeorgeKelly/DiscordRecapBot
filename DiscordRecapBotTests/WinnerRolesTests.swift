import Foundation
import Testing
@testable import DiscordRecapBot

/// Winner roles: one Discord role per award, moved to the winners at each reveal.
struct WinnerRolesTests {

    func board(_ id: String, _ values: [(String, Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .activity,
                    entries: values.map { Leaderboard.Entry(id: $0.0, label: $0.0.capitalized, value: $0.1, people: [$0.0]) })
    }

    func pairBoard(_ id: String, _ values: [([String], Double)]) -> Leaderboard {
        Leaderboard(id: id, title: id, blurb: "", category: .pairs,
                    entries: values.map {
                        Leaderboard.Entry(id: $0.0.joined(separator: "+"), label: $0.0.joined(separator: " & "), value: $0.1, people: $0.0)
                    })
    }

    var users: [String: ArchivedUser] {
        var users: [String: ArchivedUser] = [:]
        for name in ["alice", "bob", "carl", "dana", "host"] {
            users[name] = ArchivedUser(id: name, displayName: name.capitalized, isBot: false)
        }
        users["robo"] = ArchivedUser(id: "robo", displayName: "Robo", isBot: true)
        return users
    }

    /// Yapper goes to Alice, Weekend is a tie between Bob and Carl, Duo goes to Alice & Bob, Thirstiest (After Hours) to Dana.
    func session(hidden: Set<String> = [], messages: [(String, Double)] = [("alice", 50), ("bob", 30)]) -> ShowSession {
        var show = AwardShow(boards: [
            board("messages", messages),
            board("weekend", [("bob", 7), ("carl", 7), ("alice", 2)]),
            pairBoard("duos", [(["alice", "bob"], 12), (["carl", "dana"], 4)]),
        ], afterHoursBoards: [board("nsfwMessages", [("dana", 9)])], users: users, hidden: hidden, hostID: "host")
        show.includesAfterHours = true
        return ShowSession(show: show, haikus: [])
    }

    func revealing(_ awardID: String, in session: ShowSession) -> ShowSession {
        var after = session
        after.selectAndOpenVoting(awardID)
        after.reveal()
        return after
    }

    var on: WinnerRoleSettings {
        var settings = WinnerRoleSettings()
        settings.givesRoles = true
        return settings
    }

    func role(_ id: String, _ name: String, position: Int = 1, managed: Bool = false, permissions: String = "0") -> DiscordRole {
        DiscordRole(id: id, name: name, color: 0, position: position, managed: managed, permissions: permissions)
    }

    // MARK: Names

    let yapper = Award.all.first { $0.id == "yapper" }!

    @Test func everyBuiltInAwardHasItsOwnStandaloneTitle() {
        let titles = (Award.all + Award.afterHours).map { WinnerRoleSettings().roleTitle(for: $0) }
        for (award, title) in zip(Award.all + Award.afterHours, titles) {
            #expect(!title.trimmingCharacters(in: .whitespaces).isEmpty, "\(award.id) has no title")
            #expect(!title.lowercased().contains("of the year"), "\(award.id): \(title)")
            #expect(WinnerRoles.defaultTitles[award.id] != nil, "\(award.id) falls back to its name")
        }
        #expect(Set(titles).count == titles.count)
    }

    @Test func defaultTitlesAreTheFunnyOnes() {
        let settings = WinnerRoleSettings()
        func title(_ id: String) -> String { settings.roleTitle(for: (Award.all + Award.afterHours).first { $0.id == id }!) }
        #expect(title("yapper") == "Mother Yapper")
        #expect(title("killer") == "Total Party Wipe")
        #expect(title("duo") == "Duo Queue")
        #expect(title("enabler") == "Hype Bottom")
        #expect(title("splash") == "Splash Zone")
    }

    @Test func customAwardsDefaultToTheirNameAsIs() {
        let custom = Award(id: "custom-1", emoji: "🐸", name: "  Frog Fan  ", goesTo: "", boardID: "custom-1")
        #expect(WinnerRoleSettings().roleTitle(for: custom) == "Frog Fan")
    }

    @Test func theHostsTitleWinsTrimmedAndBlankMeansDefault() {
        var settings = WinnerRoleSettings()
        settings.roleTitles["yapper"] = "  Chatterbox  "
        #expect(settings.roleTitle(for: yapper) == "Chatterbox")
        settings.roleTitles["yapper"] = "   "
        #expect(settings.roleTitle(for: yapper) == "Mother Yapper")
    }

    @Test func titlesAreClampedToDiscordsHundredCharacters() {
        var settings = WinnerRoleSettings()
        settings.roleTitles["yapper"] = String(repeating: "a", count: 150)
        #expect(settings.roleTitle(for: yapper).count == 100)
        settings.roleTitles["yapper"] = String(repeating: "👍🏽", count: 60)
        #expect(settings.roleTitle(for: yapper).unicodeScalars.count <= 100)
    }

    @Test func oldSavedSettingsWithoutTitlesStillLoad() throws {
        let json = #"{"givesRoles":true,"roleIDs":{"yapper":"r1"}}"#
        let settings = try JSONDecoder().decode(WinnerRoleSettings.self, from: Data(json.utf8))
        #expect(settings.givesRoles)
        #expect(settings.roleIDs == ["yapper": "r1"])
        #expect(settings.roleTitles.isEmpty)
    }

    @Test func settingsDefaultToOffWithAnAwardWinnerSharedRole() {
        let settings = WinnerRoleSettings()
        #expect(!settings.givesRoles)
        #expect(!settings.givesSharedRole)
        #expect(settings.sharedRoleName == "Award Winner")
        #expect(!settings.includesAfterHours)
    }

    @Test func settingsAreSavedPerServer() throws {
        let store = ArchiveStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.winnerRoleSettings(guildID: "g1") == WinnerRoleSettings())
        var settings = on
        settings.givesSharedRole = true
        settings.sharedRoleName = "Legend"
        settings.roleIDs = ["yapper": "r1"]
        settings.sharedRoleID = "r2"
        settings.roleTitles = ["yapper": "Chatterbox"]

        try store.saveWinnerRoleSettings(settings, guildID: "g1")

        #expect(store.winnerRoleSettings(guildID: "g1") == settings)
        #expect(store.winnerRoleSettings(guildID: "g2") == WinnerRoleSettings())
    }

    // MARK: Finding the role

    @Test func reusesTheStoredRoleWhenItStillHasTheWantedName() {
        let roles = [role("r1", "Mother Yapper"), role("r2", "Mother Yapper")]
        #expect(WinnerRoles.resolve(name: "Mother Yapper", storedID: "r2", in: roles) == .existing("r2"))
    }

    @Test func renamesTheStoredRoleWhenItsNameIsOld() {
        // Made in an earlier year as "Certified Yapper of the Year"; the award's title is now Mother Yapper.
        let roles = [role("r1", "Certified Yapper of the Year")]
        #expect(WinnerRoles.resolve(name: "Mother Yapper", storedID: "r1", in: roles) == .rename("r1", to: "Mother Yapper"))
    }

    @Test func fallsBackToARoleWithTheSameName() {
        let roles = [role("g1", "@everyone", position: 0), role("r1", "certified yapper of the year")]
        #expect(WinnerRoles.resolve(name: "Certified Yapper of the Year", storedID: "deleted", in: roles) == .existing("r1"))
        #expect(WinnerRoles.resolve(name: "Certified Yapper of the Year", storedID: nil, in: roles) == .existing("r1"))
    }

    @Test func createsTheRoleWhenNoneMatches() {
        let roles = [role("r1", "Certified Yapper of the Year", managed: true), role("r2", "Yapper")]
        #expect(WinnerRoles.resolve(name: "Certified Yapper of the Year", storedID: nil, in: roles) == .create("Certified Yapper of the Year"))
    }

    // MARK: Planning a reveal

    @Test func moveGivesTheWinnerTheRoleAndTakesItFromLastYearsHolder() {
        let holdings: [String: Set<String>] = ["bob": ["yap"], "carl": ["other"]]
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["alice"], holdings: holdings, awardRoleIDs: ["yap"], sharedRoleID: nil)
        #expect(Set(changes) == [.init(userID: "alice", roleID: "yap", adds: true), .init(userID: "bob", roleID: "yap", adds: false)])
    }

    @Test func aWinnerWhoAlreadyHasTheRoleKeepsItWithNoCalls() {
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["alice"], holdings: ["alice": ["yap"]], awardRoleIDs: ["yap"], sharedRoleID: nil)
        #expect(changes.isEmpty)
    }

    @Test func tiesAndPairsGiveEveryWinnerTheRole() {
        let changes = WinnerRoles.plan(roleID: "duo", winners: ["alice", "bob"], holdings: ["bob": ["duo"], "dana": ["duo"]],
                                       awardRoleIDs: ["duo"], sharedRoleID: nil)
        #expect(Set(changes) == [.init(userID: "alice", roleID: "duo", adds: true), .init(userID: "dana", roleID: "duo", adds: false)])
    }

    @Test func rerunWithANewWinnerMovesTheRoleAgain() {
        // Alice got it on the first reveal; the re-run reveals Bob.
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["bob"], holdings: ["alice": ["yap"]], awardRoleIDs: ["yap"], sharedRoleID: nil)
        #expect(Set(changes) == [.init(userID: "bob", roleID: "yap", adds: true), .init(userID: "alice", roleID: "yap", adds: false)])
    }

    @Test func sharedRoleGoesToWinnersWhoLackIt() {
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["alice", "bob"], holdings: ["bob": ["win"]],
                                       awardRoleIDs: ["yap"], sharedRoleID: "win")
        #expect(Set(changes) == [.init(userID: "alice", roleID: "yap", adds: true), .init(userID: "bob", roleID: "yap", adds: true),
                                 .init(userID: "alice", roleID: "win", adds: true)])
    }

    @Test func sharedRoleStaysWithSomeoneWhoStillWinsAnotherAward() {
        // Bob loses Yapper but still holds Weekend Warrior.
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["alice"], holdings: ["alice": ["win"], "bob": ["yap", "wk", "win"]],
                                       awardRoleIDs: ["yap", "wk"], sharedRoleID: "win")
        #expect(Set(changes) == [.init(userID: "alice", roleID: "yap", adds: true), .init(userID: "bob", roleID: "yap", adds: false)])
    }

    @Test func sharedRoleLeavesSomeoneWhoNoLongerWinsAnything() {
        let changes = WinnerRoles.plan(roleID: "yap", winners: ["alice"], holdings: ["bob": ["yap", "win"]],
                                       awardRoleIDs: ["yap", "wk"], sharedRoleID: "win")
        #expect(Set(changes) == [.init(userID: "alice", roleID: "yap", adds: true), .init(userID: "bob", roleID: "yap", adds: false),
                                 .init(userID: "alice", roleID: "win", adds: true), .init(userID: "bob", roleID: "win", adds: false)])
    }

    @Test func sharedRoleAcrossSeveralReveals() {
        var holdings: [String: Set<String>] = ["carl": ["yap", "win"]]
        func apply(_ changes: [WinnerRoles.Change]) {
            for change in changes {
                if change.adds { holdings[change.userID, default: []].insert(change.roleID) } else { holdings[change.userID]?.remove(change.roleID) }
            }
        }
        // Weekend Warrior to Alice: Carl still holds last year's Yapper, so keeps the shared role.
        apply(WinnerRoles.plan(roleID: "wk", winners: ["alice"], holdings: holdings, awardRoleIDs: ["yap", "wk"], sharedRoleID: "win"))
        #expect(holdings["carl"] == ["yap", "win"])
        #expect(holdings["alice"] == ["wk", "win"])
        // Yapper to Alice too: Carl has nothing left, so the shared role goes.
        apply(WinnerRoles.plan(roleID: "yap", winners: ["alice"], holdings: holdings, awardRoleIDs: ["yap", "wk"], sharedRoleID: "win"))
        #expect(holdings["carl"] == [])
        #expect(holdings["alice"] == ["wk", "yap", "win"])
    }

    // MARK: Which reveals give roles

    @Test func switchOffMeansNoReveals() {
        let before = session()
        #expect(WinnerRoles.reveals(from: before, to: revealing("yapper", in: before), settings: WinnerRoleSettings()).isEmpty)
    }

    @Test func aRevealGivesTheAwardsWinners() {
        let before = session()
        let reveals = WinnerRoles.reveals(from: before, to: revealing("weekend", in: before), settings: on)
        #expect(reveals.map(\.award.id) == ["weekend"])
        #expect(reveals.first?.winners == ["bob", "carl"])
    }

    @Test func pairAwardsGiveBothPeople() {
        let before = session()
        #expect(WinnerRoles.reveals(from: before, to: revealing("duo", in: before), settings: on).first?.winners == ["alice", "bob"])
    }

    @Test func openingAnAwardOrRevealingItAgainOnScreenGivesNothingNew() {
        let before = session()
        var opened = before
        opened.selectAndOpenVoting("yapper")
        #expect(WinnerRoles.reveals(from: before, to: opened, settings: on).isEmpty)
        let revealed = revealing("yapper", in: before)
        var backToGrid = revealed
        backToGrid.backToGrid()
        #expect(WinnerRoles.reveals(from: revealed, to: backToGrid, settings: on).isEmpty)
    }

    @Test func runAgainThenRevealGivesTheRolesAgain() {
        var session = revealing("yapper", in: session())
        session.runAgain("yapper")
        var after = session
        after.reveal()
        #expect(WinnerRoles.reveals(from: session, to: after, settings: on).map(\.award.id) == ["yapper"])
    }

    @Test func afterHoursAwardsAreSkippedUnlessTurnedOn() {
        let before = session()
        let after = revealing("thirstiest", in: before)
        #expect(WinnerRoles.reveals(from: before, to: after, settings: on).isEmpty)
        var withAfterHours = on
        withAfterHours.includesAfterHours = true
        #expect(WinnerRoles.reveals(from: before, to: after, settings: withAfterHours).first?.winners == ["dana"])
    }

    @Test func botsAndOmittedPeopleNeverGetRoles() {
        // The bot tops Yapper's board, and Bob (tied for Weekend Warrior) is omitted.
        let before = session(hidden: ["bob"], messages: [("robo", 90), ("alice", 50)])
        let yapper = WinnerRoles.reveals(from: before, to: revealing("yapper", in: before), settings: on)
        #expect(yapper.first.map { !$0.winners.contains("robo") } ?? true)
        let weekend = WinnerRoles.reveals(from: before, to: revealing("weekend", in: before), settings: on)
        #expect(weekend.first.map { !$0.winners.contains("bob") } ?? true)
    }

    // MARK: Permission check

    static let manageRoles = String(1 << 28)

    @Test func missingManageRolesIsExplained() {
        let roles = [role("g1", "@everyone", position: 0), role("bot", "RecapBot", position: 5, managed: true, permissions: "2048")]
        let problem = WinnerRoles.problem(guildID: "g1", botRoleIDs: ["bot"], roles: roles, targetRoleIDs: [])
        #expect(problem == .missingManageRoles(botRole: "RecapBot"))
        #expect(problem?.explanation.contains("Manage Roles") == true)
        #expect(problem?.explanation.contains("Server Settings → Roles") == true)
    }

    @Test func manageRolesOnEveryoneOrAdministratorCounts() {
        let viaEveryone = [role("g1", "@everyone", position: 0, permissions: Self.manageRoles), role("bot", "RecapBot", position: 5)]
        #expect(WinnerRoles.problem(guildID: "g1", botRoleIDs: ["bot"], roles: viaEveryone, targetRoleIDs: []) == nil)
        let admin = [role("g1", "@everyone", position: 0), role("bot", "RecapBot", position: 5, permissions: "8")]
        #expect(WinnerRoles.problem(guildID: "g1", botRoleIDs: ["bot"], roles: admin, targetRoleIDs: []) == nil)
    }

    @Test func botRoleBelowAnAwardRoleIsExplained() {
        let roles = [
            role("g1", "@everyone", position: 0),
            role("bot", "RecapBot", position: 3, permissions: Self.manageRoles),
            role("yap", "Certified Yapper of the Year", position: 4),
            role("wk", "Weekend Warrior of the Year", position: 2),
        ]
        let problem = WinnerRoles.problem(guildID: "g1", botRoleIDs: ["bot"], roles: roles, targetRoleIDs: ["yap", "wk"])
        #expect(problem == .botRoleTooLow(botRole: "RecapBot", above: ["Certified Yapper of the Year"]))
        #expect(problem?.explanation.contains("drag") == true)
        #expect(problem?.explanation.contains("Certified Yapper of the Year") == true)
    }

    @Test func botAboveEveryAwardRoleIsFine() {
        let roles = [role("g1", "@everyone", position: 0), role("bot", "RecapBot", position: 9, permissions: Self.manageRoles),
                     role("yap", "Certified Yapper of the Year", position: 4)]
        #expect(WinnerRoles.problem(guildID: "g1", botRoleIDs: ["bot"], roles: roles, targetRoleIDs: ["yap"]) == nil)
    }
}
