import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasIndentTests: XCTestCase {
    func canvas() -> DocumentCanvasSession {
        makeCanvas([para("li", "Item", list: ListMembership(marker: .bullet)), para("pl", "Plain")], width: 320, height: 600)
    }
    func level(_ v: DocumentCanvasSession, _ id: String) -> Int? {
        for b in v.currentBlocks() { if case .paragraph(let p) = b, p.id == BlockID(id) { return p.list?.level } }
        return nil
    }
    func caretIn(_ v: DocumentCanvasSession, _ id: String) {
        let r = v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
        v.anchor = r.globalStart; v.head = r.globalStart
    }

    func test_indentAndOutdent_clampListLevelsAndSkipPlainParagraphs() {
        let v = canvas()
        for (id, indents, outdents, expected) in [("li", 1, 0, 1), ("li", 1, 0, 2), ("li", 0, 1, 1), ("li", 0, 2, 0), ("li", 12, 0, 8),
                                                  ("pl", 1, 0, nil), ("pl", 0, 1, nil)] as [(String, Int, Int, Int?)] {
            for _ in 0 ..< indents { caretIn(v, id); v.indent() }
            for _ in 0 ..< outdents { caretIn(v, id); v.outdent() }
            XCTAssertEqual(level(v, id), expected)
        }
    }

    func test_indent_isUndoable() {
        let v = canvas()
        caretIn(v, "li")
        let um = withUndo(v) { v.indent() }
        XCTAssertEqual(level(v, "li"), 1)
        um.undo()
        XCTAssertEqual(level(v, "li"), 0)
    }

    func test_indent_multiParagraphSelection_bumpsAllTouchedListItems() {
        let v = makeCanvas([
            para("a", "One", list: ListMembership(marker: .bullet)), para("b", "Two", list: ListMembership(marker: .bullet))
        ], width: 320, height: 600)
        let a = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("a")) }!
        let b = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("b")) }!
        v.anchor = a.globalStart; v.head = b.globalStart + b.length
        v.indent()
        XCTAssertEqual(level(v, "a"), 1)
        XCTAssertEqual(level(v, "b"), 1)
    }

    func test_indentAndOutdent_preserveChecklistCheckedState() {
        let v = makeCanvas([para("c", "Done", list: ListMembership(marker: .checklist, level: 0, checked: true))], width: 320, height: 200)
        caretIn(v, "c")
        v.indent()
        XCTAssertEqual(v.currentParagraphs()[0].list?.level, 1)
        XCTAssertEqual(v.currentParagraphs()[0].list?.checked, true)
        v.outdent()
        XCTAssertEqual(v.currentParagraphs()[0].list?.level, 0)
        XCTAssertEqual(v.currentParagraphs()[0].list?.checked, true)
    }
}
