import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasChecklistTests: AppKitTestCase {
    private func seeded() -> DocumentCanvasSession {
        host([ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "task one")])]).0
    }

    func test_listNumbering_checklistGlyphs() {
        let unchecked = ParagraphBlock(id: BlockID("u"), list: ListMembership(marker: .checklist, checked: false))
        let checked = ParagraphBlock(id: BlockID("c"), list: ListMembership(marker: .checklist, checked: true))
        let labels = ListNumbering.labels(for: [unchecked, checked])
        XCTAssertEqual(labels[BlockID("u")], "☐", "unchecked → empty box glyph")
        XCTAssertEqual(labels[BlockID("c")], "☑", "checked → ticked box glyph")
    }

    func test_tapInsideCheckbox_resolvesChecklistBox() throws {
        let v = seeded()
        v.setCaret(global: v.boxes[0].textStart + 2)
        v.setList(.checklist)
        let area = try XCTUnwrap(v.decorationFrame("hit", of: v.boxes[0]))
        XCTAssertEqual(area.width, StyleSheet.checkboxSize + 8, "the box and 4 points around it take the click")
        XCTAssertNotNil(v.checklistBox(atCanvasPoint: CGPoint(x: area.midX, y: area.midY)), "tapping the box resolves its item")
        XCTAssertNil(v.checklistBox(atCanvasPoint: CGPoint(x: area.maxX + 100, y: area.midY)), "tapping far away resolves nothing")
        v.setList(.bullet)
        XCTAssertNil(v.checklistBox(atCanvasPoint: CGPoint(x: area.midX, y: area.midY)), "bullets have no box to tap")
    }

    func test_checklistMembership_codableRoundTrips() throws {
        let m = ListMembership(marker: .checklist, level: 1, checked: true)
        let back = try JSONDecoder().decode(ListMembership.self, from: try JSONEncoder().encode(m))
        XCTAssertEqual(back, m, "the new checked field round-trips (and is omitted/nil for bullet/ordered)")
    }
}
