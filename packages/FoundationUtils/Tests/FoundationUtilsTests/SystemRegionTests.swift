import PlatformServices
import XCTest
@testable import FoundationUtils

final class SystemRegionTests: XCTestCase {
    private func format(_ template: String) throws -> String {
        try XCTUnwrap(DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: SystemLanguage.formats))
    }

    func testTheClockFollowsTheSystemRegion() throws {
        let time = try format("jmm")
        XCTAssertEqual(DateUtils.uses12hFormat(), time.contains("a"), time)
    }

    func testTheDateOrderFollowsTheSystemRegion() throws {
        let date = try format("MdY")
        XCTAssertEqual(DateUtils.monthFirst(), date.contains("M\(DateUtils.dateSeparator())d"), date)
        XCTAssertTrue(date.contains(DateUtils.dateSeparator()), date)
    }

    #if !os(macOS)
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
