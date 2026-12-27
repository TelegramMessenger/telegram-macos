import XCTest
import Postbox
import TelegramCore
import MessageTypes

final class FormattedDateEntitiesTests: XCTestCase {
    func testNoFormattedDateEntitiesReturnsInputUnchanged() {
        let text = "Hello bold world"
        let entities = [
            MessageTextEntity(range: 6..<10, type: .Bold),
            MessageTextEntity(range: 11..<16, type: .Italic),
        ]
        let resolved = resolveFormattedDateEntities(text, entities: entities)
        XCTAssertEqual(resolved.text, text)
        XCTAssertEqual(resolved.entities, entities)
    }

    func testMapsClampedOutOfBoundsFormattedDateRangesCorrectly() {
        let format: MessageTextEntityType.DateTimeFormat = .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false)
        let date: Int32 = 1_700_000_000
        let expectedDate = formatDateTimeEntity(format: format, date: date)
        let dateLen = expectedDate.utf16.count

        let entity = MessageTextEntity(range: 0..<1, type: .FormattedDate(format: format, date: date))
        XCTAssertEqual(resolveFormattedDateEntities("\u{1F4DE}!", entities: [entity]).text.utf16.count, dateLen + 2)

        let resolvedNegative = resolveFormattedDateEntities("ab!", entities: [
            MessageTextEntity(range: -3..<2, type: .FormattedDate(format: format, date: date)),
            MessageTextEntity(range: 2..<3, type: .Bold),
        ])
        XCTAssertEqual(resolvedNegative.text, expectedDate + "!")
        XCTAssertEqual(resolvedNegative.entities[1].range, dateLen..<(dateLen + 1))

        let resolvedOverflow = resolveFormattedDateEntities("Hi ab", entities: [
            MessageTextEntity(range: 0..<2, type: .Italic),
            MessageTextEntity(range: 3..<20, type: .FormattedDate(format: format, date: date)),
            MessageTextEntity(range: 2..<3, type: .Bold),
            MessageTextEntity(range: 3..<5, type: .Underline),
        ])
        XCTAssertEqual(resolvedOverflow.text, "Hi " + expectedDate)
        XCTAssertEqual(resolvedOverflow.entities[0].range, 0..<2)
        XCTAssertEqual(resolvedOverflow.entities[2].range, 2..<3)
        XCTAssertEqual(resolvedOverflow.entities[3].range, 3..<(3 + dateLen))
    }

    func testUnsortedMultipleDatesAndSurroundingEntitiesMapAccurately() {
        let format: MessageTextEntityType.DateTimeFormat = .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false)
        let dateA: Int32 = 1_600_000_000
        let dateB: Int32 = 1_700_000_000
        let strA = formatDateTimeEntity(format: format, date: dateA)
        let strB = formatDateTimeEntity(format: format, date: dateB)
        let lenA = strA.utf16.count
        let lenB = strB.utf16.count

        let text = "😀 [d1] mid [d2] end"
        let entities = [
            MessageTextEntity(range: 12..<16, type: .FormattedDate(format: format, date: dateB)),
            MessageTextEntity(range: 3..<7, type: .FormattedDate(format: format, date: dateA)),
            MessageTextEntity(range: 5..<9, type: .FormattedDate(format: format, date: dateB)),
            MessageTextEntity(range: 0..<2, type: .Bold),
            MessageTextEntity(range: 3..<7, type: .Italic),
            MessageTextEntity(range: 8..<11, type: .Underline),
            MessageTextEntity(range: 12..<16, type: .Strikethrough),
            MessageTextEntity(range: 17..<20, type: .Code),
            MessageTextEntity(range: 0..<20, type: .Spoiler),
        ]
        let resolved = resolveFormattedDateEntities(text, entities: entities)
        let expectedText = "😀 \(strA) mid \(strB) end"
        XCTAssertEqual(resolved.text, expectedText)

        let shiftA = lenA - 4
        let shiftB = shiftA + (lenB - 4)
        XCTAssertEqual(resolved.entities[0].range, (12 + shiftA)..<(16 + shiftB))
        XCTAssertEqual(resolved.entities[1].range, 3..<(3 + lenA))
        XCTAssertEqual(resolved.entities[3].range, 0..<2)
        XCTAssertEqual(resolved.entities[4].range, 3..<(3 + lenA))
        XCTAssertEqual(resolved.entities[5].range, (8 + shiftA)..<(11 + shiftA))
        XCTAssertEqual(resolved.entities[6].range, (12 + shiftA)..<(16 + shiftB))
        XCTAssertEqual(resolved.entities[7].range, (17 + shiftB)..<(20 + shiftB))
        XCTAssertEqual(resolved.entities[8].range, 0..<(20 + shiftB))
    }

    func testEmptyRangeFormattedDateCoversInsertedDateText() {
        let format: MessageTextEntityType.DateTimeFormat = .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false)
        let date: Int32 = 1_700_000_000
        let str = formatDateTimeEntity(format: format, date: date)
        let len = str.utf16.count
        let resolved = resolveFormattedDateEntities("Hello world", entities: [
            MessageTextEntity(range: 0..<5, type: .Bold),
            MessageTextEntity(range: 5..<5, type: .FormattedDate(format: format, date: date)),
            MessageTextEntity(range: 5..<11, type: .Italic),
        ])
        XCTAssertEqual(resolved.text, "Hello" + str + " world")
        XCTAssertEqual(resolved.entities[0].range, 0..<5)
        XCTAssertEqual(resolved.entities[1].range, 5..<(5 + len))
        XCTAssertEqual(resolved.entities[2].range, (5 + len)..<(11 + len))
    }
}
