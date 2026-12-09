import Foundation

/// Flattens leaderboards into one spreadsheet-friendly CSV.
nonisolated enum CSVExport {
    static func csv(for boards: [Leaderboard]) -> String {
        var lines = ["Leaderboard,Rank,Name,Value,Detail"]
        for board in boards {
            for (index, entry) in board.entries.enumerated() {
                lines.append([board.title, String(index + 1), entry.label, format(entry.value), entry.detail ?? ""]
                    .map(escape).joined(separator: ","))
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
