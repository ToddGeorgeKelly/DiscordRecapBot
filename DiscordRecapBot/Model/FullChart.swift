import Foundation

/// The full chart the host can put up after a reveal: everyone with a number on the award's board, as bars.
///
/// The rules:
/// - It charts the big spot's board: per message when that side has the big spot, the counts otherwise.
/// - The same people as the reveal: the winners first (highlighted), then everyone the reveal could list as a runner-up,
///   best first. So nobody at zero (unless zero can win), no hidden people, nobody the max-awards limit left out.
/// - At most `chartLimit` bars; the rest are counted as "N more".
/// - Server Mosts tiles have no chart.
nonisolated extension AwardShow {

    struct Chart: Hashable, Sendable {
        struct Bar: Identifiable, Hashable, Sendable {
            var id: String
            var label: String
            /// Who the bar is about, for avatars. Empty for a row that isn't a person.
            var people: [String]
            var value: Double
            /// "1,234", "53%", or "1.4".
            var valueText: String
            var isWinner: Bool
        }

        /// The shown bars, best first.
        var bars: [Bar]
        /// How many more people have a number but don't fit.
        var more: Int
        /// What the bars measure: the award's line, or "Per message · 100+ messages".
        var caption: String

        /// The longest bar's value, for scaling. At least a sliver above zero so empty boards don't divide by zero.
        var maxValue: Double { max(bars.map(\.value).max() ?? 0, .leastNonzeroMagnitude) }
    }

    /// The most bars a chart shows.
    static let chartLimit = 25

    /// A revealed (or any) award tile's full chart. Nil for a Server Mosts tile, an award not on the grid, or no data.
    func chart(for awardID: String) -> Chart? {
        guard let tile = tile(awardID), !tile.isMosts else { return nil }
        let rateLeads = tile.revealLayout == .rates || (tile.revealLayout == .split && tile.perMessageLeads)
        var bars: [Chart.Bar]
        let caption: String
        if rateLeads {
            let rows = tile.rateWinners.map { ($0, true) } + rateRunnersUp(for: awardID, count: .max).map { ($0, false) }
            bars = rows.map { row, isWinner in
                Chart.Bar(id: row.id, label: row.label, people: row.people, value: row.rate, valueText: row.valueText, isWinner: isWinner)
            }
            caption = "Per message · \(scoring.minMessages.formatted())+ messages"
        } else {
            let entries = tile.winners.map { ($0, true) } + runnersUp(for: awardID, count: .max).map { ($0, false) }
            bars = entries.map { entry, isWinner in
                Chart.Bar(id: entry.id, label: entry.label, people: entry.people, value: entry.value,
                          valueText: AwardShow.format(entry.value), isWinner: isWinner)
            }
            caption = tile.award.goesTo
        }
        guard !bars.isEmpty else { return nil }
        let more = max(0, bars.count - Self.chartLimit)
        bars = Array(bars.prefix(Self.chartLimit))
        return Chart(bars: bars, more: more, caption: caption)
    }
}
