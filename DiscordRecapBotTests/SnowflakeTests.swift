import Foundation
import Testing
@testable import DiscordRecapBot

struct SnowflakeTests {

    @Test func decodesKnownSnowflakeToDate() {
        // Example from Discord's docs: 175928847299117063 → 2016-04-30 11:18:25.796 UTC
        let date = Snowflake.date(from: "175928847299117063")
        #expect(date == Date(timeIntervalSince1970: 1_462_015_105.796))
    }

    @Test func encodesDateAsLowestSnowflakeForThatMillisecond() {
        let date = Date(timeIntervalSince1970: 1_462_015_105.796)
        let id = Snowflake.id(for: date)
        #expect(Snowflake.date(from: id) == date)
        #expect(UInt64(id)! <= 175928847299117063)
    }

    @Test func invalidSnowflakeReturnsNil() {
        #expect(Snowflake.date(from: "not-a-number") == nil)
    }
}
