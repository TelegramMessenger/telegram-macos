import InputDataUI
import LoomCompiler
import LoomCore
@testable import LoomUI
import PlatformServices
import XCTest
@testable import ChatListUI

final class DragSurfaceTests: XCTestCase {
    private var window: TestWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func view(_ source: String, size: CGSize = CGSize(width: 240, height: 180)) throws -> LoomView {
        let document = try LoomCompiler.compile(source)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        view.preferLayerBackedListRendering()
        window?.close()
        window = TestWindow.hosting(view)
        view.updateNow()
        return view
    }

    private func press(at point: CGPoint, _ modifiers: PlatformModifierFlags = []) throws -> LoomInputEvent {
        try XCTUnwrap(try XCTUnwrap(window).mouseEvent(.mouseDown, at: point, modifiers: modifiers).loomEvent)
    }

    func testSameElementRetargetInvalidatesLease() throws {
        let view = try view("state id = \"first\"\nRect().frame(width: 50, height: 50).background(.accent).id(id)")
        let first = try XCTUnwrap(view.element(id: "first"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: first))
        surface.hide()
        view.runtime.set("id", .string("second"))
        view.updateNow()
        XCTAssertFalse(surface.isCurrent)
        XCTAssertNil(surface.snapshot())
        surface.restore()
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
        let pictures = [testPicture(), nil, testPicture()]
        let appearance = try XCTUnwrap(targets.appearance("b") { _, snapshots in
            let parts = snapshots()
            XCTAssertEqual(parts.count, 3)
            XCTAssertNil(parts[1])
            return (NSObject(), true, { pictures.map { ($0, $0, $0) } })
        })
        let images = appearance.images()
        XCTAssertEqual(images.count, 2)
        XCTAssertTrue(try XCTUnwrap(images.first?.0) === pictures[0])
        XCTAssertTrue(try XCTUnwrap(images.last?.0) === pictures[2])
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
        for modifiers: PlatformModifierFlags in [.command, .shift, .control, .option] {
            XCTAssertFalse(plugin.mouseDown(view, at: CGPoint(x: 20, y: 20), event: try press(at: CGPoint(x: 20, y: 20), modifiers)))
        }
        let event = try press(at: CGPoint(x: 20, y: 20))
        XCTAssertFalse(plugin.mouseDown(view, at: CGPoint(x: 140, y: 20), event: event))
        XCTAssertTrue(plugin.mouseDown(view, at: CGPoint(x: 20, y: 20), event: event))
        eligible = false
        XCTAssertTrue(plugin.mouseUp(view, at: CGPoint(x: 20, y: 20)))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 0)
    }

    func testAvatarClickHoldAndFivePointDragAreExclusive() throws {
        let view = try view("""
        state clicks = 0
        state previews = 0
        Rect().frame(width: 50, height: 50).background(.accent).id("avatar").onTap { clicks = clicks + 1 }
            .onLongPress { previews = previews + 1 }
        """)
        let element = try XCTUnwrap(view.element(id: "avatar"))
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, element: element))
        let point = try XCTUnwrap(surface.frame).origin + CGPoint(x: 20, y: 20)
        let plugin = ChatListFolderLoomPointer()
        var hold: DispatchWorkItem?
        plugin.scheduleHold = { hold = $1 }
        var starts = 0
        var cancels = 0
        plugin.candidate = { _ in .init(avatar: surface, decorations: [], eligible: { true }, begin: { _, _ in
            starts += 1
            return .init(cancel: { cancels += 1 }, isPresenting: { true })
        }) }
        let event = try press(at: point)
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 0)
        XCTAssertTrue(plugin.mouseDragged(view, at: point + CGPoint(x: 4, y: 0)))
        XCTAssertEqual(starts, 0)
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 1)
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        XCTAssertTrue(plugin.mouseDragged(view, at: point + CGPoint(x: 5, y: 0)))
        hold?.perform()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(view.runtime.value(of: "previews")?.asInt, 0)
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 1)
        plugin.detach(view)
        XCTAssertEqual(cancels, 1)
        XCTAssertTrue(plugin.mouseDown(view, at: point, event: event))
        try XCTUnwrap(hold).perform()
        XCTAssertTrue(plugin.mouseDragged(view, at: point + CGPoint(x: 5, y: 0)))
        XCTAssertTrue(plugin.mouseUp(view, at: point))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(view.runtime.value(of: "previews")?.asInt, 1)
        XCTAssertEqual(view.runtime.value(of: "clicks")?.asInt, 1)
    }
}

private func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
    CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
}
