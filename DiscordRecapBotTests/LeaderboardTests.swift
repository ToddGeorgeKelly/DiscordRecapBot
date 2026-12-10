import Foundation
import Testing
@testable import DiscordRecapBot

struct LeaderboardTests {

    let board = Leaderboard(id: "b", title: "b", blurb: "", category: .activity, entries: [
        .init(id: "a", label: "Alice", value: 9),
        .init(id: "z", label: "Zed", value: 0),
        .init(id: "c", label: "Carl", value: 3),
        .init(id: "y", label: "Yan", value: 0),
    ].sorted { $0.value > $1.value })

    @Test func rankedKeepsFullBoardRanksAndCanHideZeros() {
        #expect(board.ranked(order: .most, hidingZeros: false).map(\.rank) == [1, 2, 3, 4])
        #expect(board.ranked(order: .least, hidingZeros: false).first?.rank == 4)

        let hidden = board.ranked(order: .least, hidingZeros: true)
        #expect(hidden.map(\.entry.label) == ["Carl", "Alice"])
        #expect(hidden.map(\.rank) == [2, 1])
    }
}
