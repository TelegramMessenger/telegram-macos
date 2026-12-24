import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

final class OverlayTests: WindowTestCase {
    func makeView(_ source: String) throws -> LoomView {
        try makeButtonTestView(source, windows: &windows)
    }

    func overlay(_ view: LoomView) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .button { found = $0 } }
        return try XCTUnwrap(found)
    }

    let row = "ZStack(alignment: .topLeading) { Text(\"English\") Overlay(hover: \"track\", highlight: \"surface\", enabled: on).onTap { taps += 1 }.onHover { inside = hovering; changes += 1 } }.frame(width: 200, height: 40)"

    func testOnHoverSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Rect().onHover { emit(\"h\", hovering) }")
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == .onHover } })
    }

    func testOverlayFillsAContentSizedStack() throws {
        let view = try makeView("VStack(alignment: .leading) { ZStack(alignment: .topLeading) { VStack(spacing: 0) { Text(\"English\") }.padding(leading: 20, top: 12, bottom: 12, trailing: 20) Overlay(highlight: \"surface\").onTap { emit(\"tap\") } } }")
        let o = try overlay(view)
        let stack = try XCTUnwrap(o.layoutParent)
        XCTAssertGreaterThan(stack.frame.height, 24)
        XCTAssertEqual(o.frame.size, stack.frame.size)
        XCTAssertEqual(o.frame.origin, .zero)
    }

    func testDocumentsWithoutOnHoverDoNotLookForIt() throws {
        let view = try makeView("VStack { ZStack { Text(\"English\") Overlay(highlight: \"surface\").onTap { emit(\"tap\") } }.frame(width: 200, height: 40) }")
        XCTAssertFalse(view.runtime.hoverHandlers)
    }
}
