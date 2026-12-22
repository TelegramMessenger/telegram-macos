import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class ListRenderingTests: XCTestCase {
    private func paragraphStyle(_ block: ParagraphBlock) -> NSParagraphStyle? {
        AttributedStringMapper().attributedString(for: block)
            .attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    }

    func test_listParagraph_isIndented_plainIsNot() {
        let listed = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet),
                                    runs: [TextRun(text: "Item")])
        let plain = ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Item")])
        XCTAssertGreaterThan(paragraphStyle(listed)?.firstLineHeadIndent ?? 0, 0)
        XCTAssertEqual(paragraphStyle(plain)?.firstLineHeadIndent ?? -1, 0)
    }

    func test_deeperLevel_indentsMore() {
        let l0 = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet, level: 0),
                                runs: [TextRun(text: "A")])
        let l1 = ParagraphBlock(id: BlockID("b"), list: ListMembership(marker: .bullet, level: 1),
                                runs: [TextRun(text: "B")])
        XCTAssertGreaterThan(paragraphStyle(l1)?.headIndent ?? 0, paragraphStyle(l0)?.headIndent ?? 0)
    }

    func test_markerToTextSpacing_isHalfTheIndentStep() {
        let listed = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet, level: 0),
                                    runs: [TextRun(text: "Item")])
        XCTAssertEqual(paragraphStyle(listed)?.firstLineHeadIndent ?? -1, StyleSheet.listIndentStep / 2, accuracy: 0.5)
        XCTAssertEqual(paragraphStyle(listed)?.headIndent ?? -1, StyleSheet.listIndentStep / 2, accuracy: 0.5)
    }

    func test_perLevelNestingIndent_isUnchanged() {
        let l0 = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet, level: 0), runs: [TextRun(text: "A")])
        let l1 = ParagraphBlock(id: BlockID("b"), list: ListMembership(marker: .bullet, level: 1), runs: [TextRun(text: "B")])
        let step = (paragraphStyle(l1)?.headIndent ?? 0) - (paragraphStyle(l0)?.headIndent ?? 0)
        XCTAssertEqual(step, StyleSheet.listIndentStep, accuracy: 0.5)
    }

    func test_orderedList_textInset_is4ptMoreThanBullet() {
        let ordered = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .ordered), runs: [TextRun(text: "x")])
        let bullet  = ParagraphBlock(id: BlockID("b"), list: ListMembership(marker: .bullet),  runs: [TextRun(text: "x")])
        let oi = paragraphStyle(ordered)?.firstLineHeadIndent ?? 0
        let bi = paragraphStyle(bullet)?.firstLineHeadIndent ?? 0
        XCTAssertEqual(StyleSheet.orderedListTextInset, 4, accuracy: 0.001)
        XCTAssertEqual(oi - bi, StyleSheet.orderedListTextInset, accuracy: 0.5)
    }

    func test_orderedList_extraInset_appliesToHeadIndent_andIsFlatAcrossLevels() {
        let o1 = ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .ordered, level: 1), runs: [TextRun(text: "x")])
        let b1 = ParagraphBlock(id: BlockID("b"), list: ListMembership(marker: .bullet,  level: 1), runs: [TextRun(text: "x")])
        XCTAssertEqual((paragraphStyle(o1)?.headIndent ?? 0) - (paragraphStyle(b1)?.headIndent ?? 0),
                       StyleSheet.orderedListTextInset, accuracy: 0.5)
    }

    private func canvas(_ blocks: [ParagraphBlock]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs(blocks, width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 300); v.layoutSubtreeIfNeeded()
        return v
    }

    func test_listOrdinals_matchCoreNumbering() {
        let markers: [ListMarker?] = [.ordered, .ordered, .bullet, .checklist, nil]
        for seed in 1 ... 40 {
            let blocks = (0 ..< 24).map { index -> ParagraphBlock in
                let pick = (seed * 7919 + index * index * 31 + index * seed) % 97
                return ParagraphBlock(id: BlockID("\(index)"), list: markers[pick % 5].map { ListMembership(marker: $0, level: pick % 7 / 2) },
                                      runs: [TextRun(text: "Item")])
            }
            let labels = ListNumbering.labels(for: blocks.map { block in
                ParagraphBlock(id: block.id, list: block.list.map { ListMembership(marker: $0.marker, level: $0.level * 3) })
            })
            for (block, ordinal) in zip(blocks, canvas(blocks).listOrdinals(before: blocks.count)) where block.list?.marker == .ordered {
                XCTAssertEqual(labels[block.id], "\(ordinal).")
            }
        }
    }

    func test_listMarker_baselineAlignsWithTextFirstLine() throws {
        let v = canvas([
            ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .ordered), runs: [TextRun(text: "One")]),
            ParagraphBlock(id: BlockID("c"), runs: [TextRun(text: "Plain")]),
            ParagraphBlock(id: BlockID("d"), style: .heading2, list: ListMembership(marker: .bullet, level: 1), runs: [TextRun(text: "Dot")]),
        ])
        XCTAssertEqual(v.decoratedBoxes.map(\.id), [BlockID("a"), BlockID("d")])
        for (index, level) in [CGFloat(0), 1].enumerated() {
            let box = try XCTUnwrap(v.decoratedBoxes[index] as? BlockBox)
            let marker = try XCTUnwrap(v.decorationFrame("marker", of: box))
            let font = v.mapper.styleSheet.font(for: box.style, attributes: .plain)
            XCTAssertEqual(marker.minX, box.textOrigin.x + StyleSheet.listIndentStep * level, accuracy: 0.01)
            XCTAssertEqual(marker.minY + font.ascender, box.textOrigin.y + (box.layout.firstLineBaselineFromTop ?? 0), accuracy: 0.01)
        }
    }

    func test_setList_appliesBulletToTouchedBlocks() {
        let v = canvas([
            ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ])
        v.anchor = v.boxes[0].textStart
        v.head = v.boxes[1].textStart + 1
        v.setList(.bullet)
        XCTAssertEqual((v.boxes[0] as! BlockBox).listMembership?.marker, .bullet)
        XCTAssertEqual((v.boxes[1] as! BlockBox).listMembership?.marker, .bullet)
    }

    func test_setListNil_clearsMembership_andUndoRestoresIt() {
        let v = canvas([ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet),
                                       runs: [TextRun(text: "Item")])])
        let um = UndoManager(); um.groupsByEvent = false
        v.undoManagerOverride = um
        v.anchor = v.boxes[0].textStart + 1; v.head = v.anchor
        um.beginUndoGrouping(); v.setList(nil); um.endUndoGrouping()
        XCTAssertNil((v.boxes[0] as! BlockBox).listMembership)
        um.undo()
        XCTAssertEqual((v.boxes[0] as! BlockBox).listMembership?.marker, .bullet)
    }
}
