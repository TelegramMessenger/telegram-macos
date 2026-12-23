import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasSelectionMenuTests: XCTestCase {
    func canvas() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("h"), runs: [TextRun(text: "Hello world")])),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])])),
        ], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        return v
    }
    func region(_ v: DocumentCanvasSession, _ id: String) -> LeafTextRegion {
        v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    }

    func test_selectWord_atCaret_selectsWord() {
        let v = canvas()
        let r = region(v, "h"); v.selectWord(at: r.globalStart + 2)
        XCTAssertEqual(v.selFrom, r.globalStart + 0)
        XCTAssertEqual(v.selTo, r.globalStart + 5)
    }
    func test_selectWord_insideCell() {
        let v = canvas()
        let a = region(v, "ap")
        v.selectWord(at: a.globalStart + 1)
        XCTAssertEqual(v.selFrom, a.globalStart)
        XCTAssertEqual(v.selTo, a.globalStart + 5)
    }
    func test_selectParagraph_selectsWholeRegion() {
        let v = canvas()
        let r = region(v, "h"); v.selectParagraph(at: r.globalStart + 4)
        XCTAssertEqual(v.selFrom, r.globalStart)
        XCTAssertEqual(v.selTo, r.globalStart + r.length)
    }

    func test_selectAllText_selectsRenderableBounds() {
        let v = canvas()
        v.selectAllText()
        XCTAssertEqual(v.selFrom, v.boxes.first?.nodeStart)
        XCTAssertEqual(v.selTo, v.lastRenderableGlobal())
        XCTAssertLessThan(v.selFrom, v.selTo)
    }
    func test_selectWordParagraph_atImageGap_isNoOp() throws {
        let v = DocumentCanvasSession()
        v.setModelBlocks([
            .core(.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hi")]))),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x")),
        ], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        let gap = try XCTUnwrap(v.boxes.first { $0 is MediaBlockBox }).nodeStart
        v.anchor = gap; v.head = gap
        v.selectWord(at: gap)
        XCTAssertEqual(v.selFrom, gap); XCTAssertEqual(v.selTo, gap)
        v.selectParagraph(at: gap)
        XCTAssertEqual(v.selFrom, gap); XCTAssertEqual(v.selTo, gap)
    }

    func test_selectAllText_emptyDocument_doesNotCrashAndCollapses() {
        let v = DocumentCanvasSession()
        v.setBlocks([], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        v.selectAllText()
        XCTAssertEqual(v.selFrom, v.selTo)
    }

}

@available(macOS 12, *)
final class CanvasEditMenuActionTests: AppKitTestCase {
    private let click = CGPoint(x: 31, y: 47)

    private func openMenu(_ canvas: DocumentCanvasSession) throws -> (String) -> Void {
        canvas.pasteboard = FakePasteboard()
        var pick: ((String) -> Void)?
        canvas.menuPresenter = { pick = $0.pick }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: click, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        canvas.presentContextMenu(for: event)
        return try XCTUnwrap(pick)
    }

    func testActionsUseCurrentSelectionAndWindowButKeepTheOriginalClickForSharing() throws {
        let canvas = makeCanvas([para("p", "Hello world")])
        let first = hostInWindow(canvas)
        let start = try XCTUnwrap(canvas.allLeafRegions().first).globalStart
        canvas.anchor = start
        canvas.head = start + 5
        var definitions: [(String, CGPoint, AnyObject)] = []
        var shares: [(String, CGPoint, AnyObject)] = []
        canvas.selectionActions.lookUp = { definitions.append(($0, $1, $2)) }
        canvas.selectionActions.share = { shares.append(($0, $1, $2)) }

        func check(_ pick: (String) -> Void, text: String, from: Int, window: NSWindow) throws {
            let rect = canvas.caretRect(forGlobal: from)
            let corner = CGPoint(x: rect.minX, y: rect.maxY)
            let content = try XCTUnwrap(window.contentView)
            let expected = canvas.view.convert(corner, to: content)
            pick("lookUp")
            XCTAssertEqual(definitions.count, 1)
            XCTAssertTrue(shares.isEmpty)
            let definition = try XCTUnwrap(definitions.first)
            XCTAssertEqual(definition.0, text)
            XCTAssertEqual(content.convert(definition.1, from: nil), expected)
            XCTAssertTrue(definition.2 === window)
            pick("share")
            XCTAssertEqual(shares.count, 1)
            XCTAssertEqual(definitions.count, 1)
            let share = try XCTUnwrap(shares.first)
            XCTAssertEqual(share.0, text)
            XCTAssertEqual(share.1, click)
            XCTAssertTrue(share.2 === window)
            definitions.removeAll()
            shares.removeAll()
        }

        try check(openMenu(canvas), text: "Hello", from: start, window: first)
        let pick = try openMenu(canvas)
        let second = hostInWindow(canvas)
        second.contentView?.setBoundsOrigin(CGPoint(x: 7, y: 13))
        canvas.view.setFrameOrigin(CGPoint(x: 40, y: 60))
        canvas.anchor = start + 11
        canvas.head = start + 6
        try check(pick, text: "world", from: start + 6, window: second)
    }

    func testActionsIgnoreEmptyTextAndDetachedCanvas() throws {
        let canvas = DocumentCanvasSession()
        let photo = MediaBlock(id: BlockID("photo"), kind: .image, mediaID: "x", caption: [TextRun(text: "caption")])
        canvas.setModelBlocks([.core(para("p", "Hello")), .media(photo)], width: 320)
        let window = hostInWindow(canvas)
        let start = try XCTUnwrap(canvas.allLeafRegions().first).globalStart
        canvas.selectionActions.lookUp = { _, _, _ in XCTFail("Unexpected definition") }
        canvas.selectionActions.share = { _, _, _ in XCTFail("Unexpected share") }
        canvas.anchor = start
        canvas.head = start + 5
        let pick = try openMenu(canvas)
        canvas.setCaret(global: start)
        pick("lookUp")
        pick("share")
        canvas.selectMediaBlock(id: photo.id)
        XCTAssertLessThan(canvas.selFrom, canvas.selTo)
        XCTAssertEqual(canvas.text(inGlobalRange: canvas.selFrom, canvas.selTo), "")
        XCTAssertTrue(canvas.window === window)
        pick("lookUp")
        pick("share")
        canvas.anchor = start
        canvas.head = start + 5
        canvas.view.removeFromSuperview()
        XCTAssertNil(canvas.window)
        pick("lookUp")
        pick("share")
    }
}
