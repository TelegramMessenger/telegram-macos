import Colors
import FoundationUtils
import PlatformServices
import TelegramCore
@testable import TelegramUtils
import XCTest

final class PresenceTextTests: XCTestCase {
    private let colors = UserPresenceColors(grayTextColor: PlatformColor(white: 0.5, alpha: 1), accentColor: PlatformColor(0x0000ff))

    private func noon(_ year: Int, _ month: Int, _ day: Int) throws -> Int32 {
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        return Int32(date.timeIntervalSince1970)
    }

    private func lastSeen(_ time: Int32, relativeTo now: Int32, offset: TimeInterval = 0, expanded: Bool = false) -> String {
        let presence = TelegramUserPresence(status: .present(until: time), lastActivity: 0)
        let result = userPresenceText(presence, timeDifference: offset, relativeTo: now, expanded: expanded, customTheme: colors)
        XCTAssertFalse(result.1)
        XCTAssertEqual(result.2, colors.grayTextColor)
        return result.0
    }

    #if !os(macOS)
    func testAnOldPresenceFollowsTheRegion() throws {
        defer { SystemLanguage.refresh() }
        let seen = try noon(2026, 12, 5)
        for (region, date, clock) in [("ja-JP", "2026/12/05", "09:05"), ("en-US", "12/5/26", "9:05 AM"), ("de-DE", "5.12.26", "09:05")] {
            SystemLanguage.refresh(SystemLanguage(preferred: [region], formats: region))
            XCTAssertTrue(lastSeen(seen, relativeTo: try noon(2026, 12, 27)).hasSuffix(" " + date), region)
            XCTAssertEqual(DateUtils.clock(hours: 9, minutes: 5), clock, region)
            XCTAssertEqual(stringForUserPresence(day: .today, hours: 9, minutes: 5), TelegramUtils.L.peer.statusLastSeenAt(TelegramUtils.L.peer.statusToday, clock), region)
        }
    }
    #endif

    func testNewYearsDayShowsYesterdayAcrossLeapAndCommonYears() throws {
        let yesterday = stringForUserPresence(day: .yesterday, hours: 12, minutes: 0)
        for year in [2023, 2024] {
            let last = try noon(year, 12, 31)
            let now = try noon(year + 1, 1, 1)
            XCTAssertEqual(lastSeen(last, relativeTo: now), yesterday)
            XCTAssertEqual(lastSeen(last + 7200, relativeTo: now, offset: 7200, expanded: true), yesterday)
            XCTAssertNotEqual(lastSeen(try noon(year, 12, 30), relativeTo: now), yesterday)
            XCTAssertNotEqual(lastSeen(last, relativeTo: try noon(year + 1, 1, 2)), yesterday)
        }
    }

    func testOldPresenceCannotOverflowElapsedSecondsOrClockCorrection() throws {
        let now = try noon(2026, 1, 1)
        let earliest = lastSeen(.min, relativeTo: .min + 604800)
        XCTAssertEqual(lastSeen(.min, relativeTo: now), earliest)
        XCTAssertEqual(lastSeen(.min, relativeTo: now, offset: 3600), earliest)
    }

    func testClockCorrectionTruncatesBeforeCheckingOnlineAndLocalDay() throws {
        let now = try noon(2026, 4, 20)
        for offset: Int32 in [-120, 120] {
            let fractional = Double(offset) + (offset < 0 ? -0.75 : 0.75)
            let online = TelegramUserPresence(status: .present(until: now + offset + 1), lastActivity: 0)
            XCTAssertTrue(userPresenceText(online, timeDifference: fractional, relativeTo: now, customTheme: colors).1)
            XCTAssertEqual(lastSeen(now + offset, relativeTo: now, offset: fractional), lastSeen(now, relativeTo: now))
            XCTAssertEqual(lastSeen(now + offset - 3600, relativeTo: now, offset: fractional, expanded: true),
                           stringForUserPresence(day: .today, hours: 11, minutes: 0))
            let previous = try noon(2026, 4, 19)
            XCTAssertEqual(lastSeen(previous + offset, relativeTo: now, offset: fractional),
                           stringForUserPresence(day: .yesterday, hours: 12, minutes: 0))
        }
    }
}
