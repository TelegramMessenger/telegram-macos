import XCTest
@testable import NewsUI

final class NewsDropPlaybackTests: XCTestCase {
    let size = CGSize(width: 28, height: 28)

    func testVisibilityAndAppearanceChanges() {
        var drop = NewsDropPlayback<Int>()
        XCTAssertFalse(drop.update(visible: true))
        drop.configure(size: size, scale: 2, tint: 1)
        XCTAssertFalse(drop.update(visible: false))
        XCTAssertTrue(drop.update(visible: true))
        drop.configure(size: size, scale: 2, tint: 1)
        XCTAssertFalse(drop.update(visible: true))
        drop.configure(size: size, scale: 2, tint: 2)
        XCTAssertTrue(drop.update(visible: true))
        XCTAssertEqual(drop.current?.tint, 2)
        XCTAssertTrue(drop.update(visible: false))
        XCTAssertEqual(drop.current?.heldFrame, 0)
        XCTAssertFalse(drop.update(visible: false))
        XCTAssertTrue(drop.update(visible: true))
    }

    func testPausedDropKeepsItsFrameUntilPlaybackResumes() {
        var drop = NewsDropPlayback<Int>()
        drop.configure(size: size, scale: 2, tint: 1)
        XCTAssertFalse(drop.update(visible: false, frame: 179))
        XCTAssertTrue(drop.update(visible: true))
        XCTAssertTrue(drop.update(visible: false, frame: 31))
        XCTAssertEqual(drop.current?.heldFrame, 31)
        XCTAssertFalse(drop.update(visible: false, frame: 0))
        drop.configure(size: size, scale: 1, tint: 2)
        XCTAssertTrue(drop.update(visible: false))
        XCTAssertEqual(drop.current?.heldFrame, 31)
        XCTAssertEqual(drop.current?.tint, 2)
        XCTAssertTrue(drop.update(visible: true))
        XCTAssertNil(drop.current?.heldFrame)
        drop.reset()
        XCTAssertNil(drop.current)
        XCTAssertTrue(drop.update(visible: true))
    }

    func testInvalidDisplayMetricsStopPlayback() {
        var drop = NewsDropPlayback<Int>()
        drop.configure(size: size, scale: 1.5, tint: 0)
        XCTAssertTrue(drop.update(visible: true))
        XCTAssertEqual(drop.current?.scale, 1)
        drop.configure(size: .zero, scale: 2, tint: 0)
        XCTAssertTrue(drop.update(visible: true))
        for value in [CGFloat.nan, .infinity, .greatestFiniteMagnitude, -1, 0] {
            drop.configure(size: size, scale: value, tint: 0)
            XCTAssertFalse(drop.update(visible: true))
        }
    }
}
