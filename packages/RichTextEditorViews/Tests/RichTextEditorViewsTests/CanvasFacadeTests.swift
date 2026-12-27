import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasFacadeTests: AppKitTestCase {
    private func makeEditor(_ blocks: [Block], width: CGFloat = 320, height: CGFloat = 480) -> RichTextEditorView {
        let e = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        e.document = Document(blocks: blocks)
        e.view.layoutSubtreeIfNeeded()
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
        ], width: eImg.view.bounds.width)
        eImg.view.layoutSubtreeIfNeeded()
        let out = eImg.canvas.currentModelBlocks()
        XCTAssertEqual(out.count, 4)
        guard case .media(let img) = out[1] else { return XCTFail() }
        XCTAssertEqual(img.caption.map(\.text).joined(), "Cap")
    }

    func test_facadeFormatListUndoMediaTableAndHeightReflow() {
        let e = makeEditor([para("p", "Hello")])
        let h0 = e.canvas.frame.height
        e.selectAll()
        e.canvas.setList(.bullet); e.canvas.setParagraphStyle(.heading1); e.canvas.toggleItalic()
        let um = withUndo(e.canvas) { e.canvas.toggleBold() }
        guard case .paragraph(let p)? = e.document.blocks.first else { return XCTFail() }
        XCTAssertTrue((p.list?.marker, p.style) == (.bullet, .heading1))
        XCTAssertTrue(p.runs.allSatisfy { $0.attributes.italic && $0.attributes.bold })
        e.canvas.undoManager?.undo(); _ = um
        guard case .paragraph(let p2)? = e.document.blocks.first else { return XCTFail() }
        XCTAssertTrue(p2.runs.allSatisfy { !$0.attributes.bold })

        e.canvas.selectedGlobalRange = (e.canvas.documentSizeValue, e.canvas.documentSizeValue)
        e.canvas.insertNewline(nil); e.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(e.canvas.frame.height, h0)

        e.insertMediaBlock(kind: "image", mediaID: "img")
        XCTAssertTrue(e.canvas.boxes.contains { $0 is MediaBlockBox })

        let et = makeEditor([simpleTable()], height: 600)
        let t = et.canvas.boxes.first as! TableBlockBox
        et.canvas.setCaret(global: t.cellTextStart(row: 1, column: 1)!)
        et.canvas.insertTableRowBelow(); et.canvas.setTableColumnAlignment(.center); et.view.layoutSubtreeIfNeeded()
        XCTAssertEqual((et.canvas.boxes.first as! TableBlockBox).rowCount, 3)
        guard case .table(let tm)? = et.document.blocks.first else { return XCTFail() }
        XCTAssertEqual(tm.rows[1].cells[1].horizontalAlignment, .center)
    }

    func test_outgoingSnapshotsStabilityAndEquality() {
        func hosted(_ blocks: [RichTextOutgoingBlock]) -> RichTextEditorView {
            let e = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
            _ = hostInWindow(e.view); e.setOutgoingBlocks(blocks); e.view.layoutSubtreeIfNeeded()
            return e
        }
        let eEmpty = hosted([])
        XCTAssertEqual(eEmpty.canvas.outgoingBlocks().count, 1)
        eEmpty.canvas.commitText("hello")
        guard case .paragraph(let p) = eEmpty.canvas.outgoingBlocks().first else { return XCTFail() }
        XCTAssertEqual(p.runs.map(\.text).joined(), "hello")

        let eEdit = hosted([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "text")]))])
        let snap = eEdit.canvas.outgoingBlocks()
        eEdit.canvas.selectedGlobalRange = (1, 3); eEdit.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(eEdit.canvas.outgoingBlocks(), snap)
        eEdit.canvas.toggleBold(); XCTAssertNotEqual(eEdit.canvas.outgoingBlocks(), snap)
        let fmt = eEdit.canvas.outgoingBlocks()
        eEdit.canvas.selectedGlobalRange = (5, 5); eEdit.canvas.commitText("more")
        XCTAssertNotEqual(eEdit.canvas.outgoingBlocks(), fmt)

        let paraB = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "text")])
        let tbl = TableBlock(id: BlockID("table"), columns: [ColumnSpec(width: 100)], rows: [Row(id: BlockID("row"), isHeader: true, cells: [Cell(id: BlockID("cell"), blocks: [.paragraph(paraB)])])])
        let eNested = hosted([.table(tbl), .code(CodeBlock(id: BlockID("code"), language: nil, runs: [TextRun(text: "code")])), .blockQuote(children: [.paragraph(paraB)], collapsed: false)])
        let nSnap = eNested.canvas.outgoingBlocks()
        for _ in 0..<3 { eNested.view.layoutSubtreeIfNeeded(); XCTAssertEqual(eNested.canvas.outgoingBlocks(), nSnap) }

        let mediaBlocks: [RichTextOutgoingBlock] = [.media(kind: "map", mediaID: "one", caption: [TextRun(text: "caption")], spoiler: false), .mediaGroup(kind: "collage", mediaIDs: ["two", "three"], caption: [], spoilers: [false, true])]
        let eMedia = hosted(mediaBlocks)
        let mSnap = eMedia.canvas.outgoingBlocks()
        eMedia.setOutgoingBlocks(mSnap); XCTAssertEqual(eMedia.canvas.outgoingBlocks(), mSnap)
        for rep in [RichTextOutgoingBlock.media(kind: "map", mediaID: "one", caption: [TextRun(text: "changed")], spoiler: false),
                    .media(kind: "map", mediaID: "one", caption: [TextRun(text: "caption")], spoiler: true)] {
            eMedia.setOutgoingBlocks([rep, mediaBlocks[1]]); XCTAssertNotEqual(eMedia.canvas.outgoingBlocks(), mSnap)
        }
        eMedia.setOutgoingBlocks([mediaBlocks[0], .mediaGroup(kind: "collage", mediaIDs: ["three", "two"], caption: [], spoilers: [false, true])])
        XCTAssertNotEqual(eMedia.canvas.outgoingBlocks(), mSnap)
    }
}
