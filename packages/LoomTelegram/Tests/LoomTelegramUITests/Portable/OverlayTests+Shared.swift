import XCTest
@testable import LoomCore
@testable import LoomUI

final class OverlayTests: WindowTestCase {
    let row = "ZStack(alignment: .topLeading) { Text(\"English\") Overlay(hover: \"track\", highlight: \"surface\", enabled: on).onTap { taps += 1 }.onHover { inside = hovering; changes += 1 } }.frame(width: 200, height: 40)"

    func testDocumentsWithoutOnHoverDoNotLookForIt() throws {
        let view = try makeButtonTestView("VStack { ZStack { Text(\"English\") Overlay(highlight: \"surface\").onTap { emit(\"tap\") } }.frame(width: 200, height: 40) }")
        XCTAssertFalse(view.runtime.hoverHandlers)
    }
}
