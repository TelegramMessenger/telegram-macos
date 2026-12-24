import SvgPlayback
import XCTest

final class SvgPlaybackTests: XCTestCase {
    let header = Data([1, 2, 0, 0, 3, 0, 0, 0])

    func floats(_ values: Float...) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } })
    }

    func testCanvas() throws {
        for n in 0..<8 { XCTAssertNil(SvgPlayback(header.prefix(n))) }
        for i in [0, 4] {
            var bad = header
            bad.replaceSubrange(i..<i+4, with: [0, 0, 0, 0])
            XCTAssertNil(SvgPlayback(bad))
            bad[i+3] = 128
            XCTAssertNil(SvgPlayback(bad))
        }
        let state = try XCTUnwrap(SvgPlayback(header))
        XCTAssertEqual(state.width, 513)
        XCTAssertEqual(state.height, 3)
        XCTAssertTrue(state.isAtEnd)
        XCTAssertFalse(SvgPlayback.validate(header) { _, _ in false })
    }

    func testPlayback() throws {
        let commands: [(Data, SvgPlayback.Command)] = [
            (Data([1, 128]), .fillStyle(128)),
            (Data([2, 220]) + floats(4, 1.5) + [2, 1], .strokeStyle(opacity: 220, miterLimit: 4, width: 1.5, cap: 2, join: 1)),
            (Data([3]), .beginPath), (Data([4]) + floats(-1, 2), .move(-1, 2)),
            (Data([5]) + floats(3, -4), .line(3, -4)), (Data([6]) + floats(1, 2, 3, 4, 5, 6), .curve(1, 2, 3, 4, 5, 6)),
            (Data([7]), .close), (Data([8]), .evenOddFill), (Data([9]), .fill), (Data([10]), .stroke)
        ]
        let data = header + commands.reduce(into: Data()) { $0.append($1.0) }
        var state = try XCTUnwrap(SvgPlayback(data))
        for (part, expected) in commands {
            for length in 0..<part.count {
                var truncated = try XCTUnwrap(SvgPlayback(header + part.prefix(length)))
                XCTAssertNil(truncated.next())
                XCTAssertEqual(truncated.offset, 8)
            }
            let start = state.offset
            XCTAssertEqual(state.next(), expected)
            XCTAssertEqual(state.offset, start + part.count)
        }
        XCTAssertTrue(state.isAtEnd)
        XCTAssertNil(state.next())
        XCTAssertTrue(SvgPlayback.validate(data) { $0 == 513 && $1 == 3 })
    }

    func testInvalidOperandsDoNotAdvance() throws {
        var invalid = [Data([0]), Data([11]), Data([255]), Data([2, 0]) + floats(1, 2) + [3, 0], Data([2, 0]) + floats(1, 2) + [0, 3]]
        for f: Float in [.infinity, -.infinity, .nan] {
            invalid.append(Data([6]) + floats(1, 2, 3, 4, 5, f))
            invalid.append(Data([2, 1]) + floats(f, 2) + [0, 1])
        }
        for part in invalid {
            var state = try XCTUnwrap(SvgPlayback(header + part))
            XCTAssertNil(state.next())
            XCTAssertEqual(state.offset, 8)
            XCTAssertFalse(SvgPlayback.validate(header + part) { _, _ in true })
        }
    }

    func testHelperLimitsDoNotRestrictPlayback() throws {
        let edge = header + [4] + floats(-1_000_000, 1_000_000)
        XCTAssertTrue(SvgPlayback.validate(edge) { _, _ in true })
        for value in [Float(1_000_000).nextUp, Float(-1_000_000).nextDown, Float.greatestFiniteMagnitude] {
            let bytes = edge + [5] + floats(value, 0)
            var reader = try XCTUnwrap(SvgPlayback(bytes))
            XCTAssertEqual(reader.next(), .move(-1_000_000, 1_000_000))
            XCTAssertEqual(reader.next(), .line(value, 0))
            XCTAssertFalse(SvgPlayback.validate(bytes) { _, _ in true })
        }
    }
}
