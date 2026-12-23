import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasSpanTests: XCTestCase {
    private func canvas(_ texts: [String]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs(texts.enumerated().map {
            ParagraphBlock(id: BlockID("p\($0.offset)"), runs: [TextRun(text: $0.element)])
        }, width: 300)
        return v
    }

    func test_spansMatchCorePositionModel() {
        let v = canvas(["One", "Two", "Three"])
        let doc = Document(blocks: v.currentParagraphs().map { .paragraph($0) })
        let tree = DocumentTree.build(from: doc)
        XCTAssertEqual(v.documentSize, DocumentTree.documentSize(doc))
        for box in v.boxes {
            let expected = PositionResolver.globalPosition(of: .paragraph(box.id), offset: 0, in: tree)
            XCTAssertEqual(box.textStart, expected)
        }
    }

    func testParagraphEditsKeepSpansAndDocumentEndInSync() throws {
        let view = canvas(["A", "👩‍💻", ""])
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager

        func checkSpans() throws {
            let document = Document(blocks: view.currentParagraphs().map { .paragraph($0) })
            let tree = DocumentTree.build(from: document)
            XCTAssertEqual(view.documentSize, DocumentTree.documentSize(document))
            for box in view.boxes {
                XCTAssertEqual(box.textStart, PositionResolver.globalPosition(of: .paragraph(box.id), offset: 0, in: tree))
            }
            let last = try XCTUnwrap(view.boxes.last)
            XCTAssertEqual(last.textStart + last.textLength, view.documentSize - 1)
            XCTAssertLessThanOrEqual(view.head, view.documentSize)
        }

        view.moveCaretToEnd()
        manager.beginUndoGrouping()
        view.commitText("🚉 more")
        manager.endUndoGrouping()
        try checkSpans()
        XCTAssertEqual(view.head, view.documentSize - 1)

        view.selectedGlobalRange = (view.head - 5, view.head)
        manager.beginUndoGrouping()
        view.commitText("!")
        manager.endUndoGrouping()
        try checkSpans()
        manager.undo()
        try checkSpans()
        manager.redo()
        try checkSpans()

        view.setCaret(global: view.boxes[1].textStart)
        manager.beginUndoGrouping()
        view.commitText("earlier")
        manager.endUndoGrouping()
        try checkSpans()
    }

    func testTextAndSelectionGeometryAcrossParagraphsAndSecondaryRegions() {
        let view = DocumentCanvasSession()
        view.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "a😀")])),
            .pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "abc")], author: [TextRun(text: "Ada")])),
            .buttonRow(ButtonRowBlock(id: BlockID("b"))),
            .code(CodeBlock(id: BlockID("c"), language: "swift", runs: [TextRun(text: "x + y")])),
            .paragraph(ParagraphBlock(id: BlockID("end"), runs: [TextRun(text: "fin")]))
        ], width: 320)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
        view.layoutSubtreeIfNeeded()
        let regions = view.allLeafRegions()
        XCTAssertEqual(regions.count, 6)
        let positions = [0, view.documentSize] + regions.flatMap { [$0.globalStart, $0.globalStart + 1, $0.globalStart + $0.length] }
        for from in positions {
            for to in positions where to >= from {
                var text = ""
                var rects: [CGRect] = []
                for region in regions {
                    let start = max(0, from - region.globalStart)
                    let end = min(region.length, to - region.globalStart)
                    guard start < end else { continue }
                    text += (region.layout.attributedString.string as NSString).substring(with: NSRange(location: start, length: end - start))
                    for rect in region.layout.selectionRects(start: start, end: end) {
                        rects.append(rect.offsetBy(dx: region.canvasOrigin.x, dy: region.canvasOrigin.y))
                    }
                }
                XCTAssertEqual(view.text(inGlobalRange: to, from), text)
                XCTAssertEqual(view.selectionRects(globalFrom: from, globalTo: to), rects)
            }
        }
    }

    func test_boxContainingGlobal_roundTrips() {
        let v = canvas(["One", "Two"])
        let (box, local) = v.box(containingGlobal: 7)!
        XCTAssertEqual(box.id, BlockID("p1"))
        XCTAssertEqual(local, 1)
        XCTAssertNil(v.box(containingGlobal: 5))
    }
}
