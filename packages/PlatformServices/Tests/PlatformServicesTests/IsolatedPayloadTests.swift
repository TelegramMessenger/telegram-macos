import Foundation
import PlatformServices
import XCTest

final class IsolatedPayloadTests: XCTestCase {
    private struct Fields: Equatable {
        var number: Int32, flag: Bool, ratio: Double, bytes: Data, text: String, note: String?, list: [UInt16]
    }

    private func encode(_ fields: Fields) -> Data {
        var writer = IsolatedWriter()
        writer.put(fields.number)
        writer.put(fields.flag)
        writer.put(fields.ratio)
        writer.put(fields.bytes)
        writer.put(fields.text)
        writer.put(fields.note) { $0.put($1) }
        writer.put(fields.list) { $0.put($1) }
        return writer.data
    }

    private func decode(_ data: Data) -> Fields? {
        IsolatedReader.read(data) {
            Fields(number: try $0.integer(in: -5 ... 5), flag: try $0.bool(), ratio: try $0.double(), bytes: try $0.bytes(maximum: 4),
                   text: try $0.string(maximum: 8), note: try $0.optional { try $0.string(maximum: 8) }, list: try $0.array(maximum: 3) { try $0.integer() })
        }
    }

    private let sample = Fields(number: -5, flag: true, ratio: 0.25, bytes: Data([1, 2]), text: "é☕", note: nil, list: [1, 65535])

    func testValuesRoundTripFromASlice() {
        let data = encode(sample)
        XCTAssertEqual(decode(data), sample)
        XCTAssertEqual(decode((Data([9, 9]) + data).dropFirst(2)), sample)
        XCTAssertEqual(data.prefix(4), Data([0xff, 0xff, 0xff, 0xfb]))
    }

    func testTextKeepsAByteOrderMarkAtItsStart() {
        for text in ["\u{feff}", "\u{feff}é", "\u{feff}\u{feff}a", "a\u{feff}"] {
            var writer = IsolatedWriter()
            writer.put(text)
            XCTAssertEqual(IsolatedReader.read(writer.data) { Array(try $0.string(maximum: 8).utf8) }, Array(text.utf8))
        }
    }

    func testShortLongAndUnboundedInputIsRefused() {
        let data = encode(sample)
        for length in 0 ..< data.count { XCTAssertNil(decode(data.prefix(length))) }
        XCTAssertNil(decode(data + Data([0])))
        var changed = [Fields](repeating: sample, count: 5)
        changed[0].number = 6
        changed[1].ratio = .nan
        changed[2].bytes = Data(count: 5)
        changed[3].text = "123456789"
        changed[4].list = [1, 2, 3, 4]
        for fields in changed { XCTAssertNil(decode(encode(fields))) }
        var flag = data
        flag[4] = 2
        XCTAssertNil(decode(flag))
        XCTAssertNil(IsolatedReader.read(Data([0xff, 0xff, 0xff, 0xff])) { try $0.array(maximum: .max) { try $0.bool() } })
        XCTAssertNil(IsolatedReader.read(Data([0, 0, 0, 1, 0xff])) { try $0.string(maximum: 8) })
    }
}
