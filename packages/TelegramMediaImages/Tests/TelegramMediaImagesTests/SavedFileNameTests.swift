import XCTest
import TelegramMediaResources
@testable import TelegramMediaImages

final class SavedFileNameTests: XCTestCase {
    func testSavedNamesKeepTheGregorianDateInEveryRegion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14, minute: 5, second: 33)))
        XCTAssertEqual(savedFileDate(date), "2026-12-23 14.05.33")
        XCTAssertEqual(fileNameDateFormatter("yyyy").locale.identifier, "en_US_POSIX")

    }
}
