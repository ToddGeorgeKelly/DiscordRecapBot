import SwiftUI

struct ContentView: View {
    let model: RecapModel
    @State private var selection: SidebarItem?

    /// The saved server the selection belongs to.
    private var results: ServerResults? {
        selection.flatMap { model.results[$0.guildID] }
    }

    private var selectedAward: Award? {
        guard case .award(let id) = selection?.page else { return nil }
        let awards = results.map { $0.awards + $0.afterHoursAwards } ?? Award.all + Award.afterHours
        return awards.first { $0.id == id }
    }

    private var selectedBoard: Leaderboard? {
        let boards = (results?.boards ?? []) + (results?.afterHoursBoards ?? [])
        return switch selection?.page {
        case .award: boards.first { $0.id == selectedAward?.boardID }
        case .board(let id): boards.first { $0.id == id }
        case .omitted, .manageAwards, .customAwards, .awardShow, .nsfwChannels, .serverMosts, .gameRoles, .likes, .recaps, .haikus, nil: nil
        }
    }

    /// Who pinged the winner most, on a Most Wanted page; empty on every other page.
    private func topMentioners(on board: Leaderboard) -> [Leaderboard.Entry] {
        guard let results, let award = selectedAward, award.boardID == AwardShow.mentionsReceivedBoardID,
              let winner = award.winner(in: [board])?.people.first else { return [] }
        return results.mentioners.top(for: winner, hiding: results.hidden)
    }

    /// Certified Banger's winning message(s), to quote on its page; empty on every other page.
    private func winningMessages(on board: Leaderboard) -> [LikedMessage] {
        guard let results, selectedAward?.boardID == MostLiked.boardID, let best = board.entries.first?.value else { return [] }
        return board.entries.prefix { $0.value == best }.compactMap { results.mostLiked.message(id: $0.id) }
    }

    /// A message award's winner(s) and all their matching messages, to list on its page; empty on every other page.
    private func matchingMessages(on board: Leaderboard) -> [LeaderboardView.WinnerMatches] {
        guard let results, let award = selectedAward, let best = award.winner(in: [board]) else { return [] }
        return board.entries.filter { $0.value == best.value }.map { winner in
            LeaderboardView.WinnerMatches(winner: winner, matches: results.examples.matches(boardID: award.boardID, for: winner))
        }
    }

    private var avatars: StageAvatars {
        model.avatars(guildID: selection?.guildID ?? "")
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, selection: $selection)
                .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        } detail: {
            detail
                .environment(\.stageAvatars, avatars)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if selection?.page == .omitted, let results, let guildID = selection?.guildID {
            OmitPeopleView(users: Array(results.archive.users.values), omitted: results.omitted,
                           formerMemberCount: results.archive.memberIDs == nil ? nil : results.archive.formerMemberIDs.count,
                           omitsFormerMembers: results.omitsFormerMembers,
                           onToggleFormerMembers: { model.setOmitsFormerMembers($0, guildID: guildID) }) {
                model.setOmitted($0, guildID: guildID)
            }
        } else if selection?.page == .manageAwards, let results, let guildID = selection?.guildID {
            ManageAwardsView(awards: results.awards + results.afterHoursAwards, boards: results.boards + results.afterHoursBoards,
                             settings: results.awardSettings) {
                model.setAwardSettings($0, guildID: guildID)
            }
        } else if selection?.page == .customAwards, let results, let guildID = selection?.guildID {
            CustomAwardsView(settings: results.customAwards, channels: results.archive.channels,
                             suggestedEmoji: results.boards.first { $0.id == "topReactionEmojis" }?.entries.prefix(30).map(\.id) ?? []) {
                model.setCustomAwards($0, guildID: guildID)
            }
        } else if selection?.page == .awardShow, let results, let guildID = selection?.guildID {
            AwardShowHostView(model: model, guildID: guildID, serverName: results.archive.guildName)
        } else if selection?.page == .nsfwChannels, let results, let guildID = selection?.guildID {
            NSFWChannelsView(channels: results.archive.channels, selected: results.nsfwChannelIDs,
                             isOverridden: results.nsfwOverride != nil) {
                model.setNSFWChannels($0, guildID: guildID)
            }
        } else if selection?.page == .serverMosts, let results, let guildID = selection?.guildID {
            ServerMostsView(mosts: results.serverMosts,
                            gamesNotice: GamesNotice(roles: results.archive.roles, gameRoleIDs: results.gameRoleIDs),
                            isRefreshingRoles: model.refreshingRoles.contains(guildID),
                            channels: results.archive.channels, excludedChannelIDs: results.mostsExcludedChannelIDs,
                            onRefreshRoles: { model.refreshRoles(guildID: guildID) },
                            onShowGameRoles: { selection = SidebarItem(guildID: guildID, page: .gameRoles) },
                            onExcludeChannels: { model.setMostsExcludedChannels($0, guildID: guildID) })
        } else if selection?.page == .gameRoles, let results, let guildID = selection?.guildID {
            GameRolesView(rows: GameRoleRow.rows(in: results.archive), hasRoles: results.archive.roles != nil,
                          selected: results.gameRoleIDs, isRefreshing: model.refreshingRoles.contains(guildID),
                          onRefresh: { model.refreshRoles(guildID: guildID) }) {
                model.setGameRoles($0, guildID: guildID)
            }
        } else if selection?.page == .likes, let results, let guildID = selection?.guildID {
            LikesView(rule: results.likeRule, canCountPeople: LikeRule.canCountPeople(in: results.archive),
                      emojiOptions: LikeRule.reactionOptions(in: results.archive),
                      preview: results.mostLiked.top(3, hiding: results.hidden)) {
                model.setLikeRule($0, guildID: guildID)
            }
        } else if selection?.page == .recaps, let results, let guildID = selection?.guildID {
            let release = model.recapRelease(guildID: guildID)
            let responder = model.recapResponders[guildID]
            RecapsView(results: results, profileProgress: model.downloads.progress(of: .profiles, guildID: guildID),
                       rareShares: model.rareShareRule(guildID: guildID), scoring: model.scoringSettings(guildID: guildID),
                       release: RecapReleasePanel(
                channels: results.archive.channels, release: release,
                channelName: release.channelID.map { model.channelName($0, guildID: guildID) } ?? "",
                hasToken: !model.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                status: responder?.status, log: responder?.log ?? [],
                onRelease: { model.setRecapsReleased($0, guildID: guildID) },
                onChannel: { model.setRecapChannelID($0, guildID: guildID) }),
                       onPickGIF: { model.setGIFPick($1, userID: $0, guildID: guildID) })
                .environment(\.stageGIFs, model.gifCache())
                .id(guildID)
        } else if selection?.page == .haikus, let results {
            HaikuListView(haikus: results.haikus)
        } else if let board = selectedBoard {
            // New identity per selection so the Most/Least toggle resets to the award's direction.
            LeaderboardView(board: board, award: selectedAward,
                            singleMessages: results?.boards.first { $0.id == selectedAward?.singleMessageBoardID },
                            topMentioners: topMentioners(on: board),
                            likedMessages: winningMessages(on: board), likeRule: results?.mostLiked.rule ?? LikeRule(),
                            matchingMessages: matchingMessages(on: board), nsfwChannels: results?.nsfwChannelIDs ?? [])
                .id(selection)
        } else if model.savedServers.isEmpty {
            SetupGuideView()
        } else {
            ContentUnavailableView("Pick an award", systemImage: "trophy",
                                   description: Text("Choose an award or stat on the left to see who's on top (or bottom)."))
        }
    }
}

#Preview {
    ContentView(model: RecapModel())
}
