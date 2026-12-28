import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

final class OverlayTests: WindowTestCase {
    let row = "ZStack(alignment: .topLeading) { Text(\"English\") Overlay(hover: \"track\", highlight: \"surface\", enabled: on).onTap { taps += 1 }.onHover { inside = hovering; changes += 1 } }.frame(width: 200, height: 40)"

    func testOnHoverSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Rect().onHover { emit(\"h\", hovering) }")
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == .onHover } })
    }

    func testOverlayFillsAContentSizedStack() throws {
        let view = try makeButtonTestView("VStack(alignment: .leading) { ZStack(alignment: .topLeading) { VStack(spacing: 0) { Text(\"English\") }.padding(leading: 20, top: 12, bottom: 12, trailing: 20) Overlay(highlight: \"surface\").onTap { emit(\"tap\") } } }")
        let o = try firstElement(view, .button)
        let stack = view.rect(of: try XCTUnwrap(o.layoutParent)), overlay = view.rect(of: o)
        XCTAssertGreaterThan(stack.height, 24)
        XCTAssertEqual(overlay.size, stack.size)
        XCTAssertEqual(overlay.origin, stack.origin)
    }

    func testDocumentsWithoutOnHoverDoNotLookForIt() throws {
        let view = try makeButtonTestView("VStack { ZStack { Text(\"English\") Overlay(highlight: \"surface\").onTap { emit(\"tap\") } }.frame(width: 200, height: 40) }")
        XCTAssertFalse(view.runtime.hoverHandlers)
    }
}
