import XCTest
@testable import ImageCanvasUI

final class EditedAvatarVideoRangeTests: XCTestCase {
    func testTrimAndThumbnailUseMillisecondTiming() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 0.25, rightTrim: 0.75, keyFrame: 1))
        XCTAssertEqual(range.start, 1)
        XCTAssertEqual(range.end, 3)
        XCTAssertEqual(range.thumbnailTime, 2.95)
        XCTAssertEqual(try XCTUnwrap(range.keyFrame), 1.95, accuracy: 1e-9)
    }

    func testTicksAndOptionalCoverReachSwiftUnchanged() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 1.0015 / 4, rightTrim: 2.0035 / 4, keyFrame: 1.0035 / 4))
        XCTAssertEqual(range.startTicks, 1001)
        XCTAssertEqual(range.endTicks, 2003)
        XCTAssertEqual(range.thumbnailTicks, 1003)
        XCTAssertNil(try XCTUnwrap(EditedAvatarVideoRange(duration: 4)).keyFrame)
    }

    func testInvalidOrSubMillisecondTrimIsRejected() {
        XCTAssertNil(EditedAvatarVideoRange(duration: 0.0001, leftTrim: 0, rightTrim: 1, keyFrame: nil))
        XCTAssertNil(EditedAvatarVideoRange(duration: .infinity, leftTrim: 0, rightTrim: 1, keyFrame: nil))
        XCTAssertNil(EditedAvatarVideoRange(duration: 1, leftTrim: 0, rightTrim: 1, keyFrame: .nan))
    }
}
