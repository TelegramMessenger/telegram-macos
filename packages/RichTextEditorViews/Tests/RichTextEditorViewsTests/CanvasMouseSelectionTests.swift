import Foundation
import LoomNavigation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasMouseSelectionTests: AppKitTestCase {
    private func makeCanvas() -> (DocumentCanvasSession, TestWindow) {
        let v = DocumentCanvasSession()
        v.setBlocks([.paragraph(ParagraphBlock(id: BlockID("h"), runs: [TextRun(text: "Hello world")]))], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let win = hostInWindow(v)
        v.layoutSubtreeIfNeeded()
        return (v, win)
    }

    func test_mouseDrag_createsSelection_andBoldApplies() {
        let (v, win) = makeCanvas()
        let region = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("h")) }!
        let aGlobal = region.globalStart
        let bGlobal = region.globalStart + 5
        func winPt(_ g: Int) -> NSPoint {
            let r = v.caretRect(forGlobal: g)
            return v.view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        }
        XCTAssertTrue(v.handlePointer(pointerEvent(.mouseDown, at: winPt(aGlobal), in: win)))
        XCTAssertTrue(v.handlePointer(pointerEvent(.mouseDragged, at: winPt(bGlobal), in: win)))
        XCTAssertTrue(v.handlePointer(pointerEvent(.mouseUp, at: winPt(bGlobal), in: win)))
        XCTAssertNotEqual(v.selFrom, v.selTo, "drag should create a selection; got \(v.selFrom)..\(v.selTo)")
        v.toggleBold()
        let bold = v.currentBlocks().compactMap { b -> String? in
            if case .paragraph(let p) = b, p.id == BlockID("h") {
                return p.runs.filter { $0.attributes.bold }.map(\.text).joined()
            }
            return nil
        }.joined()
        XCTAssertFalse(bold.isEmpty, "bold should apply to the drag-selected text; bold runs=\"\(bold)\"")
    }
}
