import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectorRowTests: WindowTestCase {
    func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        return mountTestView(view, windows: &windows)
    }

    func testArrowFollowsTheArrowParameter() throws {
        let shown = try makeView("Screen { Card { SelectorRow(title: \"T\", value: \"V\", id: \"a\") } }")
        XCTAssertNotNil(element(shown) { $0.kind == .image && $0.style.image == "next" })
        let hidden = try makeView("Screen { Card { SelectorRow(title: \"T\", value: \"V\", id: \"a\", arrow: false) } }")
        XCTAssertNil(element(hidden) { $0.kind == .image && $0.style.image == "next" })
    }

    func testRectOfMatchesHitTestingUnderScrollInsets() throws {
        let view = try makeView("""
        Screen { SectionGap(); Card { LinkRow(title: "A", id: "a"); RowSeparator(); SelectorRow(title: "B", value: "V", id: "b") } }
        """)
        view.setScrollInsets(top: 50, bottom: 10)
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        let r = view.rect(of: row)
        XCTAssertEqual(r.height, 40)
        XCTAssertEqual(r.minX, 20)
        XCTAssertEqual(r.minY, 50 + 20 + 41)
        XCTAssertTrue(view.deepestElement(at: CGPoint(x: r.midX, y: r.midY)) { $0 === row } === row)
    }

    func testTapOnPressSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Text(\"x\").tapOnPress().onTap { emit(\"a\") }")
        XCTAssertTrue(doc.nodes.contains { $0.props.contains { $0.key == .tapOnPress } })
        let decoded = try Document(data: doc.encoded())
        XCTAssertEqual(decoded, doc)
        let runtime = LoomRuntime(document: decoded)
        var flagged = false
        runtime.root.forEachDescendant { if $0.style.tapOnPress { flagged = true } }
        XCTAssertTrue(flagged || runtime.root.style.tapOnPress)
    }
}
