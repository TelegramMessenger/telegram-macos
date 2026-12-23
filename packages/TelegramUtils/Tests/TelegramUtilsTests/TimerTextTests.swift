import Localization
import TelegramCore
import TelegramUtils
import XCTest

final class TimerTextTests: XCTestCase {
    private func install(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(languageCode: "en", localizedName: "English", localization: .init(version: 1, entries: entries), customPluralizationCode: nil), secondaryComponent: nil))
    }

    func testRemainingWeeksRoundUpEvenOneSecondPastBoundary() {
        defer { install([]) }
        install([
            .pluralizedString(key: "Timer.Days", zero: nil, one: "%d day", two: nil, few: nil, many: nil, other: "%d days"),
            .pluralizedString(key: "Timer.Weeks", zero: nil, one: "%d week", two: nil, few: nil, many: nil, other: "%d weeks")
        ])
        for days in 2...6 {
            XCTAssertEqual(smartTimeleftText(days * 86400), "\(days) days")
            XCTAssertEqual(smartTimeleftText(days * 86400 + 1), "\(days + 1) days")
        }
        for weeks in [2, 28, 30, 52, 100] {
            let seconds = weeks * 604800
            XCTAssertEqual(smartTimeleftText(seconds - 1), "\(weeks) weeks")
            XCTAssertEqual(smartTimeleftText(seconds), "\(weeks) weeks")
            XCTAssertEqual(smartTimeleftText(seconds + 1), "\(weeks + 1) weeks")
        }
    }

    func testTimeLeftStopsAtZeroAndKeepsHoursThroughOneDay() {
        for seconds in [Int.min, -86401, -3600, -60, -1, 0] {
            XCTAssertEqual(smartTimeleftText(seconds), "00:00:00")
        }
        for (seconds, expected) in [(1, "00:00:01"), (59, "00:00:59"), (60, "00:01:00"), (3599, "00:59:59"),
                                    (3600, "01:00:00"), (3661, "01:01:01"), (86399, "23:59:59"), (86400, "24:00:00")] {
            XCTAssertEqual(smartTimeleftText(seconds), expected)
        }
        for seconds in [86401, 604800, 604801, 2678400] {
            XCTAssertEqual(smartTimeleftText(seconds), autoremoveLocalized(seconds, roundToCeil: true))
        }
    }

    func testPaddedClockAndOptionalMinusSign() {
        let cases = [
            (0, "00:00"), (1, "00:01"), (9, "00:09"), (10, "00:10"),
            (59, "00:59"), (60, "01:00"), (605, "10:05"), (3599, "59:59"),
            (3600, "01:00:00"), (3661, "01:01:01"), (35999, "09:59:59"),
            (36000, "10:00:00"), (86399, "23:59:59")
        ]
        for (seconds, clock) in cases {
            XCTAssertEqual(timerText(seconds), clock)
            XCTAssertEqual(timerText(-seconds, addminus: false), clock)
            XCTAssertEqual(timerText(-seconds), seconds == 0 ? clock : "-" + clock)
        }
    }

    func testWholeDaysUseLocalizedIntervals() {
        for seconds in [86400, 90061, 604800, 2678400, 31536000, Int.max] {
            let interval = timeIntervalString(seconds)
            XCTAssertEqual(timerText(seconds), interval)
            XCTAssertEqual(timerText(-seconds), "-" + interval)
            XCTAssertEqual(timerText(-seconds, addminus: false), interval)
        }
    }

    func testMinimumDurationUsesTheSameWholeYearCountAsMaximum() {
        let interval = timeIntervalString(Int.max)
        XCTAssertEqual(timerText(Int.min), "-" + interval)
        XCTAssertEqual(timerText(Int.min, addminus: false), interval)
    }

    func testAutoRemoveShowsWholeYearsFromAYear() {
        defer { install([]) }
        install(["Weeks", "Months", "Years"].map { unit in
            .pluralizedString(key: "Timer." + unit, zero: nil, one: "%d " + unit, two: nil, few: nil, many: nil, other: "%d " + unit)
        })
        for (days, expected) in [(31, "1 Months"), (91, "3 Months"), (182, "6 Months"), (365, "1 Years"), (730, "2 Years")] {
            XCTAssertEqual(autoremoveLocalized(days * 86400), expected, "\(days) days")
        }
        XCTAssertEqual(autoremoveLocalized(365 * 86400, roundToCeil: true), "53 Weeks")
    }

    func testAutoRemoveUsesFourWeekMonthsAndRetainsNegativeSeconds() {
        defer { install([]) }
        install(["Seconds", "Minutes", "Hours", "Days", "Weeks", "Months"].map { unit in
            .pluralizedString(key: "Timer." + unit, zero: nil, one: "%d " + unit, two: nil, few: nil, many: nil, other: "%d " + unit)
        })
        for (seconds, expected) in [(-1, "-1 Seconds"), (59, "59 Seconds"), (60, "1 Minutes"),
                                    (3599, "59 Minutes"), (3600, "1 Hours"), (86399, "23 Hours"),
                                    (86400, "1 Days"), (604799, "6 Days"), (604800, "1 Weeks"),
                                    (2_419_199, "3 Weeks"), (2_419_200, "1 Months"), (9_676_800, "4 Months")] {
            XCTAssertEqual(autoremoveLocalized(seconds), expected)
        }
    }
}
