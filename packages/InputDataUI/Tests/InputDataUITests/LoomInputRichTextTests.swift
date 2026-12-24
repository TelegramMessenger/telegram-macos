import LoomCore
import TelegramCore
import XCTest
@testable import InputDataUI

final class LoomInputRichTextTests: XCTestCase {
    func testDatesKeepTheirFormatInRecords() {
        let formats: [MessageTextEntityType.DateTimeFormat?] = [nil, .relative, .full(timeFormat: nil, dateFormat: .long, dayOfWeek: true)]
        for format in formats {
            let entities = [MessageTextEntity(range: 0 ..< 8, type: .FormattedDate(format: format, date: 1_700_000_000))]
            XCTAssertEqual(LoomInputRichText.messageEntities("tomorrow", LoomInputRichText.records(entities)), entities)
        }
        let record = Value.list([.record(["type": .string("date"), "offset": .int(0), "length": .int(8), "date": .int(1_700_000_000)])])
        XCTAssertEqual(LoomInputRichText.messageEntities("tomorrow", record).map(\.type), [.FormattedDate(format: .full(timeFormat: .short, dateFormat: .short, dayOfWeek: false), date: 1_700_000_000)])
    }
}
