import AppKit
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasChecklistTests: AppKitTestCase {
    private func seeded() -> (DocumentCanvasSession, NSWindow) {
        let v = DocumentCanvasSession()
        v.setBlocks([.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "task one")]))], width: 400)
        let win = hostInWindow(v); v.layoutSubtreeIfNeeded()
        return (v, win)
    }

    func test_setChecklist_marksItemUnchecked() {
        let (v, _) = seeded()
        v.setCaret(global: v.boxes[0].textStart + 2)
        v.setList(.checklist)
        let box = v.boxes[0] as? BlockBox
        XCTAssertEqual(box?.listMembership?.marker, .checklist)
        XCTAssertEqual(box?.listMembership?.checked, false, "a new checklist item starts unchecked")
    }

    func test_switchingChecklistToBullet_dropsCheckedState() {
        let (v, _) = seeded()
        v.setCaret(global: v.boxes[0].textStart + 2)
        v.setList(.checklist)
        v.setList(.bullet)
        let box = v.boxes[0] as? BlockBox
        XCTAssertEqual(box?.listMembership?.marker, .bullet)
        XCTAssertNil(box?.listMembership?.checked, "bullet/ordered carry no checked state")
    }

    func test_listNumbering_checklistGlyphs() {
        let unchecked = ParagraphBlock(id: BlockID("u"), list: ListMembership(marker: .checklist, checked: false))
        let checked = ParagraphBlock(id: BlockID("c"), list: ListMembership(marker: .checklist, checked: true))
        let labels = ListNumbering.labels(for: [unchecked, checked])
        XCTAssertEqual(labels[BlockID("u")], "☐", "unchecked → empty box glyph")
        XCTAssertEqual(labels[BlockID("c")], "☑", "checked → ticked box glyph")
    }

    func test_toggleChecklist_flipsChecked_andIsUndoable() {
        let (v, _) = seeded()
        v.setCaret(global: v.boxes[0].textStart + 2)
        v.setList(.checklist)
        let um = UndoManager(); um.groupsByEvent = false; v.undoManagerOverride = um
        let box = v.boxes[0] as! BlockBox
        XCTAssertEqual(box.listMembership?.checked, false)

        um.beginUndoGrouping(); v.toggleChecklist(box); um.endUndoGrouping()
        XCTAssertEqual((v.boxes[0] as? BlockBox)?.listMembership?.checked, true, "toggle checks it")

        um.undo()
        XCTAssertEqual((v.boxes[0] as? BlockBox)?.listMembership?.checked, false, "undo restores unchecked")
    }

    func test_tapInsideCheckbox_resolvesChecklistBox() throws {
        let (v, _) = seeded()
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
