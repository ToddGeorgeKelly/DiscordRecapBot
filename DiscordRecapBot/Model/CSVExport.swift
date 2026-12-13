import Foundation

/// Flattens leaderboards into one spreadsheet-friendly CSV.
///
/// Every rate-able award in `awards` also gets its per-message board, whatever the scoring mode, right after the count
/// board it comes from: titled "Night Owl per message", the value a plain rate (0.53 for 53%, 1.4 replies per message),
/// the detail the raw "412 of 777". People below `minMessages` aren't on it.
nonisolated enum CSVExport {
    static func csv(for boards: [Leaderboard], awards: [Award] = [], minMessages: Int = ScoringSettings.defaultMinMessages) -> String {
        var lines = ["Leaderboard,Rank,Name,Value,Detail"]
        func add(_ board: Leaderboard) {
            for (index, entry) in board.entries.enumerated() {
                lines.append([board.title, String(index + 1), entry.label, format(entry.value), entry.detail ?? ""]
                    .map(escape).joined(separator: ","))
            }
        }
        for board in boards {
            add(board)
            for award in awards where award.boardID == board.id {
                guard var rates = RateBoard.board(awardID: award.id, boards: boards, minMessages: minMessages)?.leaderboard else { continue }
                rates.title = "\(award.name) per message"
                add(rates)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func format(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String((value * 100).rounded() / 100)
    }

    private static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
