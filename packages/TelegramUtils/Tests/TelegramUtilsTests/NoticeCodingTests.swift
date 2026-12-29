import Foundation
import TelegramCore
@testable import TelegramUtils
import XCTest

final class NoticeCodingTests: XCTestCase {
    func testExistingNoticeKeysRoundTrip() throws {
        let counter = Data("{\"v\":17}".utf8)
        let messages = Data("{\"v\":[\"281474976710657_42\"]}".utf8)
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let count = try decoder.decode(ApplicationSpecificCounterNotice.self, from: counter)
        let played = try decoder.decode(ApplicationSpecificMessageIdSetNotice.self, from: messages)
        XCTAssertEqual(count.value, 17)
        XCTAssertEqual(played.values, ["281474976710657_42"])
        XCTAssertEqual(try encoder.encode(count), counter)
        XCTAssertEqual(try encoder.encode(played), messages)
        XCTAssertEqual(EngineCodableEntry(count)?.get(ApplicationSpecificCounterNotice.self)?.value, 17)
        XCTAssertEqual(EngineCodableEntry(played)?.get(ApplicationSpecificMessageIdSetNotice.self)?.values, played.values)
    }
}
