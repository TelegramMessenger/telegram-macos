import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class HardEdgesTests: XCTestCase {
    func testHardEdgesTurnsEdgeAntialiasingOffOnTheViewsOwnLayerOnly() throws {
        let doc = try LoomCompiler.compile("ZStack(alignment: .topLeading) { Rect().background(.accent).frame(width: 40, height: 20).hardEdges().id(\"hard\") Rect().background(.accent).frame(width: 40, height: 20).animation(duration: 0.2).id(\"soft\") }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        var hard: Element?, soft: Element?
        view.runtime.root.forEachDescendant { e in
            if e.style.hardEdges { hard = e } else if e.kind == .rect { soft = e }
        }
        let h = try XCTUnwrap(try XCTUnwrap(hard).renderObject as? CALayer)
        let s = try XCTUnwrap(try XCTUnwrap(soft).renderObject as? CALayer)
        XCTAssertEqual(h.edgeAntialiasingMask, [])
        XCTAssertEqual(s.edgeAntialiasingMask, [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge])
        XCTAssertFalse(Flattener.isFlattenable(try XCTUnwrap(hard)))
    }

    func testImagesAndCheckboxesHaveNoEdgeAntialiasingLikeLegacyBackingLayers() throws {
        let doc = try LoomCompiler.compile("""
        state show = true
        state on = false
        VStack {
            if show {
                Image("star.fill").frame(width: 36, height: 36).animation(duration: 0.2)
                Checkbox(selected: on).animation(duration: 0.2)
            }
            Rect().background(.accent).frame(width: 40, height: 20).animation(duration: 0.2)
        }
        """, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        func layers() -> [CALayer] {
            view.updateNow()
            var out: [CALayer] = []
            view.runtime.root.forEachDescendant { if let l = $0.renderObject as? CALayer { out.append(l) } }
            return out
        }
        for pass in 0..<2 {
            let all = layers()
            let images = all.filter { $0 is ImageLayer || $0 is CheckboxLayer }
            XCTAssertEqual(images.filter { $0 is ImageLayer }.count, 1, "pass \(pass)")
            XCTAssertEqual(images.filter { $0 is CheckboxLayer }.count, 1, "pass \(pass)")
            for l in images { XCTAssertEqual(l.edgeAntialiasingMask, [], "\(type(of: l)) pass \(pass)") }
            XCTAssertTrue(all.contains { !($0 is ImageLayer || $0 is CheckboxLayer) && $0.edgeAntialiasingMask == [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge] })
            view.runtime.set("show", .bool(false))
            _ = layers()
            view.runtime.set("show", .bool(true))
        }
    }
}
