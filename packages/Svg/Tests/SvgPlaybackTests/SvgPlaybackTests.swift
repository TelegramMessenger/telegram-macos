import SvgPlayback
import XCTest

final class SvgPlaybackTests: XCTestCase {
    let header: [UInt8] = [1, 2, 0, 0, 3, 0, 0, 0]

    func floats(_ values: Float...) -> [UInt8] {
        values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } }
    }

    func testCanvas() {
        var state = SvgPlayback()
        for n in 0..<8 { XCTAssertFalse(SvgReadCanvas(header, n, &state)) }
        for i in [0, 4] {
            var bad = header
            bad.replaceSubrange(i..<i+4, with: [0, 0, 0, 0])
            XCTAssertFalse(SvgReadCanvas(bad, bad.count, &state))
            bad[i+3] = 128
            XCTAssertFalse(SvgReadCanvas(bad, bad.count, &state))
        }
        XCTAssertTrue(SvgReadCanvas(header, header.count, &state))
        XCTAssertEqual(state.width, 513)
        XCTAssertEqual(state.height, 3)
        XCTAssertEqual(state.offset, 8)
    }

    func testPlayback() {
        let commands: [[UInt8]] = [
            [1, 128], [2, 220] + floats(4, 1.5) + [2, 1], [3], [4] + floats(-1, 2),
            [5] + floats(3, -4), [6] + floats(1, 2, 3, 4, 5, 6), [7], [8], [9], [10]
        ]
        let bytes = header + commands.flatMap { $0 }
        var state = SvgPlayback(), cmd = SvgCommand()
        XCTAssertTrue(SvgReadCanvas(bytes, bytes.count, &state))
        for part in commands {
            let start = state.offset
            for end in start..<start+part.count {
                XCTAssertFalse(SvgReadCommand(bytes, end, &state, &cmd))
                XCTAssertEqual(state.offset, start)
            }
            XCTAssertTrue(SvgReadCommand(bytes, bytes.count, &state, &cmd))
            XCTAssertEqual(state.offset, start + part.count)
            XCTAssertEqual(Int(cmd.operation.rawValue), Int(part[0]))
            switch cmd.operation {
            case SvgFillStyle: XCTAssertEqual(cmd.opacity, 128)
            case SvgStrokeStyle:
                XCTAssertEqual([cmd.opacity, cmd.cap, cmd.join], [220, 2, 1])
                XCTAssertEqual([cmd.miterLimit, cmd.lineWidth], [4, 1.5])
            case SvgMove: XCTAssertEqual([cmd.x1, cmd.y1], [-1, 2])
            case SvgLine: XCTAssertEqual([cmd.x1, cmd.y1], [3, -4])
            case SvgCurve: XCTAssertEqual([cmd.x1, cmd.y1, cmd.x2, cmd.y2, cmd.x3, cmd.y3], [1, 2, 3, 4, 5, 6])
            default: break
            }
        }
        XCTAssertEqual(state.offset, bytes.count)
        XCTAssertFalse(SvgReadCommand(bytes, bytes.count, &state, &cmd))
    }

    func testInvalidOperandsDoNotPublishPartialCommands() {
        var state = SvgPlayback(), cmd = SvgCommand()
        XCTAssertTrue(SvgReadCanvas(header, header.count, &state))
        cmd.opacity = 42
        var invalid: [[UInt8]] = [[0], [11], [255], [2, 0] + floats(1, 2) + [3, 0], [2, 0] + floats(1, 2) + [0, 3]]
        for f: Float in [.infinity, -.infinity, .nan] {
            invalid.append([6] + floats(1, 2, 3, 4, 5, f))
            invalid.append([2, 1] + floats(f, 2) + [0, 1])
        }
        for part in invalid {
            let bytes = header + part
            XCTAssertFalse(SvgReadCommand(bytes, bytes.count, &state, &cmd))
            XCTAssertEqual(state.offset, 8)
            XCTAssertEqual(cmd.opacity, 42)
        }
    }
}
