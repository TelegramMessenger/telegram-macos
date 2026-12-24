import Foundation
@testable import TelegramCallsCore
import XCTest

final class CallKeyEmojiTests: XCTestCase {
    func testKeysGiveTheEmojiOfTheOtherApps() {
        XCTAssertEqual(callKeyEmoji(Data(count: 32)), ["😉", "😉", "😉", "😉"])
        XCTAssertEqual(callKeyEmoji(Data(repeating: 255, count: 32)), ["💍", "💍", "💍", "💍"])
        XCTAssertEqual(callKeyEmoji(Data((0 ..< 32).map { UInt8($0) })), ["💍", "☔️", "📅", "🍞"])
        XCTAssertEqual(callKeyEmoji(Data(count: 31)), [])
    }
    func testTheTableKeepsTheOrderPeopleCompare() {
        let table = (0 ..< 333).map { callKeyEmoji(Data(count: 6) + [UInt8($0 >> 8), UInt8($0 & 255)] + Data(count: 24)).first ?? "" }
        XCTAssertEqual(table.joined(separator: "|").utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }, 7983521028751040798)
        XCTAssertEqual(Set(table).count, 333)
        XCTAssertEqual(callKeyEmoji(Data(count: 6) + [1, 77] + Data(count: 24)).first, table[0])
    }
}
