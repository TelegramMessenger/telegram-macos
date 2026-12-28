import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class HardEdgesTests: XCTestCase {
    func testHardEdgesTurnsEdgeAntialiasingOffOnTheViewsOwnLayerOnly() throws {
        let view = try drawnTestView("ZStack(alignment: .topLeading) { Rect().background(.accent).frame(width: 40, height: 20).hardEdges().id(\"hard\") Rect().background(.accent).frame(width: 40, height: 20).animation(duration: 0.2).id(\"soft\") }", 100, 100)
        var hard: Element?, soft: Element?
        view.runtime.root.forEachDescendant { e in
            if e.style.hardEdges { hard = e } else if e.kind == .rect { soft = e }
        }
        let h = try XCTUnwrap(view.attachmentLayer(for: try XCTUnwrap(hard)))
        let s = try XCTUnwrap(view.attachmentLayer(for: try XCTUnwrap(soft)))
        XCTAssertEqual(h.edgeAntialiasingMask, [])
        XCTAssertEqual(s.edgeAntialiasingMask, [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge])
        XCTAssertFalse(Flattener.isFlattenable(try XCTUnwrap(hard)))
    }

    func testImagesAndCheckboxesHaveNoEdgeAntialiasingLikeLegacyBackingLayers() throws {
        let view = try testView("""
        state show = true
        state on = false
        VStack {
            if show {
                Image("star.fill").id("image").frame(width: 36, height: 36).animation(duration: 0.2)
                Checkbox(selected: on).id("check").animation(duration: 0.2)
            }
            Rect().background(.accent).frame(width: 40, height: 20).animation(duration: 0.2).id("box")
        }
        """, 200, 200)
        for pass in 0..<2 {
            view.updateNow()
            let images = view.attachmentLayers(id: "image"), checks = view.attachmentLayers(id: "check")
            XCTAssertEqual(images.count, 1, "pass \(pass)")
            XCTAssertEqual(checks.count, 1, "pass \(pass)")
            for l in images + checks { XCTAssertEqual(l.edgeAntialiasingMask, [], "\(type(of: l)) pass \(pass)") }
            XCTAssertTrue(view.attachmentLayers(id: "box").contains { $0.edgeAntialiasingMask == [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge] })
            view.runtime.set("show", .bool(false))
            view.updateNow()
            XCTAssertTrue(view.attachmentLayers(id: "image").isEmpty && view.attachmentLayers(id: "check").isEmpty)
            view.runtime.set("show", .bool(true))
        }
    }
}
