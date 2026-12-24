import XCTest
@testable import LocalAnimations

final class MenuIconFramesTests: XCTestCase {
    func testPaddedBGRAMaskRoundTrip() throws {
        let bytes: [UInt8] = [200, 100, 50, 255, 0, 0, 0, 0, 100, 50, 25, 128, 0, 0, 0, 0]
        let (plane, frame) = try XCTUnwrap(MenuIconFrame<Void>.capture(Data(bytes), width: 1, height: 2, bytesPerRow: 8, space: ()))
        guard case .mask = frame.pixels else { return XCTFail("Expected a shared alpha mask") }
        XCTAssertEqual(plane, [255, 128])
        XCTAssertEqual(frame.bytes(plane: plane), bytes)
        XCTAssertEqual(frame.layout.template.bytes(plane: plane), [0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0])
    }
}
