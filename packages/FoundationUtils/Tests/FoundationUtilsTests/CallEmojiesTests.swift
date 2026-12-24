import Foundation
import FoundationUtils
import XCTest

final class CallEmojiesTests: XCTestCase {
    func testKeysGiveTheOldEmoji() {
        XCTAssertEqual(callEmojies(Data(0 ..< 32)), "💍☔️📅🍞")
        XCTAssertEqual(callEmojies(Data(repeating: 255, count: 32)), "💍💍💍💍")
        XCTAssertEqual(callEmojies(Data((0 ..< 32).map { UInt8(($0 * 37 + 11) % 256) })), "🍫🍡☎️🐍")
        XCTAssertEqual(callEmojies(Data((0 ..< 40).map { UInt8($0) })[8...]), callEmojies(Data(8 ..< 40)))
        XCTAssertEqual([0, 31, 33].map { callEmojies(Data(count: $0)) }, ["", "", ""])
    }

    func testTheTableIsTheOldOne() {
        let table = (0 ..< 333).map { index in String(callEmojies(Data(count: 6) + [UInt8(index >> 8), UInt8(index & 255)] + Data(count: 24)).dropLast(3)) }
        let digest = table.joined(separator: "|").utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }
        XCTAssertEqual(digest, 7983521028751040798)
        XCTAssertEqual(Set(table).count, 333)
    }
}
