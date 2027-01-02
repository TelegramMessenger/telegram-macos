import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasFormulaTests: AppKitTestCase {
    private func paragraphCanvas() -> DocumentCanvasSession {
        let v = makeCanvas([para("p")], width: 400, height: 200, host: true)
        v.setCaret(global: v.boxes[0].textStart)
        return v
    }

    private func formulaRuns(_ v: DocumentCanvasSession) -> [TextRun] {
        guard case .paragraph(let p) = v.currentBlocks()[0] else { return [] }
        return p.runs.filter { $0.attributes.formula != nil }
    }

    func test_delimitersDoNotAutoConvert() {
        for literal in ["$x^2$", "\\(a+b\\)"] {
            let v = paragraphCanvas()
            for ch in literal { v.commitText(String(ch)) }
            XCTAssertTrue(formulaRuns(v).isEmpty)
            guard case .paragraph(let p) = v.currentBlocks()[0] else { return XCTFail() }
            XCTAssertEqual(p.runs.map(\.text).joined(), literal)
        }
        let vp = paragraphCanvas()
        let pb = FakePasteboard(); pb.string = "see $E=mc^2$ now"; vp.pasteboard = pb
        vp.pasteFromPasteboard()
        XCTAssertTrue(formulaRuns(vp).isEmpty)
    }

    func test_insertEditRemoveSelectionClickAndMapperRoundTrip() {
        let v = paragraphCanvas()
        v.insertFormula(latex: "   "); XCTAssertTrue(formulaRuns(v).isEmpty)
        v.insertFormula(latex: "  a+b  ")
        XCTAssertEqual(formulaRuns(v).map(\.attributes.formula), ["a+b"])
        XCTAssertEqual(formulaRuns(v).first?.text, "\u{FFFC}")
        XCTAssertEqual(v.currentFormula(), "a+b")
        v.selectedGlobalRange = (v.head - 1, v.head)
        XCTAssertEqual(v.currentFormula(), "a+b")
        v.insertFormula(latex: "y^3")
        XCTAssertEqual(formulaRuns(v).map(\.attributes.formula), ["y^3"])
        v.insertFormula(latex: "")
        XCTAssertTrue(formulaRuns(v).isEmpty)

        v.commitText("ab")
        XCTAssertNil(v.currentFormula())
        v.selectedGlobalRange = (v.boxes[0].textStart, v.boxes[0].textStart + 2)
        v.insertFormula(latex: "z")
        XCTAssertEqual(formulaRuns(v).map(\.attributes.formula), ["z"])
        v.performDeleteBackward()
        XCTAssertTrue(formulaRuns(v).isEmpty)

        v.insertFormula(latex: "x^2"); v.commitText("abc")
        v.setCaret(global: v.boxes[0].textStart + 4)
        XCTAssertNil(v.currentFormula())
        let a = v.caretRect(forGlobal: v.boxes[0].textStart), b = v.caretRect(forGlobal: v.boxes[0].textStart + 1)
        let mid = CGPoint(x: (a.midX + b.midX) / 2, y: a.midY)
        XCTAssertTrue(v.selectFormula(atCanvasPoint: mid, near: v.closestGlobalPosition(to: mid)))
        XCTAssertTrue((v.selFrom, v.selTo, v.currentFormula()) == (v.boxes[0].textStart, v.boxes[0].textStart + 1, "x^2"))
        let end = v.caretRect(forGlobal: v.boxes[0].textStart + 4)
        let miss = CGPoint(x: end.midX + 1, y: end.midY)
        XCTAssertFalse(v.selectFormula(atCanvasPoint: miss, near: v.closestGlobalPosition(to: miss)))
        v.setCaret(global: v.boxes[0].textStart + 4)
        v.placeCaretForContextClick(at: mid)
        XCTAssertEqual(v.currentFormula(), "x^2")

        let mapper = AttributedStringMapper()
        let p = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "\u{FFFC}", attributes: CharacterAttributes(formula: "a_b"))])
        let attr = mapper.attributedString(for: p)
        let formula = FormulaTextAttachment.attribute(attr.attribute(.attachment, at: 0, effectiveRange: nil))
        XCTAssertNotNil(formula?.attachmentImage)
        XCTAssertGreaterThan(formula?.attachmentBounds(for: [:]).width ?? 0, 5)
        XCTAssertLessThan(formula?.attachmentBounds(for: [:]).minY ?? 0, 0)
        XCTAssertEqual(mapper.runs(from: attr).first?.attributes.formula, "a_b")
    }
}
