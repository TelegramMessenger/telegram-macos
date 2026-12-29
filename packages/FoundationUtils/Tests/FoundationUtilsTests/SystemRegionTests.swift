import PlatformServices
import XCTest
@testable import FoundationUtils

final class SystemRegionTests: XCTestCase {
    private let shortDates = [("ja-JP", "2026/12/05"), ("zh-Hans-CN", "2026/12/05"), ("ko-KR", "2026.12.05."), ("hu-HU", "2026.12.05."), ("sv-SE", "2026-12-05"), ("en-CA", "2026-12-05"),
                              ("en-US", "12/5/26"), ("de-DE", "5.12.26"), ("ru-RU", "5.12.26"), ("en-GB", "5/12/26")]

    private func format(_ template: String) throws -> String {
        try XCTUnwrap(DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: SystemLanguage.formats))
    }

    func testTheClockFollowsTheSystemRegion() throws {
        let time = try format("jmm")
        XCTAssertEqual(DateUtils.uses12hFormat(), time.contains { "aB".contains($0) }, time)
    }

    func testPartsOfTheDayInsteadOfAMAndPMAreA12HourClock() {
        XCTAssertEqual(["zh-Hant-TW", "zh-Hans-SG", "en-US", "zh-Hans-CN", "fr-CA", "de-DE"].map { DateUtils.uses12hFormat(in: Locale(identifier: $0)) }, [true, true, true, false, false, false])
    }

    func testTheDateOrderFollowsTheSystemRegion() throws {
        let date = try format("yMd"), order = date.filter("yMd".contains)
        XCTAssertEqual([DateUtils.shortDate.yearFirst, DateUtils.shortDate.monthFirst], [order.hasPrefix("y"), order.contains("Md")], date)
    }

    func testTheDateOrderFollowsTheRegion() {
        var date = tm()
        (date.tm_year, date.tm_mon, date.tm_mday) = (126, 11, 5)
        for (region, expected) in shortDates { XCTAssertEqual(DateUtils.day(date, DateUtils.Format(locale: Locale(identifier: region)).shortDate), expected, region) }
        date.tm_year = 70
        XCTAssertEqual(DateUtils.day(date, DateUtils.Format(locale: Locale(identifier: "de-DE")).shortDate), "5.12.70")
    }

    #if !os(macOS)
    func testTheFormatsFollowAChangeOfTheSystem() {
        defer { SystemLanguage.refresh() }
        for (region, hours, uses12h, monthFirst, separator, firstWeekday) in [("en-US", "h12", true, true, "/", 1), ("en-US", "h23", false, true, "/", 1), ("de-DE", "h23", false, false, ".", 2), ("ar-EG", "h12", true, false, "/", 7)] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region, hours: hours))
            XCTAssertEqual([DateUtils.uses12hFormat(), DateUtils.shortDate.monthFirst], [uses12h, monthFirst])
            XCTAssertEqual(DateUtils.shortDate.separator, separator)
            XCTAssertEqual(DateUtils.firstWeekday, firstWeekday, region)
        }
    }

    func testAShortDateFollowsTheOrderOfTheRegion() {
        defer { SystemLanguage.refresh() }
        var noon = tm()
        (noon.tm_year, noon.tm_mon, noon.tm_mday, noon.tm_hour, noon.tm_isdst) = (126, 11, 5, 12, -1)
        let date = Int32(mktime(&noon)), now = time_t(date) + 22 * 86_400
        for (region, expected) in shortDates {
            SystemLanguage.refresh(SystemLanguage(preferred: [region], formats: region))
            XCTAssertEqual([DateUtils.string(forMessageListDate: date, now: now), DateUtils.string(forLastSeen: date, now: now), DateUtils.string(forRelativeLastSeen: date, now: now)], [expected, expected, expected], region)
        }
    }

    func testTheChosenClockCountsInEveryLanguage() {
        for (language, region) in [("en-US", "en-US"), ("en-US", "de-DE"), ("de-DE", "de-DE"), ("fr-FR", "fr-FR"), ("ru-RU", "ru-RU"), ("sv-SE", "sv-SE"), ("ja-JP", "ja-JP")] {
            for (hours, expected) in [("h12", true), ("h23", false)] {
                let locale = SystemLanguage(preferred: [language], formats: region, hours: hours).locale
                XCTAssertEqual(DateUtils.Format(locale: locale).uses12hFormat, expected, locale.identifier)
            }
        }
    }
    #endif
}
