import InputDataUI
import LoomCompiler
import LoomCore
@testable import LoomUI
import PlatformServices
import XCTest
@testable import ChatListUI

func makeFolderDragPage(_ source: String, size: CGSize = CGSize(width: 240, height: 180)) throws -> LoomApplicationPage {
    let page = LoomApplicationPage(id: "folder.drag", document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:],
                                   frame: CGRect(origin: .zero, size: size), trust: .app)
    page.startSources()
    page.platformView.updateNow()
    return page
}

final class DragSurfaceTests: XCTestCase {
    private var window: TestWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func page(_ source: String, size: CGSize = CGSize(width: 240, height: 180)) throws -> LoomApplicationPage {
        let page = try makeFolderDragPage(source, size: size)
        window?.close()
        window = TestWindow.hosting(page.platformView)
        page.platformView.updateNow()
        return page
    }

    func testSameElementRetargetInvalidatesLease() throws {
        let page = try page("state id = \"first\"\nRect().frame(width: 50, height: 50).background(.accent).id(id)")
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: page.platformView, id: "first"))
        surface.hide()
        page.set(["id": .string("second")])
        page.platformView.updateNow()
        XCTAssertFalse(surface.isCurrent)
        XCTAssertNil(surface.snapshot())
        surface.restore()
    }

    func testLazyAvatarPickupAndViewportExitNeverResolveStaleSource() throws {
        let page = try page("""
        state rows = ["a", "b", "c", "d", "e", "f", "g", "h"]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    HStack { Rect().frame(width: 50, height: 50).background(.accent).id("avatar-" + row) }.frame(height: 60).fillWidth().id(row)
                }.rowHeight(60)
            }
        }.id("list")
        """, size: CGSize(width: 200, height: 120)), view = try XCTUnwrap(page.platformView)
        let frame = try XCTUnwrap(view.displayedPart(id: "avatar-a")).visible
        let id = try XCTUnwrap(view.hitID(at: CGPoint(x: frame.midX, y: frame.midY)) { $0.hasPrefix("avatar-") })
        XCTAssertEqual(id, "avatar-a")
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: view, id: id))
        XCTAssertEqual(surface.visibleFrame, frame)
        XCTAssertNotNil(surface.snapshot())
        surface.hide()
        surface.restore()
        view.scrollPage(to: 300, animated: false)
        view.updateNow()
        XCTAssertNil(surface.visibleFrame)
        page.set(["rows": .list([.string("z")])])
        view.updateNow()
        XCTAssertFalse(surface.isCurrent)
    }

    func testTargetsRetainIdentityAcrossScrollAndRejectRecycledLayers() throws {
        let page = try page("""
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
        """, size: CGSize(width: 200, height: 150)), view = try XCTUnwrap(page.platformView)
        let originalSubviews = view.subviews
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("b", ["icon-b", "", "title-b"])])
        let first = try XCTUnwrap(targets.row("b"))
        let contents = try XCTUnwrap(targets.contents("b"))
        XCTAssertNotNil(first.visibleFrame)
        XCTAssertNotNil(contents.first?.visibleFrame)
        XCTAssertEqual(contents.count, 2)
        XCTAssertEqual(view.subviews, originalSubviews)
        XCTAssertEqual(first.targetFrame, view.pageRect(id: "b"))
        XCTAssertEqual(contents.first?.targetFrame, view.pageRect(id: "icon-b"))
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
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: first, contents: contents, appearance: appearance)
        feedback.update(scale: 1, selected: true)
        let originalHighlight = feedback.highlightFrame
        let y = first.targetFrame.minY
        view.scrollPage(to: 10, animated: false)
        view.updateNow()
        targets.update([("b", ["icon-b", "", "title-b"])])
        XCTAssertTrue(targets.row("b") === first)
        XCTAssertTrue(targets.contents("b")?.first === contents.first)
        XCTAssertEqual(first.targetFrame.minY, y - 10, accuracy: 0.1)
        feedback.followRow()
        XCTAssertEqual(feedback.highlightFrame, originalHighlight.offsetBy(dx: 0, dy: -10))
        feedback.remove()
        XCTAssertEqual(view.subviews, originalSubviews)
        page.set(["rows": .list([.string("z")])])
        view.updateNow()
        targets.update([("b", ["icon-b", "", "title-b"])])
        XCTAssertNil(targets.row("b"))
        XCTAssertNil(targets.contents("b"))
        XCTAssertFalse(first.isCurrent)
        XCTAssertTrue(contents.allSatisfy { !$0.isCurrent })
    }

    private func press(_ page: LoomApplicationPage, _ steps: [(PlatformEventKind, CGFloat)], _ modifiers: PlatformModifierFlags = []) throws {
        let view = try XCTUnwrap(page.platformView), frame = try XCTUnwrap(view.pageRect(id: "avatar")), window = try XCTUnwrap(window)
        for (kind, offset) in steps {
            view.deliver(window.mouseEvent(kind, at: view.convert(CGPoint(x: frame.midX + offset, y: frame.midY), to: nil), modifiers: modifiers))
        }
    }

    private func draggable() throws -> (LoomApplicationPage, ChatListFolderLoomPointer, () -> (starts: Int, cancels: Int), (Bool) -> Void) {
        let page = try page("state clicks = 0\nRect().frame(width: 50, height: 50).background(.accent).id(\"avatar\").onTap { clicks = clicks + 1 }")
        let surface = try XCTUnwrap(ChatListFolderLoomSurface(view: page.platformView, id: "avatar")), pointer = ChatListFolderLoomPointer()
        var counts = (starts: 0, cancels: 0), eligible = true
        pointer.candidate = { _ in .init(avatar: surface, decorations: [], eligible: { eligible }, begin: { _, _ in
            counts.starts += 1
            return .init(cancel: { counts.cancels += 1 }, isPresenting: { true })
        }) }
        pointer.follow(page.platformView)
        return (page, pointer, { counts }, { eligible = $0 })
    }

    func testModifiersAndAChatThatLeavesStartNoDrag() throws {
        let (page, _, counts, allow) = try draggable()
        for modifiers: PlatformModifierFlags in [.command, .shift, .control, .option] {
            try press(page, [(.mouseDown, 0), (.mouseDragged, 10), (.mouseUp, 10)], modifiers)
        }
        try press(page, [(.mouseDown, 0)])
        allow(false)
        try press(page, [(.mouseDragged, 10), (.mouseUp, 10)])
        XCTAssertEqual(counts().starts, 0)
    }

    func testAClickAndAFivePointDragAreExclusive() throws {
        let (page, pointer, counts, _) = try draggable()
        try press(page, [(.mouseDown, 0), (.mouseDragged, 4), (.mouseUp, 0)])
        XCTAssertEqual(page.value(of: "clicks")?.asInt, 1)
        XCTAssertEqual(counts().starts, 0)
        try press(page, [(.mouseDown, 0), (.mouseDragged, 5), (.mouseDragged, 9), (.mouseUp, 0)])
        XCTAssertEqual(page.value(of: "clicks")?.asInt, 1)
        XCTAssertEqual(counts().starts, 1)
        pointer.invalidate()
        XCTAssertEqual(counts().cancels, 1)
    }
}
