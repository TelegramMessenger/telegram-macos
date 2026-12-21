import AppKit
import XCTest
import LoomCore
import LoomCompiler
@testable import LoomUI
@testable import ChatListUI

final class DragSurfaceTests: XCTestCase {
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
        let layer = try XCTUnwrap(element.renderObject as? CALayer)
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
        XCTAssertNotNil(layer.animationKeys()?.first(where: { $0.hasPrefix("chatFolderDragHidden.") }))
        surface.restore()
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertNotNil(layer.animation(forKey: "unrelated"))
        XCTAssertFalse(layer.animationKeys()?.contains(where: { $0.hasPrefix("chatFolderDragHidden.") }) ?? false)
    }

    func testOverlappingLeasesCannotRestoreEachOthersOpacity() throws {
        let view = try view("Rect().frame(width: 50, height: 50).background(.accent).id(\"avatar\")")
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let layer = try XCTUnwrap(element.renderObject as? CALayer)
        let old = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let next = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        old.hide()
        next.hide()
        old.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("chatFolderDragHidden.") }.count, 1)
        next.restore()
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("chatFolderDragHidden.") }.count ?? 0, 0)
    }

    func testSameElementRetargetAndLayerReplacementInvalidateLease() throws {
        let view = try view("state id = \"first\"\nRect().frame(width: 50, height: 50).background(.accent).id(id)")
        let first = try XCTUnwrap(view.element(id: "first"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: first))
        surface.hide()
        view.runtime.set("id", .string("second"))
        view.updateNow()
        XCTAssertFalse(surface.isCurrent)
        XCTAssertNil(surface.snapshot())
        surface.restore()
        let second = try XCTUnwrap(view.element(id: "second"))
        let replacement = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: second))
        second.renderObject = CALayer()
        XCTAssertFalse(replacement.isCurrent)
    }

    func testViewportExitAndRemovalNeverResolveStaleSource() throws {
        let view = try view("""
        state rows = ["a", "b", "c", "d", "e", "f", "g", "h"]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().frame(height: 60).fillWidth().background(.accent).id(row)
                }
            }
        }.id("list")
        """, size: CGSize(width: 200, height: 120))
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let source = try XCTUnwrap(view.element(id: "a"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: source))
        XCTAssertNotNil(surface.visibleFrame)
        view.scroll(scroll, by: 300)
        view.updateNow()
        XCTAssertNil(surface.visibleFrame)
        view.runtime.set("rows", .list([.string("z")]))
        view.updateNow()
        XCTAssertFalse(surface.isCurrent)
    }

    func testEdgeScrollUsesRealLoomScrollElement() throws {
        let view = try view("""
        ScrollView(.horizontal) {
            for i in range(10) { Rect().frame(width: 80, height: 40).background(.accent) }
        }.frame(width: 200, height: 40).id("strip")
        """, size: CGSize(width: 200, height: 40))
        let scroll = try XCTUnwrap(view.element(id: "strip"))
        let viewport = ChatListFolderLoomViewport(view: view, scrollId: "strip")
        XCTAssertFalse(viewport.wantsScroll(at: CGPoint(x: 100, y: 20), horizontal: true))
        XCTAssertFalse(viewport.wantsScroll(at: CGPoint(x: 1, y: 20), horizontal: true))
        XCTAssertTrue(viewport.wantsScroll(at: CGPoint(x: 199, y: 20), horizontal: true))
        XCTAssertTrue(viewport.scroll(at: CGPoint(x: 199, y: 20), horizontal: true))
        XCTAssertGreaterThan(scroll.scrollOffset.x, 0)
        let previous = scroll.scrollOffset.x
        XCTAssertFalse(viewport.scroll(at: CGPoint(x: 100, y: 20), horizontal: true))
        XCTAssertEqual(scroll.scrollOffset.x, previous)
        XCTAssertFalse(viewport.scroll(at: CGPoint(x: -1, y: 20), horizontal: true))
        XCTAssertEqual(scroll.scrollOffset.x, previous)
        XCTAssertTrue(viewport.wantsScroll(at: CGPoint(x: 1, y: 20), horizontal: true))
    }

    func testTargetsRetainIdentityAcrossScrollAndRejectRecycledLayers() throws {
        let view = try view("""
        state rows = ["a", "b", "c", "d", "e", "f"]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    HStack {
                        Rect().frame(width: 30, height: 30).background(.accent).id("icon-" + row)
                        Rect().frame(width: 40, height: 15).background(.text).id("title-" + row)
                    }.frame(height: 50).fillWidth().id(row)
                }
            }
        }.id("list")
        """, size: CGSize(width: 200, height: 150))
        let rowElement = try XCTUnwrap(view.element(id: "b"))
        let iconElement = try XCTUnwrap(view.element(id: "icon-b"))
        let rowSurface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: rowElement))
        var iconDiagnostics: [String] = []
        var current: Element? = iconElement
        while let node = current {
            iconDiagnostics.append("\(node.kind):\(node.style.id), rendered=\(node.rendered), hidden=\(node.style.hidden), opacity=\(node.style.opacity), layer=\(String(describing: node.renderObject)), child=\(node.parent?.children.contains(where: { $0 === node }) ?? true)")
            current = node.parent
        }
        let iconSurface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: iconElement), iconDiagnostics.joined(separator: "\n"))
        XCTAssertNotNil(rowSurface.visibleFrame)
        XCTAssertNotNil(iconSurface.visibleFrame)
        let originalSubviews = view.subviews
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("b", ["icon-b", "", "title-b"])])
        let first = try XCTUnwrap(targets.row("b"))
        let contents = try XCTUnwrap(targets.contents("b"))
        XCTAssertEqual(contents.count, 2)
        XCTAssertEqual(view.subviews, originalSubviews)
        XCTAssertEqual(first.targetFrame, view.renderedFrame(rowElement))
        XCTAssertEqual(contents.first?.targetFrame, view.renderedFrame(iconElement))
        let appearance = try XCTUnwrap(targets.appearance("b") { _, snapshots in
            let parts = snapshots()
            XCTAssertEqual(parts.count, 3)
            XCTAssertNil(parts[1])
            return (NSObject(), true, { parts.map { ($0, $0, $0) } })
        })
        let images = appearance.images()
        XCTAssertEqual(images.count, 2)
        let icon = try XCTUnwrap(images.first?.0)
        let title = try XCTUnwrap(images.last?.0)
        XCTAssertEqual(icon.width, icon.height)
        XCTAssertEqual(title.width * 15, title.height * 40)
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: first, contents: contents, appearance: appearance)
        feedback.update(scale: 1, selected: true)
        let originalHighlight = feedback.highlightFrame
        let y = first.targetFrame.minY
        view.scroll(scroll, by: 10)
        targets.update([("b", ["icon-b", "", "title-b"])])
        XCTAssertTrue(targets.row("b") === first)
        XCTAssertTrue(targets.contents("b")?.first === contents.first)
        XCTAssertEqual(first.targetFrame.minY, y - 10, accuracy: 0.1)
        feedback.followRow()
        XCTAssertEqual(feedback.highlightFrame, originalHighlight.offsetBy(dx: 0, dy: -10))
        feedback.remove()
        XCTAssertEqual(view.subviews, originalSubviews)
        view.runtime.set("rows", .list([.string("z")]))
        view.updateNow()
        targets.update([("b", ["icon-b", "", "title-b"])])
        XCTAssertNil(targets.row("b"))
        XCTAssertNil(targets.contents("b"))
        XCTAssertFalse(first.isCurrent)
        XCTAssertTrue(contents.allSatisfy { !$0.isCurrent })
    }

    func testRejectsModifiersNonAvatarAndInvalidationBeforeRelease() throws {
        let view = try view("state clicks = 0\nRect().frame(width: 50, height: 50).background(.accent).id(\"avatar\").onTap { clicks = clicks + 1 }")
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let plugin = ChatListFolderLoomPointer()
        var eligible = true
        plugin.candidate = { point in
            point.x < 100 ? .init(avatar: surface, decorations: [], eligible: { eligible }, begin: { _, _ in XCTFail("unexpected drag"); return nil }) : nil
        }
        for flags: NSEvent.ModifierFlags in [[.command], [.shift], [.control], [.option]] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 20, y: 20), modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            XCTAssertFalse(plugin.mouseDown(view, at: CGPoint(x: 20, y: 20), event: event))
        }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 20, y: 20), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertFalse(plugin.mouseDown(view, at: CGPoint(x: 140, y: 20), event: event))
        XCTAssertTrue(plugin.mouseDown(view, at: CGPoint(x: 20, y: 20), event: event))
        eligible = false
        XCTAssertTrue(plugin.mouseUp(view, at: CGPoint(x: 20, y: 20)))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 0)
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
        view.reorderMouseDown(point)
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
        view.cancelReorder(revert: true)
        XCTAssertFalse(view.isReordering)
    }

    func testFlattenedChildIsRejectedWithoutHidingItsWholeRow() throws {
        let document = try LoomCompiler.compile("ScrollView { List { for i in [1, 2] { HStack { Rect().frame(width: 30, height: 30).background(.accent).id(\"icon-\" + str(i)) }.frame(height: 50) } } }")
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "icon-1"))
        XCTAssertNil(element.renderObject)
        XCTAssertNil(ChatListFolderLoomSurface(view: view, element: element))
    }

    func testAvatarDefersTapAndFivePointDragConsumesWithoutClick() throws {
        let view = try view("""
        state clicks = 0
        Rect().frame(width: 50, height: 50).background(.accent).id("avatar").onTap { clicks = clicks + 1 }
        """)
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let point = try XCTUnwrap(surface.frame).origin + CGPoint(x: 20, y: 20)
        let plugin = ChatListFolderLoomPointer()
        var starts = 0
        var cancels = 0
        plugin.candidate = { _ in .init(avatar: surface, decorations: [], eligible: { true }, begin: { _, _ in
            starts += 1
            return .init(cancel: { cancels += 1 }, isPresenting: { true })
        }) }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 0)
        XCTAssertTrue(plugin.mouseDragged(view, at: point + CGPoint(x: 4, y: 0)))
        XCTAssertEqual(starts, 0)
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 1)
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        XCTAssertTrue(plugin.mouseDragged(view, at: point + CGPoint(x: 5, y: 0)))
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 1)
        plugin.detach(view)
        XCTAssertEqual(cancels, 1)
    }
}

private func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
    CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
}
