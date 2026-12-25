import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class ButtonContentStateTests: WindowTestCase {
    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Image(\"a\").hoverImage(\"b\").pressImage(\"c\").hoverTint(.accent).pressTint(.red) }.cursor(\"pointingHand\")")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverImage, .pressImage, .hoverTint, .pressTint, .cursor] {
            XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == key } }, "\(key)")
        }
    }

    func testRoundPixelCenterRoundsHalfPointsUpOnBothAxes() throws {
        let view = try makeButtonTestView("""
        VStack(spacing: 0) {
            HStack { Rect().frame(width: 16, height: 16).id("floor") }.frame(width: 201, height: 41)
            HStack { Rect().frame(width: 16, height: 16).id("round") }.frame(width: 201, height: 41).pixelCenter("round")
            VStack(alignment: .center) { Rect().frame(width: 91, height: 10); Rect().frame(width: 86, height: 10).id("line") }.pixelCenter("round")
        }
        """, windows: &windows, prelude: nil)
        var byId: [String: Element] = [:]
        view.runtime.root.forEachDescendant { if !$0.style.id.isEmpty { byId[$0.style.id] = $0 } }
        XCTAssertEqual(byId["floor"]?.frame.origin, CGPoint(x: 92, y: 12))
        XCTAssertEqual(byId["round"]?.frame.origin, CGPoint(x: 93, y: 13))
        XCTAssertEqual(byId["line"]?.frame.minX, 3)
    }
}
