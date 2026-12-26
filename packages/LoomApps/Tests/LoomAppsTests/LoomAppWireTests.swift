@testable import LoomAppsCore
import LoomCore
import XCTest

final class LoomAppWireTests: XCTestCase {
    func testRoundTripAcrossArbitraryChunks() throws {
        let frames = [
            LoomAppFrame(.hello, ["app": "chats-glance", "grants": ["chats.read"], "dark": true], blob: Data([1, 2, 3])),
            LoomAppFrame(.emit, ["sub": 4, "value": .record(["items": .list([.record(["peerId": "peer:2:42", "unreadCount": 4])])])]),
            LoomAppFrame(.quit),
        ]
        let bytes = try frames.reduce(Data()) { $0 + (try XCTUnwrap(LoomAppWire.encode($1))) }
        for chunk in [1, 3, 7, 64, bytes.count] {
            var reader = LoomAppFrameReader()
            var decoded: [LoomAppFrame] = []
            var offset = 0
            while offset < bytes.count {
                let end = min(bytes.count, offset + chunk)
                decoded += try reader.append(bytes.subdata(in: offset..<end))
                offset = end
            }
            XCTAssertEqual(decoded, frames, "chunk \(chunk)")
        }
    }

    func testRejectsOversizedAndMalformedFrames() {
        var reader = LoomAppFrameReader()
        XCTAssertThrowsError(try reader.append(Data([0xff, 0xff, 0xff, 0x7f, 0, 0, 0, 0]))) { XCTAssertEqual($0 as? LoomAppWireError, .tooLarge) }
        var empty = LoomAppFrameReader()
        XCTAssertThrowsError(try empty.append(Data([0, 0, 0, 0, 0, 0, 0, 0])))
        var garbage = LoomAppFrameReader()
        XCTAssertThrowsError(try garbage.append(Data([4, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9]))) { XCTAssertEqual($0 as? LoomAppWireError, .malformed) }
        XCTAssertNil(LoomAppWire.encode(LoomAppFrame(.document, blob: Data(count: LoomAppWire.maximumBlobBytes + 1))))
        let fields = Dictionary(uniqueKeysWithValues: (0...LoomAppWire.maximumFieldCount).map { ("k\($0)", Value.int($0)) })
        XCTAssertNil(LoomAppWire.encode(LoomAppFrame(.log, fields)))
    }

    func testReaderClearsBufferAfterMalformedFrameAndKeepsTrailingPartialFrame() throws {
        var reader = LoomAppFrameReader()
        let first = LoomAppFrame(.hello, ["app": "a"], blob: Data([7, 8])), second = LoomAppFrame(.quit)
        let combined = try XCTUnwrap(LoomAppWire.encode(first)) + XCTUnwrap(LoomAppWire.encode(second))
        XCTAssertThrowsError(try reader.append(Data([4, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9]) + combined)) {
            XCTAssertEqual($0 as? LoomAppWireError, .malformed)
        }
        XCTAssertEqual(try reader.append(combined.dropLast(2)), [first])
        XCTAssertEqual(try reader.append(combined.suffix(2)), [second])
    }

    func testDirectionOfMessages() {
        XCTAssertTrue(LoomAppMessage.hello.fromTelegram)
        XCTAssertTrue(LoomAppMessage.reply.fromTelegram)
        XCTAssertFalse(LoomAppMessage.subscribe.fromTelegram)
        XCTAssertFalse(LoomAppMessage.call.fromTelegram)
    }
}
