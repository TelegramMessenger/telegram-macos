import XCTest
import InputView

final class ComposerInsertionTests: XCTestCase {
    func testReplacementUsesUTF16OffsetsAndPreservesSurroundingMarks() {
        let input = Updated_ChatTextInputState(string: "A😀B", attributes: [.italic(0 ..< 4)], selectionRange: 1 ..< 3)
        let inserted = input.replacingSelection(with: Updated_ChatTextInputState(string: "🎈!", attributes: [.bold(0 ..< 3)]))
        XCTAssertEqual(inserted.string, "A🎈!B")
        XCTAssertEqual(inserted.selectionRange, 4 ..< 4)
        XCTAssertEqual(inserted.attributes, [.bold(1 ..< 4), .italic(0 ..< 1), .italic(4 ..< 5)])
        XCTAssertEqual(input.string, "A😀B")
    }

    func testDeletingInsideARunKeepsOneRun() {
        let input = Updated_ChatTextInputState(string: "quoted text", attributes: [.quote(0 ..< 11, false), .animated(0 ..< 11, "x", 1, nil, nil)], selectionRange: 2 ..< 4)
        let deleted = input.replacingSelection(with: Updated_ChatTextInputState())
        XCTAssertEqual(deleted.string, "qued text")
        XCTAssertEqual(deleted.attributes, [.animated(0 ..< 9, "x", 1, nil, nil), .quote(0 ..< 9, false)])
    }
}
