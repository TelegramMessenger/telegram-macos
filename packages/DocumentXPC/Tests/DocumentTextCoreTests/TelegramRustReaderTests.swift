import TelegramRust
import XCTest

final class TelegramRustReaderTests: XCTestCase {
    private func check<Value: Equatable>(_ bytes: [UInt8], _ value: Value, line: UInt = #line, _ read: (inout TelegramRustReader) -> Value?) {
        for length in 0 ... bytes.count {
            var reader = TelegramRustReader(Array(bytes.prefix(length)))
            XCTAssertEqual(read(&reader), length == bytes.count ? value : nil, "\(length) bytes", line: line)
            XCTAssertLessThanOrEqual(reader.offset, length, line: line)
        }
    }

    func testAnAnswerCutAtAnyByteIsRefused() {
        check([7], 7) { $0.u8() }
        check([1, 2, 0, 0], 513) { $0.count() }
        check([0, 0, 0, 0, 0, 0, 0xF8, 0x3F], 1.5) { $0.f64() }
        check([2, 0, 0, 0, 8, 9], [8, 9]) { $0.slice() }
        check([2, 0, 0, 0, 0x68, 0x69], "hi") { $0.string() }
        check([2, 0, 0, 0, 1, 2, 3, 4, 5, 6], 2) { $0.items(of: 3) }
    }

    func testACountLargerThanTheRestIsRefused() {
        for count in [[3, 0, 0, 0], [0xFF, 0xFF, 0xFF, 0x7F], [0xFF, 0xFF, 0xFF, 0xFF]] as [[UInt8]] {
            var items = TelegramRustReader(count + [1, 2, 3, 4, 5, 6, 7, 8]), text = TelegramRustReader(count + [0x68, 0x69])
            XCTAssertNil(items.items(of: 3))
            XCTAssertNil(text.string())
            XCTAssertEqual([items.offset, text.offset], [4, 4])
        }
    }
}
