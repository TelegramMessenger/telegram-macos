import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI
@testable import ChatListUI

final class DragSurfaceMacTests: XCTestCase {
    private func view(_ source: String, size: CGSize = CGSize(width: 240, height: 180)) throws -> LoomView {
        let document = try LoomCompiler.compile(source)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        view.preferLayerBackedListRendering()
        view.updateNow()
        return view
    }

    func testSnapshotAndKeyedVisibilityDoNotChangeRendererOpacity() throws {
        let view = try view("Rect().frame(width: 50, height: 50).background(.accent).opacity(0.7).id(\"avatar\")")
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let layer = try XCTUnwrap(view.attachmentLayer(id: element.style.id))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let image = try XCTUnwrap(surface.snapshot(scale: 2))
        XCTAssertEqual(image.width, Int(layer.bounds.width * 2))
        XCTAssertEqual(image.height, Int(layer.bounds.height * 2))
        let opacity = layer.opacity
        let unrelated = CABasicAnimation(keyPath: "transform.scale")
        unrelated.duration = 20
        layer.add(unrelated, forKey: "unrelated")
        surface.hide()
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertNotNil(layer.animationKeys()?.first(where: { $0.hasPrefix("loom.elementBacking.") }))
        surface.restore()
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertNotNil(layer.animation(forKey: "unrelated"))
        XCTAssertFalse(layer.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) ?? false)
    }

    func testOverlappingLeasesCannotRestoreEachOthersOpacity() throws {
        let view = try view("Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\")")
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let layer = try XCTUnwrap(view.attachmentLayer(id: element.style.id))
        let old = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let next = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        old.hide()
        next.hide()
        old.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("loom.elementBacking.") }.count, 1)
        next.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("loom.elementBacking.") }.count ?? 0, 0)
    }

    func testAReplacedLayerInvalidatesTheLease() throws {
        let view = try view("state replaced = false\nZStack { if replaced { Text(\"A\").frame(width: 50, height: 50).id(\"avatar\") } else { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\") } }")
        let layer = try XCTUnwrap(view.attachmentLayer(id: "avatar")), surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
        view.set("replaced", .bool(true)); view.updateNow()
        XCTAssertFalse(try XCTUnwrap(view.attachmentLayer(id: "avatar")) === layer)
        XCTAssertFalse(surface.isCurrent)
    }

    func testPendingReorderRejectsReleaseAndStopsAutoscroll() throws {
        let view = try view("""
        state clicks = 0
        ScrollView {
            List(spacing: 0) {
                for row in ["a", "b", "c", "d", "e", "f"] key row {
                    Rect().frame(height: 50).fillWidth().background(.accent).id(row).onTap { clicks = clicks + 1 }
                }.onMove { emit("move", from, to) }
            }
        }.id("list")
        """, size: CGSize(width: 200, height: 100))
        let element = try XCTUnwrap(view.element(id: "a"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let plugin = ChatListFolderLoomPointer()
        plugin.candidate = { _ in .init(avatar: surface, decorations: [], eligible: { true }, begin: { _, _ in nil }) }
        let point = CGPoint(x: 20, y: 20)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        _ = view.rustPage?.pointer(0, at: point, window: point, flags: 0, extra: [.int(1)])
        XCTAssertTrue(view.isReordering)
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 0)
        let viewport = ChatListFolderLoomViewport(view: view, scrollId: "list")
        let scroll = try XCTUnwrap(view.element(id: "list"))
        XCTAssertFalse(viewport.wantsScroll(at: CGPoint(x: 20, y: 99), horizontal: false))
        XCTAssertFalse(viewport.scroll(at: CGPoint(x: 20, y: 99), horizontal: false))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(viewport.frame, .zero)
        XCTAssertFalse(plugin.mouseDown(view, at: point, event: event))
        _ = view.rustPage?.pointer(7, at: point, window: point, flags: 0, extra: [])
        XCTAssertFalse(view.isReordering)
    }

    func testFlattenedChildIsRejectedWithoutHidingItsWholeRow() throws {
        let view = try view(#"ScrollView { List { for i in [1, 2] { HStack { ZStack { Rect().frame(width: 30, height: 30).id("icon-" + str(i)) }.background(.accent).id("ink-" + str(i)) }.frame(height: 50) } } }"#, size: CGSize(width: 200, height: 100))
        let element = try XCTUnwrap(view.element(id: "icon-1"))
        XCTAssertEqual(view.displayedPart(id: "icon-1")?.frame, try XCTUnwrap(view.displayedPart(id: "ink-1")).frame)
        XCTAssertTrue(view.attachmentLayers(id: "icon-1").isEmpty && !view.attachmentLayers(id: "ink-1").isEmpty)
        XCTAssertNil(element.renderObject)
        XCTAssertNil(ChatListFolderLoomSurface(view: view, element: element))
    }

    func testThePicturesOfATargetKeepTheShapeOfItsElements() throws {
        let view = try view("""
        HStack {
            Rect().frame(width: 30, height: 30).background(.accent).id("icon")
            Rect().frame(width: 40, height: 15).background(.text).id("title")
        }.frame(height: 50).fillWidth().id("row")
        """, size: CGSize(width: 200, height: 150))
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["icon", "", "title"])])
        let appearance = try XCTUnwrap(targets.appearance("row") { _, snapshots in
            let parts = snapshots()
            return (NSObject(), true, { parts.map { ($0, $0, $0) } })
        })
        let images = appearance.images()
        let icon = try XCTUnwrap(images.first?.0), title = try XCTUnwrap(images.last?.0)
        XCTAssertEqual(icon.width, icon.height)
        XCTAssertEqual(title.width * 15, title.height * 40)
    }
}
