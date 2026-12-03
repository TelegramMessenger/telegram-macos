import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ZIndexTests: XCTestCase {
    private func make(_ source: String, size: NSSize = NSSize(width: 200, height: 300)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(origin: .zero, size: size))
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        var found: Element?
        view.runtime.root.forEachDescendant { e in if e.style.id == id { found = e } }
        return try XCTUnwrap(try XCTUnwrap(found).renderObject as? CALayer)
    }

    func testZIndexRaisesTheViewAboveItsLaterSiblingsAndDropsBack() throws {
        let view = try make("""
        state lift = false
        VStack(spacing: 0) {
            Rect().background(.card).frame(width: 100, height: 40).id("a")
            ZStack { Rect().background(.accent).frame(width: 100, height: 40) }.scale(lift ? 1.035 : 1).zIndex(lift ? 1 : 0).id("b")
            Rect().background(.card).frame(width: 100, height: 40).id("c")
        }
        """)
        let a = try layer(view, "a"), b = try layer(view, "b"), c = try layer(view, "c")
        XCTAssertTrue(a.superlayer === b.superlayer && b.superlayer === c.superlayer)
        XCTAssertEqual(b.zPosition, 0)
        view.runtime.set("lift", .bool(true))
        view.updateNow()
        XCTAssertTrue(try layer(view, "b") === b)
        XCTAssertEqual(b.zPosition, 1)
        XCTAssertEqual(a.zPosition, 0)
        XCTAssertEqual(c.zPosition, 0)
        view.runtime.set("lift", .bool(false))
        view.updateNow()
        XCTAssertEqual(b.zPosition, 0)
    }

    func testAConstantZIndexGivesAPlainStackItsOwnLayer() throws {
        let view = try make("VStack(spacing: 0) { VStack(spacing: 0) { Text(\"x\") }.zIndex(-2).id(\"z\") }")
        XCTAssertEqual(try layer(view, "z").zPosition, -2)
    }

    func testAListRowWithZIndexOrKeyframesIsNotFlattened() throws {
        let view = try make("""
        state rows = [["id": 1], ["id": 2], ["id": 3]]
        ScrollView { List(spacing: 0) { for r in rows key r.id {
            HStack(spacing: 0) { Text("row \\(r.id)") Rect().background(.accent).frame(width: 10, height: 10).keyframes(opacity: [0, 1], duration: 1, repeat: true).id("k\\(r.id)") }.frame(height: 40).zIndex(r.id == 2 ? 1 : 0).id("r\\(r.id)")
        } } }
        """)
        XCTAssertEqual(try layer(view, "r2").zPosition, 1)
        XCTAssertNotNil(try layer(view, "k1").animation(forKey: "loom.kf.opacity"))
        XCTAssertNotNil(try layer(view, "k3").animation(forKey: "loom.kf.opacity"))
    }
}
