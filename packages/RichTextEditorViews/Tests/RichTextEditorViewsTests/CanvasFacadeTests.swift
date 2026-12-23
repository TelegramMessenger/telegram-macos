import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasFacadeTests: AppKitTestCase {
    private func makeEditor(_ blocks: [Block], width: CGFloat = 320, height: CGFloat = 480) -> RichTextEditorView {
        let e = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        e.document = Document(blocks: blocks)
        e.layoutSubtreeIfNeeded()
        return e
    }

    private func simpleTable(_ id: String = "t") -> Block {
        .table(TableBlock(id: BlockID(id), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
            rows: [Row(id: BlockID(id + "r0"), isHeader: true, cells: [cell("a", "Name"), cell("b", "Role")]),
                   Row(id: BlockID(id + "r1"), cells: [cell("c", "Ada"), cell("d", "Eng")])]))
    }

    func test_roundTripsInterleavedBlocksAndStructuralEdits() {
        let e = makeEditor([para("a", "Title", style: .heading1), para("b", "Body one."), para("c", "Body two.")])
        XCTAssertEqual(e.document.blocks.count, 3)
        guard case .paragraph(let p0) = e.document.blocks[0] else { return XCTFail() }
        XCTAssertEqual(p0.style, .heading1)

        let eOrder = makeEditor([simpleTable("t0"), para("a", "Alpha"), simpleTable("t1"), simpleTable("t2"), para("b", "Beta")])
        XCTAssertEqual(eOrder.document.blocks.count, 5)
        eOrder.canvas.selectedGlobalRange = (eOrder.canvas.boxes[1].textStart + 2, eOrder.canvas.boxes[1].textStart + 2)
        eOrder.canvas.insertNewline(nil)
        XCTAssertEqual(eOrder.document.blocks.count, 6)
        eOrder.canvas.selectedGlobalRange = (eOrder.canvas.boxes[2].textStart, eOrder.canvas.boxes[2].textStart)
        eOrder.canvas.performDeleteBackward()
        XCTAssertEqual(eOrder.document.blocks.count, 5)

        let eImg = makeEditor([para("a", "Alpha")])
        eImg.canvas.setModelBlocks([
            .core(para("a", "Alpha")),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Cap")])),
            .core(simpleTable()),
            .core(para("b", "Beta")),
        ], width: eImg.bounds.width)
        eImg.layoutSubtreeIfNeeded()
        let out = eImg.canvas.currentModelBlocks()
        XCTAssertEqual(out.count, 4)
        guard case .media(let img) = out[1] else { return XCTFail() }
        XCTAssertEqual(img.caption.map(\.text).joined(), "Cap")
    }

    func test_facadeFormatListUndoMediaTableAndHeightReflow() {
        let e = makeEditor([para("p", "Hello")])
        let h0 = e.canvas.frame.height
        e.selectAll()
        e.setList(.bullet); e.setParagraphStyle(.heading1); e.toggleItalic()
        let um = withUndo(e.canvas) { e.toggleBold() }
        guard case .paragraph(let p)? = e.document.blocks.first else { return XCTFail() }
        XCTAssertTrue((p.list?.marker, p.style) == (.bullet, .heading1))
        XCTAssertTrue(p.runs.allSatisfy { $0.attributes.italic && $0.attributes.bold })
        e.undo(); _ = um
        guard case .paragraph(let p2)? = e.document.blocks.first else { return XCTFail() }
        XCTAssertTrue(p2.runs.allSatisfy { !$0.attributes.bold })

        e.canvas.selectedGlobalRange = (e.canvas.documentSizeValue, e.canvas.documentSizeValue)
        e.canvas.insertNewline(nil); e.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(e.canvas.frame.height, h0)

        e.insertMediaBlock(kind: "image", mediaID: "img")
        XCTAssertTrue(e.canvas.boxes.contains { $0 is MediaBlockBox })

        let et = makeEditor([simpleTable()], height: 600)
        let t = et.canvas.boxes.first as! TableBlockBox
        et.canvas.setCaret(global: t.cellTextStart(row: 1, column: 1)!)
        et.insertTableRowBelow(); et.setTableColumnAlignment(.center); et.layoutSubtreeIfNeeded()
        XCTAssertEqual((et.canvas.boxes.first as! TableBlockBox).rowCount, 3)
        guard case .table(let tm)? = et.document.blocks.first else { return XCTFail() }
        XCTAssertEqual(tm.rows[1].cells[1].horizontalAlignment, .center)
    }

    func test_outgoingSnapshotsStabilityAndEquality() {
        func hosted(_ blocks: [RichTextOutgoingBlock]) -> RichTextEditorView {
            let e = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
            _ = hostInWindow(e.view); e.setOutgoingBlocks(blocks); e.layoutSubtreeIfNeeded()
            return e
        }
        let eEmpty = hosted([])
        XCTAssertEqual(eEmpty.outgoingBlocks().count, 1)
        eEmpty.insertText("hello")
        guard case .paragraph(let p) = eEmpty.outgoingBlocks().first else { return XCTFail() }
        XCTAssertEqual(p.runs.map(\.text).joined(), "hello")

        let eEdit = hosted([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "text")]))])
        let snap = eEdit.outgoingBlocks()
        eEdit.selectedRange = (1, 3); eEdit.layoutSubtreeIfNeeded()
        XCTAssertEqual(eEdit.outgoingBlocks(), snap)
        eEdit.toggleBold(); XCTAssertNotEqual(eEdit.outgoingBlocks(), snap)
        let fmt = eEdit.outgoingBlocks()
        eEdit.selectedRange = (5, 5); eEdit.insertText("more")
        XCTAssertNotEqual(eEdit.outgoingBlocks(), fmt)

        let paraB = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "text")])
        let tbl = TableBlock(id: BlockID("table"), columns: [ColumnSpec(width: 100)], rows: [Row(id: BlockID("row"), isHeader: true, cells: [Cell(id: BlockID("cell"), blocks: [.paragraph(paraB)])])])
        let eNested = hosted([.table(tbl), .code(CodeBlock(id: BlockID("code"), language: nil, runs: [TextRun(text: "code")])), .blockQuote(children: [.paragraph(paraB)], collapsed: false)])
        let nSnap = eNested.outgoingBlocks()
        for _ in 0..<3 { eNested.layoutSubtreeIfNeeded(); XCTAssertEqual(eNested.outgoingBlocks(), nSnap) }

        let mediaBlocks: [RichTextOutgoingBlock] = [.media(kind: "map", mediaID: "one", caption: [TextRun(text: "caption")], spoiler: false), .mediaGroup(kind: "collage", mediaIDs: ["two", "three"], caption: [], spoilers: [false, true])]
        let eMedia = hosted(mediaBlocks)
        let mSnap = eMedia.outgoingBlocks()
        eMedia.setOutgoingBlocks(mSnap); XCTAssertEqual(eMedia.outgoingBlocks(), mSnap)
        for rep in [RichTextOutgoingBlock.media(kind: "map", mediaID: "one", caption: [TextRun(text: "changed")], spoiler: false),
                    .media(kind: "map", mediaID: "one", caption: [TextRun(text: "caption")], spoiler: true)] {
            eMedia.setOutgoingBlocks([rep, mediaBlocks[1]]); XCTAssertNotEqual(eMedia.outgoingBlocks(), mSnap)
        }
        eMedia.setOutgoingBlocks([mediaBlocks[0], .mediaGroup(kind: "collage", mediaIDs: ["three", "two"], caption: [], spoilers: [false, true])])
        XCTAssertNotEqual(eMedia.outgoingBlocks(), mSnap)
    }
}
