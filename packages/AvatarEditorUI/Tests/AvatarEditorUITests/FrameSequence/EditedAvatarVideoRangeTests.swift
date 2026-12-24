import XCTest
@testable import AvatarEditorUI

final class EditedAvatarVideoRangeTests: XCTestCase {
    func testTrimAndThumbnailUseMillisecondTiming() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 0.25, rightTrim: 0.75, keyFrame: 1))
        XCTAssertEqual(range.start, 1)
        XCTAssertEqual(range.end, 3)
        XCTAssertEqual(range.thumbnailTime, 2.95)
        XCTAssertEqual(try XCTUnwrap(range.keyFrame), 1.95, accuracy: 1e-9)
    }

    func testFractionalMillisecondTrimMatchesNativeTruncation() throws {
        let duration = 97.0 * 1001 / 30000
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: duration, leftTrim: 0.0685 / duration, rightTrim: 0.9545 / duration, keyFrame: 0.1335 / duration))
        XCTAssertEqual(range.start, 0.068)
        XCTAssertEqual(range.end, 0.954)
        XCTAssertEqual(range.thumbnailTime, 0.133)
        XCTAssertEqual(try XCTUnwrap(range.keyFrame), 0.065, accuracy: 1e-12)
    }

    func testFractionalDurationTrimMatchesNativeTruncation() throws {
        let duration = 97.0 * 1001 / 30000
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: duration, leftTrim: 0.0685, rightTrim: 0.9545, keyFrame: 0.1335))
        XCTAssertEqual(range.startTicks, 221)
        XCTAssertEqual(range.endTicks, 3089)
        XCTAssertEqual(range.thumbnailTicks, 432)
        XCTAssertEqual(try XCTUnwrap(range.keyFrame), 0.211, accuracy: 1e-12)
    }

    func testMillisecondTicksSurviveDoubleRoundTrip() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 1.0015 / 4, rightTrim: 2.0035 / 4, keyFrame: 1.0035 / 4))
        XCTAssertEqual(range.startTicks, 1001)
        XCTAssertEqual(range.endTicks, 2003)
        XCTAssertEqual(range.thumbnailTicks, 1003)
    }

    func testCoverCannotFallBeforeTrimStartAfterTickConversion() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 1.0015 / 4, rightTrim: 0.75, keyFrame: 0))
        XCTAssertEqual(range.startTicks, 1001)
        XCTAssertEqual(range.thumbnailTicks, range.startTicks)
        XCTAssertEqual(range.keyFrame, 0)
    }

    func testShortTrimUsesItsFirstTickEvenForALateCover() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 1.0015 / 4, rightTrim: 1.0255 / 4, keyFrame: 1))
        XCTAssertEqual(range.startTicks, 1001)
        XCTAssertEqual(range.endTicks, 1025)
        XCTAssertEqual(range.thumbnailTicks, range.startTicks)
        XCTAssertEqual(range.keyFrame, 0)
    }

    func testCoverAtTheEndKeepsExactlyFiftyMillisecondsOfPadding() throws {
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: 4, leftTrim: 0.05, rightTrim: 1.0515 / 4, keyFrame: .greatestFiniteMagnitude))
        XCTAssertEqual(range.endTicks, 1051)
        XCTAssertEqual(range.thumbnailTicks, 1001)
        XCTAssertEqual(range.keyFrame, 0.801)
    }

    func testInvalidOrSubMillisecondTrimIsRejected() {
        XCTAssertNil(EditedAvatarVideoRange(duration: 0.0001, leftTrim: 0, rightTrim: 1, keyFrame: nil))
        XCTAssertNil(EditedAvatarVideoRange(duration: .infinity, leftTrim: 0, rightTrim: 1, keyFrame: nil))
        XCTAssertNil(EditedAvatarVideoRange(duration: 1, leftTrim: 0, rightTrim: 1, keyFrame: .nan))
    }
}
