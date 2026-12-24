import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFeedbackTests: XCTestCase {
    func testCursorResourceMappingCoversAllShapes() {
        XCTAssertEqual(WindowsCursorResource(.arrow), .arrow)
        XCTAssertEqual(WindowsCursorResource(.contextualMenu), .arrow)
        XCTAssertEqual(WindowsCursorResource(.iBeam), .iBeam)
        XCTAssertEqual(WindowsCursorResource(.crosshair), .crosshair)
        XCTAssertEqual(WindowsCursorResource(.pointingHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.openHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.closedHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.dragCopy), .hand)
        XCTAssertEqual(WindowsCursorResource(.resizeLeftRight), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.resizeUpDown), .sizeNS)
        XCTAssertEqual(WindowsCursorResource(.operationNotAllowed), .no)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.topLeft)), .sizeNWSE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottomRight)), .sizeNWSE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.topRight)), .sizeNESW)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottomLeft)), .sizeNESW)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.left)), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.right)), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.top)), .sizeNS)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottom)), .sizeNS)
    }
}
