import Foundation
@testable import PlatformServices
import XCTest

final class PortableUndoManagerTests: XCTestCase {
    private let history = PortableUndoManager()
    private var text = ""

    private func set(_ next: String) {
        let before = text
        history.registerUndo(withTarget: self) { $0.set(before) }
        text = next
    }

    private func group(_ name: String, _ body: () -> Void) {
        history.beginUndoGrouping()
        body()
        history.setActionName(name)
        history.endUndoGrouping()
    }

    private func endEvent() { _ = RunLoop.current.run(mode: .default, before: .distantPast) }

    func testUndoAndRedoWalkThroughTheGroupsAndTheirNames() {
        history.groupsByEvent = false
        group("First") { set("a") }
        group("Second") { set("ab"); set("abc") }
        XCTAssertEqual([history.undoActionName, history.redoActionName], ["Second", ""])
        history.undo()
        XCTAssertEqual(text, "a")
        XCTAssertEqual([history.undoActionName, history.redoActionName], ["First", "Second"])
        history.undo()
        XCTAssertEqual(text, "")
        XCTAssertFalse(history.canUndo)
        history.undo()
        history.redo(); history.redo()
        XCTAssertEqual(text, "abc")
        XCTAssertFalse(history.canRedo)
        history.undo()
        XCTAssertEqual(text, "a")
    }

    func testANewActionDropsWhatCouldBeRedone() {
        history.groupsByEvent = false
        group("First") { set("a") }
        group("Second") { set("b") }
        history.undo()
        XCTAssertTrue(history.canRedo)
        group("Third") { set("c") }
        XCTAssertFalse(history.canRedo)
        history.undo()
        XCTAssertEqual(text, "a")
        XCTAssertEqual(history.undoActionName, "First")
    }

    func testOnlyTheNewestLevelsStay() {
        history.groupsByEvent = false
        history.levelsOfUndo = 2
        for next in ["a", "b", "c"] { group(next) { set(next) } }
        history.undo(); history.undo()
        XCTAssertEqual(text, "a")
        XCTAssertFalse(history.canUndo)
        history.levelsOfUndo = 1
        history.redo()
        XCTAssertEqual(text, "b")
        XCTAssertFalse(history.canRedo)
    }

    func testChangesOfOneEventAreUndoneTogether() {
        set("a")
        group("Paste") { set("b") }
        XCTAssertTrue(history.canUndo)
        XCTAssertEqual(history.undoActionName, "Paste")
        endEvent()
        XCTAssertEqual(history.groupingLevel, 0)
        set("c")
        history.undo()
        XCTAssertEqual(text, "b")
        history.undo()
        XCTAssertEqual(text, "")
        XCTAssertFalse(history.canUndo)
        endEvent()
        history.redo()
        XCTAssertEqual(text, "b")
    }

    func testAGroupThatOutlivesItsEventClosesWithItsOwnEnd() {
        history.beginUndoGrouping()
        set("a")
        endEvent()
        set("b")
        XCTAssertEqual(history.groupingLevel, 2)
        history.endUndoGrouping()
        XCTAssertEqual(history.groupingLevel, 0)
        history.undo()
        XCTAssertEqual(text, "")
    }

    func testAnEventLeavesTheGroupOfAnotherOneAlone() {
        set("a")
        history.undo()
        history.groupsByEvent = false
        history.beginUndoGrouping()
        endEvent()
        XCTAssertEqual(history.groupingLevel, 1)
        set("b")
        history.endUndoGrouping()
        history.undo()
        XCTAssertEqual(text, "")
    }

    func testAnActionCanRenameItsCounterpart() {
        history.registerUndo(withTarget: self) { test in
            XCTAssertTrue(test.history.isUndoing)
            test.history.registerUndo(withTarget: test) { XCTAssertTrue($0.history.isRedoing) }
            test.history.setActionName("Restore")
        }
        history.setActionName("Delete")
        history.undo()
        XCTAssertEqual(history.redoActionName, "Restore")
        history.redo()
        XCTAssertFalse(history.isUndoing || history.isRedoing || history.canUndo || history.canRedo)
    }

    func testClearingKeepsAnOpenGroupInBalance() {
        history.groupsByEvent = false
        group("First") { set("a") }
        history.beginUndoGrouping()
        set("b")
        history.setActionName("Old")
        history.removeAllActions()
        XCTAssertFalse(history.canUndo)
        set("c")
        history.endUndoGrouping()
        XCTAssertEqual(history.undoActionName, "")
        history.undo()
        XCTAssertEqual(text, "b")
        XCTAssertFalse(history.canUndo)
    }

    func testAnActionDoesNotKeepItsTarget() {
        final class Target { var undone = 0 }
        var target: Target? = Target()
        weak var kept: Target?
        kept = target
        history.registerUndo(withTarget: target!) { $0.undone += 1 }
        target = nil
        XCTAssertNil(kept)
        history.undo()
        XCTAssertFalse(history.canUndo)
    }
}
