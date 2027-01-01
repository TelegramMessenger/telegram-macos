import AppKit
import LoomCore
import XCTest
@testable import LoomUI
@testable import ChatListUI

final class DragSurfaceMacTests: XCTestCase {
    func testSnapshotAndKeyedVisibilityDoNotChangeRendererOpacity() throws {
        let page = try makeFolderDragPage("Rect().frame(width: 50, height: 50).background(.accent).opacity(0.7).id(\"avatar\")"), view = try XCTUnwrap(page.platformView)
        let layer = try XCTUnwrap(view.attachmentLayer(id: "avatar"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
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
        let page = try makeFolderDragPage("Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\")"), view = try XCTUnwrap(page.platformView)
        let layer = try XCTUnwrap(view.attachmentLayer(id: "avatar"))
        let old = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
        let next = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
        old.hide()
        next.hide()
        old.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("loom.elementBacking.") }.count, 1)
        next.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("loom.elementBacking.") }.count ?? 0, 0)
    }

    func testAReplacedLayerInvalidatesTheLease() throws {
        let page = try makeFolderDragPage("state replaced = false\nZStack { if replaced { Text(\"A\").frame(width: 50, height: 50).id(\"avatar\") } else { Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\") } }"), view = try XCTUnwrap(page.platformView)
        let layer = try XCTUnwrap(view.attachmentLayer(id: "avatar")), surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: "avatar"))
        page.set(["replaced": .bool(true)]); view.updateNow()
        XCTAssertFalse(try XCTUnwrap(view.attachmentLayer(id: "avatar")) === layer)
        XCTAssertFalse(surface.isCurrent)
    }

    func testThePicturesOfATargetKeepTheShapeOfItsElements() throws {
        let page = try makeFolderDragPage("""
        HStack {
            Rect().frame(width: 30, height: 30).background(.accent).id("icon")
            Rect().frame(width: 40, height: 15).background(.text).id("title")
        }.frame(height: 50).fillWidth().id("row")
        """, size: CGSize(width: 200, height: 150)), view = try XCTUnwrap(page.platformView)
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
