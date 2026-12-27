import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasImageEditTests: AppKitTestCase {
    private func canvas(_ texts: [String]) -> DocumentCanvasSession {
        makeCanvas(texts.enumerated().map { para("p\($0.offset)", $0.element) }, width: 300, height: 400)
    }

    private func docWithImage() -> DocumentCanvasSession {
        let v = canvas(["Above", "Below"])
        caret(v, v.boxes[0].textStart + 5)
        v.insertMediaBlock(kind: .image, mediaID: "k")
        return v
    }

    func test_insertMidEndUndoAndGapTypingEnter() {
        let v = canvas(["Alpha"])
        let um = withUndo(v) { caret(v, v.boxes[0].textStart + 5); v.insertMediaBlock(kind: .image, mediaID: "k1") }
        XCTAssertTrue(v.boxes.count == 2 && v.boxes[1] is MediaBlockBox && v.head == v.boxes[1].textStart)
        um.undo(); XCTAssertEqual(v.boxes.count, 1)

        let vm = canvas(["Alpha"])
        caret(vm, vm.boxes[0].textStart + 2); vm.insertMediaBlock(kind: .image, mediaID: "k2")
        XCTAssertEqual(vm.boxes.count, 3)
        XCTAssertEqual((vm.boxes[0] as! BlockBox).currentParagraph().text, "Al")
        XCTAssertTrue(vm.boxes[1] is MediaBlockBox)
        XCTAssertEqual((vm.boxes[2] as! BlockBox).currentParagraph().text, "pha")

        let vg = docWithImage()
        let umGap = withUndo(vg) { caret(vg, vg.boxes[1].nodeStart); vg.commitText("Hi") }
        XCTAssertEqual(vg.boxes.count, 4)
        XCTAssertEqual((vg.boxes[1] as! BlockBox).currentParagraph().text, "Hi")
        XCTAssertEqual(vg.head, vg.boxes[1].textStart + 2)
        umGap.undo(); XCTAssertEqual(vg.boxes.count, 3)

        caret(vg, vg.boxes[1].nodeStart); vg.insertNewline(nil)
        XCTAssertEqual(vg.boxes.count, 4)
        XCTAssertEqual((vg.boxes[1] as! BlockBox).currentParagraph().text, "")
        XCTAssertEqual(vg.head, vg.boxes[1].textStart)

        let vl = canvas(["Below"])
        caret(vl, vl.boxes[0].textStart); vl.insertMediaBlock(kind: .image, mediaID: "k0")
        caret(vl, vl.boxes[0].nodeStart); vl.commitText("Top")
        XCTAssertEqual(vl.boxes.count, 3)
        XCTAssertEqual((vl.boxes[0] as! BlockBox).currentParagraph().text, "Top")
        XCTAssertTrue(vl.boxes[1] is MediaBlockBox)
    }

    func test_backspaceUndoAndVerticalNavigationAroundImage() {
        for posFn in [{ (b: CanvasBlock) in b.nodeStart }, { (b: CanvasBlock) in b.textStart }] {
            let v = docWithImage()
            let um = withUndo(v) { caret(v, posFn(v.boxes[1])); v.performDeleteBackward() }
            XCTAssertFalse(v.boxes.contains { $0 is MediaBlockBox })
            um.undo(); XCTAssertTrue(v.boxes.contains { $0 is MediaBlockBox })
        }

        let vAfter = docWithImage()
        caret(vAfter, vAfter.boxes[2].textStart); vAfter.performDeleteBackward()
        XCTAssertTrue(vAfter.boxes.contains { $0 is MediaBlockBox })
        XCTAssertEqual(vAfter.head, vAfter.boxes[1].textStart + vAfter.boxes[1].textLength)

        let vEmptyAfter = canvas(["Above", ""])
        caret(vEmptyAfter, vEmptyAfter.boxes[0].textStart + 5); vEmptyAfter.insertMediaBlock(kind: .image, mediaID: "k")
        caret(vEmptyAfter, vEmptyAfter.boxes[2].textStart); vEmptyAfter.performDeleteBackward()
        XCTAssertTrue(vEmptyAfter.boxes.count == 2 && vEmptyAfter.boxes[1] is MediaBlockBox)
        XCTAssertEqual(vEmptyAfter.head, vEmptyAfter.boxes[1].textStart + vEmptyAfter.boxes[1].textLength)

        let vEmptyFirst = canvas(["", "Below"])
        caret(vEmptyFirst, vEmptyFirst.boxes[0].textStart); vEmptyFirst.performDeleteBackward()
        XCTAssertEqual((vEmptyFirst.boxes[0] as! BlockBox).currentParagraph().text, "Below")

        let vAboveImg = canvas(["", "tail"])
        caret(vAboveImg, vAboveImg.boxes[1].textStart); vAboveImg.insertMediaBlock(kind: .image, mediaID: "k")
        caret(vAboveImg, vAboveImg.boxes[0].textStart); vAboveImg.performDeleteBackward()
        XCTAssertTrue(vAboveImg.boxes[0] is MediaBlockBox && vAboveImg.head == vAboveImg.boxes[0].nodeStart)

        let vNav = docWithImage()
        caret(vNav, vNav.boxes[1].textStart); XCTAssertTrue(vNav.performCommand("moveUp:"))
        XCTAssertEqual(vNav.head, vNav.boxes[0].textStart + vNav.boxes[0].textLength)
        caret(vNav, vNav.boxes[0].textStart); XCTAssertTrue(vNav.performCommand("moveDown:"))
        XCTAssertEqual(vNav.head, vNav.boxes[1].textStart)

        let vLead = canvas(["Below"])
        caret(vLead, vLead.boxes[0].textStart); vLead.insertMediaBlock(kind: .image, mediaID: "k")
        XCTAssertTrue(vLead.performCommand("moveUp:"))
        XCTAssertEqual((vLead.boxes[0] as? BlockBox)?.style, .body)
        XCTAssertEqual((vLead.boxes[0] as? BlockBox)?.textLength, 0)
        XCTAssertEqual(vLead.head, vLead.boxes[0].textStart)
    }
}
