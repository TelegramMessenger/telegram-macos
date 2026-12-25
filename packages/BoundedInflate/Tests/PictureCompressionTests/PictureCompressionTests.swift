import PictureCompression
import XCTest

final class PictureCompressionTests: XCTestCase {
    private func rows(_ source: [UInt8], width: Int, _ count: Int, _ layout: FaxReader.Layout, alignment: Int = 1) -> [UInt8] {
        var reader = FaxReader(source, in: 0 ..< source.count, width: width)
        return reader.rows(count, layout, alignment: alignment) { false }
    }

    func testFaxRowsAreRead() {
        XCTAssertEqual(rows([0x83, 0x83], width: 8, 2, .plain), [0x1f, 0x1f])
        XCTAssertEqual(rows([0x00, 0x18, 0x30, 0x01, 0x83], width: 8, 2, .lines(isCompared: false)), [0x1f, 0x1f])
        XCTAssertEqual(rows([0x26, 0xa2, 0xff, 0xe0, 0x02, 0x00, 0x20], width: 16, 4, .compared), [0xff, 0x00, 0xff, 0x00, 0xff, 0x00, 0xff, 0x00])
        XCTAssertEqual(rows([0x35, 0x80, 0x35, 0x80], width: 3, 2, .plain, alignment: 8), [0xe0, 0xe0])
    }

    func testDamagedFaxRowsStop() {
        XCTAssertEqual(rows([], width: 8, 3, .compared), [0])
        XCTAssertEqual(rows([0x83, 0x00, 0x00], width: 8, 3, .plain).first, 0x1f)
        for layout in [FaxReader.Layout.plain, .lines(isCompared: false), .lines(isCompared: true), .compared] {
            for value in 0 ... 255 { XCTAssertLessThanOrEqual(rows([UInt8](repeating: UInt8(value), count: 40), width: 100, 9, layout).count, 13 * 9) }
        }
        var reader = FaxReader([0x83], in: 0 ..< 1, width: 8)
        XCTAssertEqual(reader.rows(1, .plain) { true }, [])
    }

    private func packed(_ codes: [Int], isReversed: Bool = false, growsEarly: Bool = true) -> [UInt8] {
        var bits: [Int] = [], next = 257, width = 9
        for code in codes + [257] {
            for place in 0 ..< width { bits.append(code >> (isReversed ? place : width - 1 - place) & 1) }
            (next, width) = code == 256 ? (257, 9) : (next + 1, width)
            if next >= 1 << width - (growsEarly ? 1 : 0), width < 12 { width += 1 }
        }
        var bytes = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit == 1 { bytes[index / 8] |= isReversed ? 1 << UInt8(index % 8) : 128 >> UInt8(index % 8) }
        return bytes
    }

    func testWordsAreExpanded() {
        let source: [UInt8] = [0x80, 0x0b, 0x60, 0x50, 0x22, 0x0c, 0x0c, 0x85, 0x01]
        XCTAssertEqual(LZWReader.expand(source, in: 0 ..< 9, size: 100) { false }, [45, 45, 45, 45, 45, 65, 45, 45, 45, 66])
        XCTAssertEqual(LZWReader.expand(source, in: 0 ..< 9, size: 6) { false }, [45, 45, 45, 45, 45, 65])
        XCTAssertEqual(LZWReader.expand(source, in: 0 ..< 3, size: 100) { false }, [45])
        XCTAssertEqual(LZWReader.expand([0xff, 0xff], in: 0 ..< 2, size: 100) { false }, [])
    }

    func testCodesBecomeWider() {
        let values = (0 ..< 3000).map { $0 * 7 % 256 }
        for (isReversed, growsEarly) in [(false, true), (false, false), (true, false)] {
            let source = packed([256] + values, isReversed: isReversed, growsEarly: growsEarly)
            XCTAssertEqual(LZWReader.expand(source, in: 0 ..< source.count, size: 1 << 20, isReversed: isReversed, growsEarly: growsEarly) { false }, values.map { UInt8($0) })
        }
    }

    func testLongWordsStayWithinTheSize() {
        let source = packed([256, 7] + (258 ..< 4095))
        XCTAssertEqual(LZWReader.expand(source, in: 0 ..< source.count, size: 1 << 20) { false }, [UInt8](repeating: 7, count: 1 << 20))
        XCTAssertLessThan(LZWReader.expand(source, in: 0 ..< source.count, size: 1 << 20) { true }.count, 1 << 20 + 1)
    }
}
