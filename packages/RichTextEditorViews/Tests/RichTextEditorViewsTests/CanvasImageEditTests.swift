import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasImageEditTests: AppKitTestCase {
    private func docWithImage() -> DocumentCanvasSession {
        let v = canvas(["Above", "Below"], height: 400)
        caret(v, v.boxes[0].textStart + 5)
        v.insertMediaBlock(kind: .image, mediaID: "k")
        return v
    }

    func test_verticalNavigationAroundImage() {
        let vNav = docWithImage()
        caret(vNav, vNav.boxes[1].textStart); XCTAssertTrue(vNav.performCommand("moveUp:"))
        XCTAssertEqual(vNav.head, vNav.boxes[0].textStart + vNav.boxes[0].textLength)
        caret(vNav, vNav.boxes[0].textStart); XCTAssertTrue(vNav.performCommand("moveDown:"))
        XCTAssertEqual(vNav.head, vNav.boxes[1].textStart)

        let vLead = canvas(["Below"], height: 400)
        caret(vLead, vLead.boxes[0].textStart); vLead.insertMediaBlock(kind: .image, mediaID: "k")
        XCTAssertTrue(vLead.performCommand("moveUp:"))
        XCTAssertEqual((vLead.boxes[0] as? BlockBox)?.style, .body)
        XCTAssertEqual((vLead.boxes[0] as? BlockBox)?.textLength, 0)
        XCTAssertEqual(vLead.head, vLead.boxes[0].textStart)
    }
}
