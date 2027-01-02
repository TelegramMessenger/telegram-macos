@testable import LoomAppsCore
import LoomApp
import XCTest

final class LoomAppWireTests: XCTestCase {
    func testBridgeRoundTripAndDecode() throws {
        let frame = LoomAppFrame(.hello, ["app": "chats-glance", "grants": ["chats.read"], "dark": true], blob: Data([1, 2, 3]))
        let bytes = try XCTUnwrap(LoomAppWire.encode(frame))
        let reader = LoomAppFrameReader()
        XCTAssertEqual(try reader.append(bytes.prefix(5)), [])
        XCTAssertEqual(try reader.append(bytes.dropFirst(5)), [frame])
        let headerLength = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        XCTAssertEqual(try LoomAppWire.decode(header: bytes.subdata(in: 8 ..< (8 + headerLength)), blob: bytes.subdata(in: (8 + headerLength) ..< bytes.count)), frame)
        XCTAssertTrue(LoomAppMessage.hello.fromTelegram)
        XCTAssertFalse(LoomAppMessage.subscribe.fromTelegram)
    }

    func testBridgeErrorsAndLimits() {
        let reader = LoomAppFrameReader()
        XCTAssertThrowsError(try reader.append(Data([0xff, 0xff, 0xff, 0x7f, 0, 0, 0, 0]))) { XCTAssertEqual($0 as? LoomAppWireError, .tooLarge) }
        XCTAssertThrowsError(try reader.append(Data([4, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9]))) { XCTAssertEqual($0 as? LoomAppWireError, .malformed) }
        XCTAssertNil(LoomAppWire.encode(LoomAppFrame(.document, blob: Data(count: LoomAppWire.maximumBlobBytes + 1))))
    }
}
