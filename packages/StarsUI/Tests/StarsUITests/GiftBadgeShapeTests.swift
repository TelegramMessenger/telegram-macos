import XCTest
import LoomCore
@testable import LoomUI
@testable import StarsUI

final class GiftBadgeShapeTests: XCTestCase {
    func testBadgeShapeBoxAndPathData() throws {
        let value = PreviewStarGiftLoomLibrary.badgeShape(width: 59, tail: 0.42)
        guard case let .record(record) = value else { return XCTFail("expected a record") }
        XCTAssertEqual(try XCTUnwrap(record["x"]?.asDouble), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(record["y"]?.asDouble), -9, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(record["width"]?.asDouble), 59, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(record["height"]?.asDouble), 41, accuracy: 0.001)
        let data = try XCTUnwrap(record["d"]?.asString)
        let path = try XCTUnwrap(LoomEffects.path(data))
        XCTAssertEqual(path.boundingBoxOfPath.width, 59, accuracy: 0.01)
        XCTAssertEqual(path.boundingBoxOfPath.height, 41, accuracy: 0.01)
    }
}
