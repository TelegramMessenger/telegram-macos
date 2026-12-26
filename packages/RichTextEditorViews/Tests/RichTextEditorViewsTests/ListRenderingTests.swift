import XCTest
import Foundation
import LoomUI
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class ListRenderingTests: AppKitTestCase {
    func test_listIndentsFollowTheMarkerAndLevel() throws {
        let step = StyleSheet.listIndentStep, inset = StyleSheet.orderedListTextInset
        XCTAssertEqual(inset, 4, accuracy: 0.001)
        for (marker, level, expected) in [(nil, 0, 0), (.bullet, 0, step / 2), (.bullet, 1, step * 3 / 2), (.ordered, 0, step / 2 + inset),
                                          (.ordered, 1, step * 3 / 2 + inset)] as [(ListMarker?, Int, CGFloat)] {
            let block = ParagraphBlock(id: BlockID("a"), list: marker.map { ListMembership(marker: $0, level: level) }, runs: [TextRun(text: "Item")])
            let mapper = AttributedStringMapper()
            let attribute = mapper.attributedString(for: block).attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            let style = try XCTUnwrap(shownParagraph(attribute, mapper.styleSheet.paragraphStyle(for: block.style, attributes: block.paragraph, list: block.list)))
            XCTAssertEqual(style.firstIndent, expected, accuracy: 0.5)
            XCTAssertEqual(style.indent, expected, accuracy: 0.5)
        }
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

    func test_textStartsBehindLongNumbers() throws {
        let numbers = (1 ... 120).map { ParagraphBlock(id: BlockID("\($0)"), list: ListMembership(marker: .ordered), runs: [TextRun(text: "Item")]) }
        let nested = (1 ... 8).map { ParagraphBlock(id: BlockID("n\($0)"), list: ListMembership(marker: .ordered, level: 2), runs: [TextRun(text: "Item")]) }
        let v = canvas(numbers + nested)
        v.frame.size.height = 4000; v.layoutSubtreeIfNeeded()
        func textStart(_ index: Int) -> CGFloat {
            let box = v.boxes[index] as! BlockBox
            return box.textOrigin.x + box.layout.caretRect(atOffset: 0).minX
        }
        func assertNumbersFit() throws {
            XCTAssertEqual(v.decoratedBoxes.count, v.boxes.count)
            for index in v.boxes.indices {
                let marker = try XCTUnwrap(v.decorationFrame("marker", of: v.boxes[index]))
                XCTAssertLessThanOrEqual(marker.maxX, textStart(index), "\(index + 1)")
            }
        }
        try assertNumbersFit()
        let short = textStart(0), middle = textStart(9), long = textStart(99)
        XCTAssertEqual(short, v.boxes[0].frame.minX + StyleSheet.listMarkerSpacing + StyleSheet.orderedListTextInset, accuracy: 0.5)
        XCTAssertEqual(long - middle, middle - short, accuracy: 0.5)
        for index in 0 ..< 120 { XCTAssertEqual(textStart(index), index < 9 ? short : index < 99 ? middle : long, accuracy: 0.01) }

        v.boxes.removeFirst()
        v.recomputeSpans(); v.needsLayout = true; v.layoutSubtreeIfNeeded()
        try assertNumbersFit()
        XCTAssertEqual(textStart(8), short, accuracy: 0.01)
        XCTAssertEqual(textStart(9), middle, accuracy: 0.01)
        XCTAssertTrue(v.currentBlocks().allSatisfy { block in
            guard case let .paragraph(paragraph) = block else { return false }
            return paragraph.paragraph == .default
        })

        v.anchor = v.boxes[9].textStart; v.head = v.anchor
        v.setList(nil)
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(textStart(9), v.boxes[9].frame.minX, accuracy: 0.01)
    }

    func test_caretOfAnEmptyItemStandsWhereItsTextStarts() {
        let v = canvas((1 ... 10).map {
            ParagraphBlock(id: BlockID("\($0)"), list: ListMembership(marker: .ordered), runs: $0 == 10 ? [] : [TextRun(text: "Item")])
        })
        let empty = v.boxes[9] as! BlockBox, filled = v.boxes[8] as! BlockBox
        let digit = LoomCoreTextBackend.Label("0", font: v.mapper.styleSheet.font(for: .body, attributes: .plain)).size.width
        XCTAssertEqual(empty.emptyLineCaretOffset(width: 300) - filled.emptyLineCaretOffset(width: 300), digit, accuracy: 0.01)
    }

    func test_wrappedLinesStartBelowTheFirstOne() throws {
        let v = canvas((1 ... 10).map {
            ParagraphBlock(id: BlockID("\($0)"), list: ListMembership(marker: .ordered), runs: [TextRun(text: String(repeating: "Item ", count: $0 * 3))])
        })
        let layout = (v.boxes[9] as! BlockBox).layout
        let lines = Dictionary(grouping: (0 ..< layout.length).map(layout.caretRect(atOffset:)), by: \.minY)
        XCTAssertGreaterThan(lines.count, 1)
        for line in lines.values { XCTAssertEqual(line.map(\.minX).min() ?? 0, layout.caretRect(atOffset: 0).minX, accuracy: 0.01) }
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
        v.anchor = v.boxes[0].textStart + 1; v.head = v.anchor
        let um = withUndo(v) { v.setList(nil) }
        XCTAssertNil((v.boxes[0] as! BlockBox).listMembership)
        um.undo()
        XCTAssertEqual((v.boxes[0] as! BlockBox).listMembership?.marker, .bullet)
    }
}
