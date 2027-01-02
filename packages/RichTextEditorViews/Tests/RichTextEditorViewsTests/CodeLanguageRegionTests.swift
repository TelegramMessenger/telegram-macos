import XCTest
import Foundation
import LoomCore
@testable import RichTextEditorViews
@testable import RichTextEditorCore

@available(macOS 12, *)
final class CodeLanguageRegionTests: AppKitTestCase {
    private func makeBox(language: String?, code: String, width: CGFloat = 300) -> CodeBlockBox {
        let box = CodeBlockBox(code: CodeBlock(id: BlockID("c"), language: language, runs: [TextRun(text: code)]),
                               mapper: AttributedStringMapper(), width: width)
        box.frame = CGRect(x: 0, y: 0, width: width, height: box.height)
        return box
    }

    private func codeBox(_ box: any CanvasBlock) -> CodeBlockBox { box as! CodeBlockBox }

    private func paragraphText(_ box: any CanvasBlock) -> String {
        (box as! BlockBox).currentParagraph().runs.map(\.text).joined()
    }

    func test_boxGeometryRegionsFontAndResolverAlignment() {
        let box = makeBox(language: "Swift", code: "ab")
        box.nodeStart = 0
        XCTAssertEqual(box.nodeSize, DocumentTree.documentSize(Document(blocks: [box.currentBlock()])))
        XCTAssertEqual(box.textLength, 2)
        let regions = box.leafRegions()
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].ref, .codeLanguage(BlockID("c")))
        XCTAssertEqual(regions[0].globalStart, 1)
        XCTAssertEqual(regions[0].length, 5)
        XCTAssertEqual(regions[1].ref, .code(BlockID("c")))
        XCTAssertEqual(regions[1].globalStart, box.textStart)
        let font = LoomFont.attribute(box.languageLayout.attributedString.attribute(.font, at: 0, effectiveRange: nil))
        XCTAssertTrue(font?.isBold == true)
        XCTAssertEqual(box.currentCode().language, "Swift")
        XCTAssertNil(makeBox(language: "  ", code: "ab").currentCode().language)

        let empty = makeBox(language: nil, code: "ab")
        XCTAssertEqual(empty.height, box.height, accuracy: 0.5)
        XCTAssertGreaterThan(empty.languageLineExtent, CodeBlockBox.languageSpacing)
        XCTAssertEqual(empty.textOrigin.y - empty.frame.minY, BlockBox.defaultVerticalInset + empty.languageLineExtent, accuracy: 0.01)

        XCTAssertLessThan(box.closestPosition(toCanvasPoint: CGPoint(x: box.languageOrigin.x + 1, y: box.languageOrigin.y + 1)), box.textStart)
        XCTAssertGreaterThanOrEqual(box.closestPosition(toCanvasPoint: CGPoint(x: box.textOrigin.x + 1, y: box.textOrigin.y + 1)), box.textStart)

        let doc = Document(blocks: [para("p", "before"), codeBlock("c", language: "swift", "let x = 1")])
        let v = makeCanvas(doc.blocks)
        let tree = DocumentTree.build(from: doc)
        XCTAssertEqual(v.documentSize, DocumentTree.documentSize(doc))
        let cb = codeBox(v.boxes[1])
        XCTAssertEqual(cb.textStart, PositionResolver.globalPosition(of: .code(BlockID("c")), offset: 0, in: tree))
        XCTAssertEqual(cb.leafRegions()[0].globalStart, PositionResolver.globalPosition(of: .codeLanguage(BlockID("c")), offset: 0, in: tree))
        XCTAssertNil(v.activeStack(at: cb.nodeStart + 2))
        XCTAssertNotNil(v.activeStack(at: cb.textStart + 1))

        let qv = makeCanvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [para("p", "hi")]))])
        XCTAssertNil(qv.activeStack(at: qv.boxes[0].nodeStart))
    }

    func test_typingNewlineReturnAndAttributesInCodeAndLanguage() {
        let v = makeCanvas([codeBlock("c", language: nil, "x")])
        v.setCaret(global: v.boxes[0].nodeStart + 1)
        XCTAssertTrue(v.isCaretInCodeBlock())
        v.commitText("s")
        let box = codeBox(v.boxes[0])
        XCTAssertEqual(LoomFont.attribute(box.languageLayout.attributedString.attribute(.font, at: 0, effectiveRange: nil)),
                       LoomFont.attribute(CodeBlockBox.languageAttributes(appearance: box.mapper.appearance)[.font]))
        v.commitText("h")
        XCTAssertEqual(box.currentCode().language, "sh")
        XCTAssertEqual(box.currentCode().text, "x")

        v.setCaret(global: box.textStart + 1)
        v.commitText("z"); v.commitText("\n")
        XCTAssertEqual(box.currentCode().text, "xz\n")
        XCTAssertEqual(box.currentCode().language, "sh")
        XCTAssertEqual(v.boxes.count, 1)

        v.setCaret(global: box.nodeStart + 2)
        v.insertNewline()
        XCTAssertEqual(v.head, box.textStart)
        XCTAssertEqual(box.currentCode().language, "sh")

        v.setCaret(global: box.textStart)
        v.setCodeBlockLanguage("Swift")
        XCTAssertEqual(v.caretCodeBlockLanguage(), "Swift")
        v.setCaret(global: box.nodeStart + 1)
        v.setCodeBlockLanguage(nil)
        XCTAssertNil(v.caretCodeBlockLanguage())
        XCTAssertNil(box.currentCode().language)

        let v2 = makeCanvas([para("p", "a"), codeBlock("c", language: nil, "x")])
        let next = v2.nextTextPosition(after: v2.boxes[0].textStart + v2.boxes[0].textLength)
        XCTAssertEqual(next, v2.boxes[1].nodeStart + 1)
        XCTAssertLessThan(next, v2.boxes[1].textStart)
    }

    func test_backspaceReplaceToggleAndUndoInLanguage() {
        let vStep = makeCanvas([para("p", "before"), codeBlock("c", language: "swift", "let x = 1")])
        vStep.setCaret(global: vStep.boxes[1].nodeStart + 1)
        vStep.performDeleteBackward()
        XCTAssertEqual(vStep.boxes.count, 2)
        XCTAssertEqual(codeBox(vStep.boxes[1]).currentCode().language, "swift")
        XCTAssertEqual(vStep.head, vStep.boxes[0].textStart + vStep.boxes[0].textLength)

        let vEmpty = makeCanvas([codeBlock("c", language: nil, "")])
        vEmpty.setCaret(global: vEmpty.boxes[0].nodeStart + 1)
        vEmpty.performDeleteBackward()
        if case .paragraph = vEmpty.boxes[0].currentBlock() {} else { XCTFail() }

        let v = makeCanvas([codeBlock("c", language: "swift", "let x = 1")])
        let box = codeBox(v.boxes[0])
        v.setCaret(global: box.nodeStart + 1)
        v.performDeleteBackward()
        XCTAssertEqual(box.currentCode().language, "swift")

        v.setCaret(global: box.nodeStart + 6)
        let um = withUndo(v) { v.performDeleteBackward() }
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().language, "swif")
        um.undo()
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().language, "swift")

        let b2 = codeBox(v.boxes[0])
        v.selectedGlobalRange = (b2.nodeStart + 5, b2.nodeStart + 6)
        v.performDeleteBackward()
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().language, "swif")
        XCTAssertEqual(v.selFrom, v.selTo)

        v.selectedGlobalRange = (b2.nodeStart + 1, b2.nodeStart + 5)
        v.commitText("rb")
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().language, "rb")

        v.replace(globalRange: (b2.nodeStart + 1, b2.nodeStart + 3), withText: "kotlin")
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().language, "kotlin")
        XCTAssertEqual(codeBox(v.boxes[0]).currentCode().text, "let x = 1")

        v.setCaret(global: v.boxes[0].textStart)
        v.makeCodeBlock()
        XCTAssertFalse(v.boxes.contains { if case .code = $0.currentBlock() { return true }; return false })

        let vPara = makeCanvas([para("p", "let x = 1")])
        vPara.setCaret(global: vPara.boxes[0].textStart)
        vPara.makeCodeBlock()
        XCTAssertGreaterThanOrEqual(vPara.head, vPara.boxes[0].textStart)
    }

    func test_formatsLinksAndAtomsAreInertInCodeAndLanguage() {
        let v = makeCanvas([codeBlock("c", language: "swift", "let x")])
        let box = codeBox(v.boxes[0])
        v.selectedGlobalRange = (box.nodeStart + 1, box.nodeStart + 6)
        let before = NSAttributedString(attributedString: box.languageLayout.attributedString)
        v.toggleBold(); v.toggleItalic(); v.toggleUnderline(); v.toggleStrikethrough(); v.toggleSpoiler(); v.toggleInlineCode()
        v.setLink("https://example.org")
        XCTAssertEqual(box.languageLayout.attributedString, before)
        XCTAssertNil(box.languageLayout.attributedString.attribute(.link, at: 0, effectiveRange: nil))

        v.setCaret(global: box.nodeStart + 6)
        v.insertEmoji(id: "1", altText: "🙂"); v.insertFormula(latex: "x^2")
        XCTAssertEqual(box.currentCode().language, "swift")

        v.setCaret(global: box.textStart + 2)
        v.insertEmoji(id: "1", altText: "🙂"); v.insertFormula(latex: "x^2")
        XCTAssertEqual(box.currentCode().text, "let x")

        v.selectedGlobalRange = (box.textStart + 1, box.textStart + 3)
        v.insertFormula(latex: "x^2")
        XCTAssertEqual(box.currentCode().text, "let x")

        let vp = makeCanvas([para("p", "ab")])
        vp.selectedGlobalRange = (vp.boxes[0].textStart, vp.boxes[0].textStart + 2)
        vp.toggleBold()
        XCTAssertTrue(runs(vp, "p").first?.attributes.bold == true)
        vp.setCaret(global: vp.boxes[0].textStart + 1)
        vp.insertEmoji(id: "1", altText: "🙂"); vp.insertFormula(latex: "x^2")
        XCTAssertEqual(vp.boxes[0].textLayout?.attributedString.string, "a\u{FFFC}\u{FFFC}b")
    }

    func test_clipboardCopyCutPasteInLanguageAndCode() {
        let v = makeCanvas([codeBlock("c", language: "swift", "let x = 1"), para("p", "ab")])
        let pb = FakePasteboard()
        v.pasteboard = pb
        let box = codeBox(v.boxes[0])

        v.selectedGlobalRange = (box.nodeStart + 2, box.nodeStart + 4)
        v.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "wi")
        v.cut()
        XCTAssertEqual(pb.string, "wi")
        XCTAssertEqual(box.currentCode().language, "sft")

        v.selectedGlobalRange = (box.nodeStart + 1, box.nodeStart + 4)
        v.cut()
        XCTAssertEqual(pb.string, "sft")
        XCTAssertNil(box.currentCode().language)
        XCTAssertEqual(box.currentCode().text, "let x = 1")
        v.setCaret(global: box.nodeStart + 1)
        v.pasteFromPasteboard()
        XCTAssertEqual(box.currentCode().language, "sft")

        v.selectedGlobalRange = (box.nodeStart + 1, box.nodeStart + 4)
        v.copySelectionToPasteboard()
        v.setCaret(global: v.boxes[1].textStart + 1)
        v.pasteFromPasteboard()
        XCTAssertEqual(v.boxes[1].textLayout?.attributedString.string, "asftb")

        v.selectedGlobalRange = (box.textStart, box.textStart + 3)
        v.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "let")
        XCTAssertNotNil(pb.richFragment)
    }

    func test_selectAllCoveringAndCrossRegionLanguageEdits() {
        for (blocks, codeIdx, insertText) in [
            ([codeBlock("c", language: "swift", "let x = 1")], 0, nil),
            ([codeBlock("c", language: "swift", "let x = 1")], 0, "z"),
            ([para("p", "before"), codeBlock("c", language: "swift", "let x = 1")], 1, nil),
            ([codeBlock("c", language: "swift", "let x = 1"), para("p", "after")], 0, nil),
            ([para("p", "before"), codeBlock("c", language: "swift", "let x = 1")], 1, "Z"),
        ] as [([Block], Int, String?)] {
            let v = makeCanvas(blocks, width: 400)
            v.selectAllText()
            if let insertText { v.commitText(insertText) } else { v.performDeleteBackward() }
            XCTAssertNil(codeBox(v.boxes[codeIdx]).currentCode().language)
        }

        let vCover = makeCanvas([para("p1", "before"), codeBlock("c", language: "swift", "let x = 1"), para("p2", "after")])
        vCover.selectedGlobalRange = (vCover.boxes[0].textStart + vCover.boxes[0].textLength, vCover.boxes[2].textStart)
        vCover.performDeleteBackward()
        XCTAssertFalse(vCover.boxes.contains { if case .code = $0.currentBlock() { return true }; return false })

        enum Op { case delete, type, paste }
        for op in [Op.delete, .type, .paste] {
            let suffix = op == .delete ? "" : (op == .type ? "Z" : "P")
            func apply(_ v: DocumentCanvasSession) {
                switch op {
                case .delete: v.performDeleteBackward()
                case .type: v.commitText("Z")
                case .paste:
                    let pb = FakePasteboard(); pb.string = "P"; v.pasteboard = pb; v.pasteFromPasteboard()
                }
            }

            let v1 = makeCanvas([codeBlock("c", language: "swift", "abcd")], width: 400)
            let b1 = codeBox(v1.boxes[0])
            v1.selectedGlobalRange = (b1.nodeStart + 3, b1.textStart + 2)
            apply(v1)
            XCTAssertEqual(b1.currentCode().language, "sw" + suffix)
            XCTAssertEqual(b1.currentCode().text, "cd")
            XCTAssertEqual(v1.selFrom, v1.selTo)

            let v2 = makeCanvas([codeBlock("c", language: "swift", "abc"), para("p", "after")], width: 400)
            let b2 = codeBox(v2.boxes[0])
            v2.selectedGlobalRange = (b2.nodeStart + 4, v2.boxes[1].textStart + 2)
            apply(v2)
            XCTAssertEqual(b2.currentCode().language, "swi" + suffix)
            XCTAssertEqual(b2.currentCode().text, "")
            XCTAssertEqual(paragraphText(v2.boxes[1]), "ter")

            let v3 = makeCanvas([para("p", "before"), codeBlock("c", language: "swift", "let x")], width: 400)
            let b3 = codeBox(v3.boxes[1])
            v3.selectedGlobalRange = (v3.boxes[0].textStart + 3, b3.nodeStart + 4)
            apply(v3)
            XCTAssertEqual(paragraphText(v3.boxes[0]), "bef" + suffix)
            XCTAssertEqual(b3.currentCode().language, "ft")
            XCTAssertEqual(b3.currentCode().text, "let x")
        }

        let vParaCode = makeCanvas([para("p", "before"), codeBlock("c", language: "swift", "let x")], width: 400)
        let bpc = codeBox(vParaCode.boxes[1])
        vParaCode.selectedGlobalRange = (vParaCode.boxes[0].textStart + 3, bpc.textStart + 3)
        vParaCode.performDeleteBackward()
        XCTAssertEqual(paragraphText(vParaCode.boxes[0]), "bef")
        XCTAssertEqual(bpc.currentCode().language, "swift")
        XCTAssertEqual(bpc.currentCode().text, " x")
    }

    func test_nestedLanguageStraddleFlatteningAndMarkedText() {
        for insert in [nil, "Z"] as [String?] {
            let v = makeCanvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [codeBlock("c", language: "swift", "abc")])), para("p", "after")], width: 400)
            let quote = v.boxes[0] as! BlockQuoteBox
            let inner = codeBox(quote.children.boxes[0])
            let langStart = inner.nodeStart + 1
            XCTAssertNil(v.activeStack(at: langStart))
            XCTAssertTrue(v.owningStack(at: langStart + 3) === quote.children)
            XCTAssertFalse(v.sameOwningStack(langStart + 3, v.boxes[1].textStart + 2))
            v.selectedGlobalRange = (langStart + 3, v.boxes[1].textStart + 2)
            if let insert { v.commitText(insert) } else { v.performDeleteBackward() }
            XCTAssertEqual(inner.currentCode().language, "swi" + (insert ?? ""))
            XCTAssertEqual(inner.currentCode().text, "")
            XCTAssertEqual(paragraphText(v.boxes[1]), "ter")
        }

        for sep in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}"] {
            let text = "x" + sep + "y"
            let flat = "x" + String(repeating: " ", count: sep.utf16.count) + "y"
            let v = makeCanvas([codeBlock("c", language: "swift", "abcd")], width: 400)
            let box = codeBox(v.boxes[0])
            let from = box.nodeStart + 3
            v.replace(globalRange: (from, from + 1), withText: text)
            XCTAssertEqual(box.currentCode().language, "sw" + flat + "ft")
            XCTAssertEqual(v.view.selectedRange(), NSMakeRange(from + text.utf16.count, 0))
            v.selectedGlobalRange = (from + text.utf16.count, from)
            v.commitText(text)
            XCTAssertEqual(box.currentCode().language, "sw" + flat + "ft")
            v.setCaret(global: from); v.commitText(text)
            XCTAssertEqual(box.currentCode().language, "sw" + flat + flat + "ft")
            v.replace(globalRange: (from, box.textStart + 2), withText: text)
            XCTAssertEqual(box.currentCode().language, "sw" + flat)
            XCTAssertEqual(box.currentCode().text, "cd")
        }

        let vm = makeCanvas([codeBlock("c", language: "swift", "abcd")], width: 400)
        let bm = codeBox(vm.boxes[0])
        let start = bm.nodeStart + 3
        vm.setCaret(global: start)
        let marked = "x\r\n😀\u{2028}y"
        vm.view.setMarkedText(marked, selectedRange: NSMakeRange(marked.utf16.count, 0), replacementRange: NSMakeRange(NSNotFound, 0))
        XCTAssertEqual(bm.currentCode().language, "swx  😀 yift")
        XCTAssertEqual(vm.view.markedRange(), NSMakeRange(start, marked.utf16.count))
        vm.view.insertText("z", replacementRange: NSMakeRange(NSNotFound, 0))
        XCTAssertEqual(bm.currentCode().language, "swzift")
        XCTAssertEqual(bm.currentCode().text, "abcd")
    }
}
