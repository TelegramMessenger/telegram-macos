import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class GapCursorTests: AppKitTestCase {
    private func canvas() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setModelBlocks([
            .core(.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Above")]))),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x",
                              caption: [TextRun(text: "Cap")])),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 300); v.layoutSubtreeIfNeeded()
        return v
    }

    func testCustomEmojiAtMediaGapCreatesParagraphBeforeTheCaptionedMedia() throws {
        let view = canvas()
        try checkInsertion(view, position: view.boxes[1].nodeStart, paragraphIndex: 1)
    }

    func testCustomEmojiAtButtonCreatesParagraphAfterTheRow() throws {
        let view = DocumentCanvasSession()
        view.setBlocks([.buttonRow(ButtonRowBlock(id: BlockID("buttons")))], width: 300)
        try checkInsertion(view, position: view.boxes[0].nodeStart + 1, paragraphIndex: 1)
    }

    func testFormulaAtMediaGapCreatesParagraphBeforeTheCaptionedMedia() throws {
        let view = canvas()
        try checkInsertion(view, position: view.boxes[1].nodeStart, paragraphIndex: 1, formula: "a+b")
    }

    func testFormulaAtButtonBoundaryCreatesParagraphAfterTheRow() throws {
        let view = DocumentCanvasSession()
        view.setBlocks([.buttonRow(ButtonRowBlock(id: BlockID("buttons")))], width: 300)
        try checkInsertion(view, position: view.boxes[0].nodeStart, paragraphIndex: 1, formula: "a+b")
    }

    private func checkInsertion(_ view: DocumentCanvasSession, position: Int, paragraphIndex: Int, formula: String? = nil) throws {
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        let original = view.currentModelBlocks()
        view.setCaret(global: position)
        manager.beginUndoGrouping()
        if let formula {
            view.insertFormula(latex: formula)
        } else {
            view.insertEmoji(id: "123", altText: "👋")
        }
        manager.endUndoGrouping()
        var result = view.currentModelBlocks()
        XCTAssertEqual(result.count, original.count + 1)
        guard result.count == original.count + 1 else { return }
        result.remove(at: paragraphIndex)
        XCTAssertEqual(result, original)
        let paragraph = try XCTUnwrap(view.boxes[paragraphIndex] as? BlockBox)
        let runs = paragraph.currentParagraph().runs
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs.first?.text, "\u{FFFC}")
        if let formula {
            XCTAssertEqual(runs.first?.attributes.formula, formula)
        } else {
            XCTAssertEqual(runs.first?.attributes.emoji?.id, "123")
            XCTAssertEqual(runs.first?.attributes.emoji?.altText, "👋")
        }
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: paragraph.textStart + 1, length: 0))
        manager.undo()
        XCTAssertEqual(view.currentModelBlocks(), original)
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
    }

    func test_gapPositionIsImageNodeStart_andHasNoTextBox() {
        let v = canvas()
        let img = v.boxes[1]
        XCTAssertNil(v.box(containingGlobal: img.nodeStart))
        XCTAssertTrue(v.isGapPosition(img.nodeStart))
    }

    func test_tapOnImageArea_landsOnGap() throws {
        let v = canvas()
        let img = try XCTUnwrap(v.boxes[1] as? MediaBlockBox)
        let rect = img.mediaAreaFrame
        let p = CGPoint(x: rect.midX, y: rect.midY)
        XCTAssertEqual(v.closestGlobalPosition(to: p), img.nodeStart)
    }

    func test_rightFromEndOfParagraph_landsOnGapBeforeImage() {
        let v = canvas()
        let endOfAbove = v.boxes[0].textStart + v.boxes[0].textLength
        let next = v.nextTextPosition(after: endOfAbove)
        XCTAssertEqual(next, v.boxes[1].nodeStart)
    }

    func test_rightFromGap_landsInCaption() {
        let v = canvas()
        let gap = v.boxes[1].nodeStart
        let next = v.nextTextPosition(after: gap)
        XCTAssertEqual(next, v.boxes[1].textStart)
    }

    func test_leftFromCaptionStart_landsOnGap() {
        let v = canvas()
        let prev = v.prevTextPosition(before: v.boxes[1].textStart)
        XCTAssertEqual(prev, v.boxes[1].nodeStart)
    }

    func test_rightFromLastImageCaptionEnd_staysPut() {
        let v = canvas()
        let end = v.boxes[1].textStart + v.boxes[1].textLength
        let next = v.nextTextPosition(after: end)
        XCTAssertEqual(next, end)
    }

    func test_leftFromGapBeforeFirstImage_returnsDocStart() {
        let v = DocumentCanvasSession()
        v.setModelBlocks([
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x",
                              caption: [TextRun(text: "Cap")])),
            .core(.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "After")]))),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 300); v.layoutSubtreeIfNeeded()
        let prev = v.prevTextPosition(before: v.boxes[0].nodeStart)
        XCTAssertEqual(prev, 0)
    }
}
