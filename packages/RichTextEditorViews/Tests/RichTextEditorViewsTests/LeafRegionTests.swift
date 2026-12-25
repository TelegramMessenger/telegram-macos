import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class LeafRegionTests: AppKitTestCase {
    func testCaretLookupsMatchDocumentOrderAroundMediaContainersAndButtons() throws {
        let view = DocumentCanvasSession()
        let button = ButtonRef(label: [TextRun(text: "Go")], action: .url("https://example.org"))
        let cell = Cell(id: BlockID("cell"), blocks: [.paragraph(ParagraphBlock(id: BlockID("inside"), runs: [TextRun(text: "text")]))])
        view.setModelBlocks([
            .core(.paragraph(ParagraphBlock(id: BlockID("start"), runs: []))),
            .media(MediaBlock(id: BlockID("photo"), kind: .image, mediaID: "x", caption: [TextRun(text: "caption")])),
            .core(.buttonRow(ButtonRowBlock(id: BlockID("empty")))),
            .core(.blockQuote(BlockQuote(id: BlockID("quote"), children: [
                .paragraph(ParagraphBlock(id: BlockID("child"), runs: [TextRun(text: "😀")])),
                .buttonRow(ButtonRowBlock(id: BlockID("nested"), buttons: [button, button]))
            ]))),
            .core(.blockQuote(BlockQuote(id: BlockID("closed"), children: [
                .buttonRow(ButtonRowBlock(id: BlockID("hidden"), buttons: [button]))
            ], collapsed: true))),
            .core(.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120)], rows: [Row(id: BlockID("r"), cells: [cell])]))),
            .core(.code(CodeBlock(id: BlockID("code"), language: "swift", runs: [TextRun(text: "x")]))),
            .core(.pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "quote")], author: [TextRun(text: "author")]))),
            .core(.buttonRow(ButtonRowBlock(id: BlockID("last"), buttons: [button])))
        ], width: 400)
        func checkPositions() throws {
            let boxes = view.boxes
            let quote = try XCTUnwrap(boxes[3] as? BlockQuoteBox)
            let rows = (boxes + quote.children.boxes).compactMap { $0 as? ButtonRowBox }
            XCTAssertEqual(rows.count, 3)
            for pos in -1 ... view.documentSizeValue + 1 {
                let i = boxes.firstIndex { pos <= $0.textStart + $0.textLength } ?? boxes.count - 1
                let hit = try XCTUnwrap(view.resolveBox(at: pos))
                XCTAssertEqual(hit.index, i)
                XCTAssertTrue(hit.box === boxes[i])
                XCTAssertEqual(hit.local, max(0, min(pos - boxes[i].textStart, boxes[i].textLength)))
                XCTAssertEqual(view.isGapPosition(pos), pos == boxes[1].nodeStart)
                XCTAssertEqual(view.imageBox(atGap: pos)?.index, pos == boxes[1].nodeStart ? 1 : nil)
                XCTAssertTrue(view.imageBox(atGap: pos)?.box === (pos == boxes[1].nodeStart ? boxes[1] : nil))
                let contains = { (r: LeafTextRegion) in pos >= r.globalStart && pos <= r.globalStart + r.length }
                XCTAssertEqual(view.isInsideBlockQuote(pos), quote.leafRegions().contains(where: contains))
                XCTAssertEqual(view.isInsideTable(pos), boxes[5].leafRegions().contains(where: contains))
                let pill = rows.first { pos > $0.nodeStart && pos < $0.nodeStart + $0.nodeSize - 1 }
                let edge = rows.first { pos == $0.nodeStart || pos == $0.nodeStart + $0.nodeSize - 1 }
                XCTAssertTrue(view.buttonRowBox(atBoundary: pos) === edge)
                XCTAssertTrue(view.buttonRowBox(atAtom: pos) === pill)
                XCTAssertEqual(view.buttonRowPill(at: pos)?.index, pill.map { pos - $0.nodeStart - 1 })
            }
        }
        try checkPositions()
        view.setCaret(global: view.firstRenderableGlobal())
        view.commitText("before 😀")
        try checkPositions()
    }

    func testPointLookupsMatchDocumentOrderAcrossStructuralGapsAndEdits() {
        let view = DocumentCanvasSession()
        let cell = Cell(id: BlockID("cell"), blocks: [.paragraph(ParagraphBlock(id: BlockID("inner"), runs: [TextRun(text: "two")]))])
        view.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("first"), runs: [TextRun(text: "😀")])),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120)], rows: [Row(id: BlockID("r"), cells: [cell])])),
            .pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "three")], author: [TextRun(text: "four")])),
            .code(CodeBlock(id: BlockID("code"), language: "swift", runs: [TextRun(text: "five")])),
            .paragraph(ParagraphBlock(id: BlockID("empty"), runs: []))
        ], width: 400)
        func checkPositions() {
            let regions = view.allLeafRegions()
            for position in -1 ... view.documentSizeValue + 1 {
                let expected = regions.first { position >= $0.globalStart && position <= $0.globalStart + $0.length }
                let hit = view.leafRegion(containingGlobal: position)
                XCTAssertEqual(hit?.region.ref, expected?.ref)
                XCTAssertEqual(hit?.local, expected.map { position - $0.globalStart })
                if let expected, case .paragraph = expected.ref {
                    let stack = view.activeStack(at: position)
                    XCTAssertEqual(stack?.box.textStart, expected.globalStart)
                    XCTAssertEqual(stack?.local, position - expected.globalStart)
                }
            }
        }
        checkPositions()
        view.setCaret(global: view.firstRenderableGlobal())
        view.commitText("before ")
        checkPositions()
        view.moveCaretToEnd()
        view.commitText("after")
        checkPositions()
    }

    func test_paragraphBox_yieldsOneLeafRegion_atItsTextSpan() {
        let p = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hello")])
        let box = BlockBox(paragraph: p, mapper: AttributedStringMapper(), width: 300)
        box.nodeStart = 1
        box.frame = CGRect(x: 0, y: 0, width: 300, height: 40)
        let regions = box.leafRegions()
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].globalStart, 1)
        XCTAssertEqual(regions[0].length, 5)
        XCTAssertEqual(regions[0].ref, .paragraph(BlockID("p")))
    }

    func test_mediaBox_yieldsOneCaptionRegion_atNodeStartPlus2() {
        let img = RichTextEditorViews.MediaBlock(id: BlockID("i"), kind: .image, mediaID: "x",
                             caption: [TextRun(text: "Cap")])
        let box = MediaBlockBox(media: img, mapper: AttributedStringMapper(), width: 300)
        box.nodeStart = 5
        box.frame = CGRect(x: 0, y: 0, width: 300, height: 60)
        let regions = box.leafRegions()
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].globalStart, 7)
        XCTAssertEqual(regions[0].ref, .caption(BlockID("i")))
    }
}
