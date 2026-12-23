import RichTextEditorCore
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasAccessibilityHitTests: AppKitTestCase {
    func testScreenPointReadsTheWholeEmoji() {
        let (canvas, window) = host([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "😀a")])])
        withExtendedLifetime(window) {
            let expected = NSRange(location: 0, length: 2)
            let bounds = canvas.view.accessibilityFrame(for: expected)
            XCTAssertFalse(bounds.isEmpty)
            let hit = canvas.view.accessibilityRange(for: CGPoint(x: bounds.minX + 0.1, y: bounds.midY))
            XCTAssertEqual(hit, expected)
            XCTAssertEqual(canvas.view.accessibilityString(for: hit), "😀")
        }
    }
}
