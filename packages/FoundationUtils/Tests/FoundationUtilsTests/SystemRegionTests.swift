import PlatformServices
import XCTest
@testable import FoundationUtils

final class SystemRegionTests: XCTestCase {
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
        let date = try format("MdY")
        XCTAssertEqual(DateUtils.monthFirst(), date.contains("M\(DateUtils.dateSeparator())d"), date)
        XCTAssertTrue(date.contains(DateUtils.dateSeparator()), date)
    }

    #if !os(macOS)
    func testTheFormatsFollowAChangeOfTheSystem() {
        defer { SystemLanguage.refresh() }
        for (region, hours, uses12h, monthFirst, separator) in [("en-US", "h12", true, true, "/"), ("en-US", "h23", false, true, "/"), ("de-DE", "h23", false, false, ".")] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region, hours: hours))
            XCTAssertEqual([DateUtils.uses12hFormat(), DateUtils.monthFirst()], [uses12h, monthFirst])
            XCTAssertEqual(DateUtils.dateSeparator(), separator)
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
