#if os(macOS)
import AppKit
#else
import Foundation
#endif
import LoomCore
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasPullQuoteInputTests: AppKitTestCase {
    private func canvas(body: String = "Quote", author: String = "", underlineAuthor: Bool = false, host: Bool = false) -> (DocumentCanvasSession, PullQuoteBox) {
        let aAttrs = underlineAuthor ? CharacterAttributes(underline: true) : CharacterAttributes()
        let q = PullQuote(id: BlockID("q"),
                          runs: body.isEmpty ? [] : [TextRun(text: body)],
                          author: author.isEmpty ? [] : [TextRun(text: author, attributes: aAttrs)])
        let c = makeCanvas([.pullQuote(q)], width: 400, host: host)
        return (c, c.boxes[0] as! PullQuoteBox)
    }

    private func currentQuote(_ c: DocumentCanvasSession) throws -> PullQuote {
        try XCTUnwrap(c.currentBlocks().compactMap { if case let .pullQuote(q) = $0 { return q }; return nil }.first)
    }

    func test_emptyPullQuote_caretStyleAndBackspace() throws {
        let v = makeCanvas([para("a")], width: 400, host: true)
        v.setCaret(global: v.boxes[0].textStart)
        v.makePullQuote()
        v.layoutSubtreeIfNeeded()
        let pq = try XCTUnwrap(v.boxes[0] as? PullQuoteBox)
        XCTAssertEqual(v.caretRect(forGlobal: v.head).minX, pq.frame.midX, accuracy: 1)
        XCTAssertFalse(pq.shouldShowAuthor)
        XCTAssertEqual(pq.nodeSize, pq.textLength + 2)

        v.view.insertText("q", replacementRange: NSRange(location: NSNotFound, length: 0))
        let attrs = pq.layout.attributedString.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(pq.layout.attributedString.string, "q")
        XCTAssertTrue(LoomFont.stored(attrs[.font])?.isItalic == true)
        #if os(macOS)
        XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)
        #else
        XCTAssertNotNil(attrs[.paragraphStyle])
        XCTAssertEqual(pq.mapper.styleSheet.paragraphStyle(for: .pullQuote, attributes: .default).alignment, .center)
        #endif

        let v2 = makeCanvas([para("a")], width: 400, host: true)
        v2.setCaret(global: v2.boxes[0].textStart)
        v2.makePullQuote()
        v2.performDeleteBackward()
        XCTAssertEqual(v2.boxes.count, 1)
        let p = try XCTUnwrap(v2.boxes[0] as? BlockBox)
        XCTAssertEqual(p.textLength, 0)
        XCTAssertEqual(p.style, .body)
    }

    func test_authorRenderingRegionsHitTestTypingAndBackspace() throws {
        let (v, pq) = canvas(body: "Few understood", author: "Ada", host: true)
        guard case let .pullQuote(model) = pq.currentBlock(), let a = model.author.first else { return XCTFail() }
        XCTAssertEqual(a.text, "Ada")
        XCTAssertFalse(a.attributes.bold || a.attributes.italic || a.attributes.foreground != nil)

        let attrs = pq.authorLayout.attributedString.attributes(at: 0, effectiveRange: nil)
        let font = LoomFont.stored(attrs[.font])
        XCTAssertTrue(font?.isBold == true)
        XCTAssertTrue(font?.isItalic == true)
        #if os(macOS)
        XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)
        #else
        XCTAssertNotNil(attrs[.paragraphStyle])
        XCTAssertEqual(pq.mapper.styleSheet.paragraphStyle(for: .caption, attributes: ParagraphAttributes(alignment: .center)).alignment, .center)
        #endif

        let authorRegions = v.allLeafRegions().filter { if case .quoteAuthor = $0.ref { return true }; return false }
        XCTAssertEqual(authorRegions.count, 1)
        XCTAssertEqual(authorRegions.first?.globalStart, pq.authorRegionStart)
        XCTAssertEqual(authorRegions.first?.length, 3)
        XCTAssertEqual(pq.nodeSize, pq.textLength + pq.authorLength + 4)

        let pos = pq.closestPosition(toCanvasPoint: CGPoint(x: pq.authorOrigin.x + 2, y: pq.authorOrigin.y + 2))
        XCTAssertGreaterThanOrEqual(pos, pq.authorRegionStart)
        XCTAssertEqual(v.leafRegion(containingGlobal: pos)?.region.ref, .quoteAuthor(BlockID("q")))

        v.setCaret(global: pq.authorRegionStart + 1)
        XCTAssertEqual(v.caretRect(forGlobal: v.head), pq.authorLayout.caretRect(atOffset: 1).offsetBy(dx: pq.authorOrigin.x, dy: pq.authorOrigin.y))

        v.setCaret(global: pq.authorRegionStart + 3)
        v.performDeleteBackward()
        XCTAssertEqual(pq.authorLayout.attributedString.string, "Ad")
        XCTAssertEqual(pq.layout.attributedString.string, "Few understood")
        v.setCaret(global: pq.authorRegionStart)
        v.performDeleteBackward()
        XCTAssertEqual(pq.authorLayout.attributedString.string, "Ad")

        let (vEmpty, pqEmpty) = canvas(body: "Quote", author: "", host: true)
        XCTAssertTrue(pqEmpty.shouldShowAuthor)
        vEmpty.setCaret(global: pqEmpty.authorRegionStart)
        let caret = vEmpty.caretRect(forGlobal: vEmpty.head)
        XCTAssertEqual(caret.minX, pqEmpty.frame.midX, accuracy: 0.5)
        XCTAssertEqual(caret.minY, pqEmpty.authorOrigin.y, accuracy: 0.5)
        XCTAssertGreaterThan(caret.height, 0)
        XCTAssertNil(vEmpty.activeStack(at: vEmpty.head))
        vEmpty.view.insertText("Ada", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(pqEmpty.authorLayout.attributedString.string, "Ada")
        XCTAssertEqual(pqEmpty.layout.attributedString.string, "Quote")
    }

    func test_typingAcrossTwoAuthorLinesReplacesSelectionAndUndoes() throws {
        let view = makeCanvas([
            .pullQuote(PullQuote(id: BlockID("q1"), runs: [TextRun(text: "First")], author: [TextRun(text: "Ada")])),
            para("p", "middle"),
            .pullQuote(PullQuote(id: BlockID("q2"), runs: [TextRun(text: "Second")], author: [TextRun(text: "Grace")]))
        ], width: 400)
        let first = try XCTUnwrap(view.boxes[0] as? PullQuoteBox)
        let last = try XCTUnwrap(view.boxes[2] as? PullQuoteBox)
        let start = first.authorRegionStart + 1, end = last.authorRegionStart + 2
        view.selectedGlobalRange = (end, start)
        let original = view.currentModelBlocks()
        let undo = withUndo(view) {
            view.view.insertText("😀", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        XCTAssertEqual(first.layout.attributedString.string, "First")
        XCTAssertEqual(first.authorLayout.attributedString.string, "A😀")
        XCTAssertEqual(view.boxes[1].textLength, 0)
        XCTAssertEqual(last.layout.attributedString.string, "")
        XCTAssertEqual(last.authorLayout.attributedString.string, "ace")
        XCTAssertEqual(view.view.selectedRange(), NSMakeRange(start + 2, 0))
        undo.undo()
        XCTAssertEqual(view.currentModelBlocks(), original)
        XCTAssertEqual(view.anchor, end)
        XCTAssertEqual(view.head, start)
    }

    func test_returnPathsInQuoteBodyAndSelectionAndDoubleReturn() throws {
        var triggers: [(DocumentCanvasSession) -> Void] = [
            { pressReturn($0, keyCode: 36) },
            { pressReturn($0, keyCode: 76) },
            { $0.insertNewline(nil) },
        ]
        #if os(macOS)
        triggers.append { $0.view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        #endif
        for (offset, expected) in [(0, "\nQuote"), (2, "Qu\note"), (5, "Quote\n")] {
            for trigger in triggers {
                let (c, q) = canvas(author: "Ada")
                c.setCaret(global: q.textStart + offset)
                trigger(c)
                XCTAssertEqual(q.layout.attributedString.string, expected)
                XCTAssertEqual(q.authorLayout.attributedString.string, "Ada")
                XCTAssertEqual(c.head, q.textStart + offset + 1)
                XCTAssertEqual(c.boxes.count, 1)
            }
        }
        for trigger in triggers.prefix(3) {
            let (c, q) = canvas(author: "Ada")
            c.selectedGlobalRange = (q.textStart + 4, q.textStart + 1)
            trigger(c)
            XCTAssertEqual(q.layout.attributedString.string, "Q\ne")
            XCTAssertEqual(q.authorLayout.attributedString.string, "Ada")
            XCTAssertEqual(c.anchor, q.textStart + 2)
            XCTAssertEqual(c.head, q.textStart + 2)

            let (c2, q2) = canvas(author: "Ada")
            c2.setCaret(global: q2.textStart + q2.textLength)
            trigger(c2); trigger(c2)
            XCTAssertEqual(q2.layout.attributedString.string, "Quote")
            XCTAssertEqual(q2.authorLayout.attributedString.string, "Ada")
            XCTAssertEqual(c2.boxes.count, 2)
            XCTAssertTrue(c2.boxes.last is BlockBox)
            XCTAssertEqual(c2.head, c2.boxes.last?.textStart)
        }
    }

    func test_returnAtQuoteEndMovesCaretAndUndoesAndRespectsHostHook() throws {
        let (c, q) = canvas(author: "Ada")
        c.setCaret(global: q.textStart + q.textLength)
        let beforeCaret = c.caretRect(forGlobal: c.head)
        pressReturn(c); c.layoutSubtreeIfNeeded()
        let afterCaret = c.caretRect(forGlobal: c.head)
        XCTAssertGreaterThan(afterCaret.minY, beforeCaret.minY + 1)
        XCTAssertLessThan(afterCaret.minY, q.authorOrigin.y)
        #if os(macOS)
        XCTAssertEqual(afterCaret.minX, q.frame.midX, accuracy: 0.5)
        #endif

        for viaSelector in [false, true] {
            let (c, q) = canvas(author: "Ada")
            c.setCaret(global: q.textStart + q.textLength)
            let before = c.currentModelBlocks(), beforeHead = c.head
            let undo = withUndo(c) { if viaSelector { c.insertNewline(nil) } else { pressReturn(c) } }
            let after = c.currentModelBlocks()
            undo.undo()
            XCTAssertEqual(c.currentModelBlocks(), before)
            XCTAssertEqual(c.head, beforeHead)
            undo.redo()
            XCTAssertEqual(c.currentModelBlocks(), after)
            _ = withUndo(c) { c.commitText("Next") }
            XCTAssertEqual(c.boxes.first?.textLayout.attributedString.string, "Quote\nNext")
        }

        for consumed in [true, false] {
            let (c, q) = canvas(author: "Ada")
            c.setCaret(global: q.textStart + 2)
            var count = 0
            c.onReturnKey = { count += 1; return consumed }
            c.insertNewline(nil)
            XCTAssertEqual(count, 1)
            XCTAssertEqual(q.layout.attributedString.string, consumed ? "Quote" : "Qu\note")
        }
    }

    func test_authorOnlyQuoteReturnAndEmptyQuoteAndNestedAndResize() throws {
        for viaSelector in [false, true] {
            let (c, _) = canvas(body: "", author: "Ada Lovelace", underlineAuthor: true)
            c.setCaret(global: c.boxes[0].textStart)
            let before = c.currentModelBlocks(), beforeHead = c.head
            let undo = withUndo(c) { if viaSelector { c.insertNewline(nil) } else { pressReturn(c) } }
            XCTAssertEqual(c.boxes.count, 2)
            XCTAssertTrue(c.boxes.first is PullQuoteBox)
            let p = try XCTUnwrap(c.boxes.last as? BlockBox)
            XCTAssertEqual(p.style, .body)
            XCTAssertEqual(p.textLength, 0)
            XCTAssertEqual(c.head, p.textStart)
            let after = c.currentModelBlocks()
            undo.undo()
            XCTAssertEqual(c.currentModelBlocks(), before)
            XCTAssertEqual(c.head, beforeHead)
            undo.redo()
            XCTAssertEqual(c.currentModelBlocks(), after)

            let (empty, eq) = canvas(body: "", author: "")
            empty.setCaret(global: eq.textStart)
            if viaSelector { empty.insertNewline(nil) } else { pressReturn(empty) }
            XCTAssertEqual(empty.boxes.count, 1)
            XCTAssertTrue(empty.boxes.first is BlockBox)
        }

        for (body, author, setup): (String, String, (DocumentCanvasSession) -> Void) in [
            ("\n", "Ada Lovelace", { $0.setCaret(global: $0.boxes[0].textStart + 1) }),
            ("Quote", "Ada Lovelace", { $0.selectedGlobalRange = ($0.boxes[0].textStart, $0.boxes[0].textStart + $0.boxes[0].textLength); $0.commitText("") }),
            ("", " ", { $0.setCaret(global: $0.boxes[0].textStart) }),
        ] {
            let (c, _) = canvas(body: body, author: author, underlineAuthor: true)
            let before = try currentQuote(c)
            setup(c)
            c.insertNewline(nil)
            let after = try currentQuote(c)
            XCTAssertEqual(after.id, before.id)
            XCTAssertEqual(after.author, before.author)
            XCTAssertTrue(after.text.isEmpty)
        }

        let (cShift, _) = canvas(body: "", author: "Ada Lovelace", underlineAuthor: true)
        cShift.setCaret(global: cShift.boxes[0].textStart)
        let beforeShift = try currentQuote(cShift)
        pressReturn(cShift, shift: true)
        XCTAssertEqual(try currentQuote(cShift), beforeShift)
        XCTAssertEqual(cShift.boxes.count, 2)

        let (cResize, qResize) = canvas(author: "Ada")
        cResize.selectedGlobalRange = (qResize.authorRegionStart, qResize.authorRegionStart + qResize.authorLength)
        cResize.commitText("")
        for width: CGFloat in [280, 700] {
            cResize.frame.size.width = width; cResize.setParagraphsWidthIfNeeded(width); cResize.layoutSubtreeIfNeeded()
            XCTAssertEqual(cResize.caretRect(forGlobal: cResize.head).minX, qResize.frame.midX, accuracy: 0.5)
        }
        cResize.commitText("A")
        XCTAssertEqual(qResize.authorLayout.attributedString.string, "A")

        let (cNest, orig) = canvas(author: "Ada")
        cNest.setBlocks([.blockQuote(BlockQuote(id: BlockID("outer"), children: [orig.currentBlock()], collapsed: false))], width: 400)
        cNest.layoutSubtreeIfNeeded()
        let outer = try XCTUnwrap(cNest.boxes.first as? BlockQuoteBox)
        let nested = try XCTUnwrap(outer.children.boxes.first as? PullQuoteBox)
        cNest.setCaret(global: nested.textStart + 2)
        cNest.insertNewline(nil)
        XCTAssertEqual(nested.layout.attributedString.string, "Qu\note")
        XCTAssertEqual(outer.children.boxes.count, 1)
    }

    func test_authorReturn_routingIsUnchanged() {
        for keyCode: UInt16 in [36, 76] {
            let (c, q) = canvas(author: "Ada")
            c.setCaret(global: q.authorRegionStart + 1)
            pressReturn(c, keyCode: keyCode)
            XCTAssertEqual(q.authorLayout.attributedString.string, "A\nda")
            XCTAssertEqual(q.layout.attributedString.string, "Quote")
        }
        let (c, q) = canvas(author: "Ada")
        c.setCaret(global: q.authorRegionStart + 1)
        c.insertNewline(nil)
        XCTAssertEqual(q.authorLayout.attributedString.string, "Ada")
    }

    func test_paragraphReturn_routingIsUnchanged() {
        for viaSelector in [false, true] {
            let c = makeCanvas([para("p", "Body")], width: 400)
            c.setCaret(global: c.boxes[0].textStart + 2)
            if viaSelector { c.insertNewline(nil) } else { pressReturn(c) }
            XCTAssertEqual(c.currentParagraphs().map(\.text), viaSelector ? ["Bo", "dy"] : ["Bo\ndy"])
        }
    }

    func test_codeReturn_routingIsUnchanged() {
        for viaSelector in [false, true] {
            let c = makeCanvas([codeBlock("c", language: "swift", "code")], width: 400)
            let code = c.boxes[0]
            c.setCaret(global: code.textStart + 2)
            if viaSelector { c.insertNewline(nil) } else { pressReturn(c) }
            XCTAssertEqual(code.textLayout.attributedString.string, viaSelector ? "code" : "co\nde")
        }
    }

    func test_shiftReturn_leavesQuoteWithoutChangingAuthor() {
        let (c, q) = canvas(author: "Ada")
        c.setCaret(global: q.textStart + 2)
        pressReturn(c, shift: true)
        XCTAssertEqual(q.layout.attributedString.string, "Quote")
        XCTAssertEqual(q.authorLayout.attributedString.string, "Ada")
        XCTAssertEqual(c.boxes.count, 2)
        XCTAssertTrue(c.boxes.last is BlockBox)
        XCTAssertEqual(c.head, c.boxes.last?.textStart)
    }
}
