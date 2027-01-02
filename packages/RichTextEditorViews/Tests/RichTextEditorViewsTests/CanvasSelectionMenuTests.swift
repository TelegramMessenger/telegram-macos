import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasEditMenuActionTests: AppKitTestCase {
    private let click = CGPoint(x: 31, y: 47)

    private func openMenu(_ canvas: DocumentCanvasSession) throws -> (String) -> Void {
        canvas.pasteboard = FakePasteboard()
        var pick: ((String) -> Void)?
        canvas.menuPresenter = { pick = $0.pick }
        XCTAssertEqual(canvas.view.onHostSecondaryPointer?(pointerEvent(.rightMouseDown, at: click, in: nil), click), true)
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

        func check(_ pick: (String) -> Void, text: String, from: Int, window: TestWindow) throws {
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
        moveContent(of: second, by: CGPoint(x: 7, y: 13))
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
