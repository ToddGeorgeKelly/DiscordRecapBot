import Foundation

/// Discord IDs ("snowflakes") encode their creation time, which lets us page
/// through message history by date without downloading everything.
nonisolated enum Snowflake {
    /// Milliseconds between the Unix epoch and Discord's epoch (2015-01-01).
    static let discordEpochMilliseconds: UInt64 = 1_420_070_400_000

    static func date(from id: String) -> Date? {
        guard let value = UInt64(id) else { return nil }
        let milliseconds = (value >> 22) + discordEpochMilliseconds
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// The smallest snowflake that could have been created at `date`.
    static func id(for date: Date) -> String {
        let milliseconds = UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded()))
        let sinceDiscordEpoch = milliseconds > discordEpochMilliseconds ? milliseconds - discordEpochMilliseconds : 0
        return String(sinceDiscordEpoch << 22)
    }
}
