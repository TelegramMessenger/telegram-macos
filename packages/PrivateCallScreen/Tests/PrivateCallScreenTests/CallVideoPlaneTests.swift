import XCTest
@testable import CallVideoLayer

final class CallVideoPlaneTests: XCTestCase {
    func testPaddedOddFrame() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 5, height: 3))
        XCTAssertEqual(layout.chroma, .init(width: 3, height: 2))
        XCTAssertTrue(layout.luma.covers(count: 21, stride: 8))
        XCTAssertFalse(layout.luma.covers(count: 20, stride: 8))
        XCTAssertTrue(layout.chroma.covers(count: 7, stride: 4))
        XCTAssertFalse(layout.chroma.covers(count: 6, stride: 4))
        XCTAssertFalse(layout.chroma.covers(count: 7, stride: 2))
        XCTAssertTrue(layout.acceptsNV12(strideY: 5, strideUV: 6))
        XCTAssertFalse(layout.acceptsNV12(strideY: 5, strideUV: 5))
    }

    func testSingleRowStrideMustFitConverter() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 1, height: 1))
        XCTAssertTrue(layout.luma.covers(count: 1, stride: 1))
        XCTAssertFalse(layout.luma.covers(count: 1, stride: Int.max))
        XCTAssertFalse(layout.chroma.covers(count: 1, stride: Int.max))
        XCTAssertFalse(layout.acceptsNV12(strideY: Int.max, strideUV: 2))
        XCTAssertFalse(layout.acceptsNV12(strideY: 1, strideUV: Int.max))
    }

    func testInvalidDimensions() {
        XCTAssertNil(CallVideoFrame.I420Layout(width: 0, height: 1))
        XCTAssertNil(CallVideoFrame.I420Layout(width: 1, height: -1))
        XCTAssertNil(CallVideoFrame.I420Layout(width: Int.max, height: 1))
        XCTAssertNil(CallVideoFrame.I420Layout(width: 1, height: Int.max))
        XCTAssertNil(CallVideoFrame.I420Layout(width: Int(Int32.max), height: 1))
    }
}
