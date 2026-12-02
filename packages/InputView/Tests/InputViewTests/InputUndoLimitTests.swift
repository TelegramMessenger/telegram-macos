import XCTest
import AppKit
@testable import InputView

final class InputUndoLimitTests: XCTestCase {
    func testInputUndoKeepsAtMostFiftyLevelsAndClears() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 40))
        guard let undo = input.undoManager(for: input.inputView) else { return XCTFail("no undo manager") }
        XCTAssertEqual(undo.levelsOfUndo, 50)
        undo.groupsByEvent = false
        for i in 0 ..< 80 {
            undo.beginUndoGrouping()
            undo.registerUndo(withTarget: self) { _ in _ = i }
            undo.endUndoGrouping()
        }
        var count = 0
        while undo.canUndo { undo.undo(); count += 1 }
        XCTAssertEqual(count, 50)
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { _ in }
        undo.endUndoGrouping()
        input.removeAllUndoActions()
        XCTAssertFalse(undo.canUndo)
    }
}
