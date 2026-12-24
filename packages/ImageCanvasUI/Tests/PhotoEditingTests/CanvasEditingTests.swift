import Foundation
import PhotoEditing
import XCTest

private struct Item: CanvasElement {
    let id: Int64
    var typedText: String?
    var color: CanvasColor? = .white
    var sizeValue: CGFloat? = 0.5

    mutating func setColor(_ color: CanvasColor) { self.color = color }
    mutating func setSizeValue(_ size: CGFloat) { sizeValue = size }
}

final class CanvasEditingTests: XCTestCase {
    private var canvas = CanvasEditing<String, Item>(settings: CanvasToolSettings(), touches: [], entities: [])
    private var texts: [String?] { canvas.entities.map(\.typedText) }
    private let red = CanvasColor(rgb: 0xff0000)
    private let blue = CanvasColor(rgb: 0x0000ff)

    private func stroke(_ name: String) {
        canvas.update(undoable: true) { $0.touches.append(name) }
    }

    private func type(_ text: String) {
        guard let id = canvas.editingEntityId else { return XCTFail("No text is being edited") }
        canvas.update(undoable: false) { $0.updateEntity(id) { $0.typedText = text } }
    }

    private func write(_ id: Int64, _ text: String, commit: Bool = true) {
        canvas.startText(Item(id: id, typedText: ""))
        type(text)
        XCTAssertTrue(canvas.finishText(commit: commit))
    }

    func testUndoAndRedoWalkTheStepsAndANewStepDropsTheRedoneOnes() {
        XCTAssertFalse(canvas.restore(.undo))
        ["a", "b", "c"].forEach(stroke)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.touches, ["a"])
        XCTAssertTrue(canvas.restore(.redo))
        XCTAssertEqual(canvas.touches, ["a", "b"])
        XCTAssertEqual([canvas.undo.count, canvas.redo.count], [2, 1])
        stroke("d")
        XCTAssertFalse(canvas.canRedo)
        XCTAssertFalse(canvas.restore(.redo))
        XCTAssertEqual(canvas.touches, ["a", "b", "d"])
    }

    func testOnlyTheLastHundredStepsAreKept() {
        (1 ... 103).forEach { stroke("\($0)") }
        XCTAssertEqual(canvas.undo.count, 100)
        for _ in 0 ..< 100 { XCTAssertTrue(canvas.restore(.undo)) }
        XCTAssertFalse(canvas.restore(.undo))
        XCTAssertEqual(canvas.touches, ["1", "2", "3"])
        for _ in 0 ..< 100 { XCTAssertTrue(canvas.restore(.redo)) }
        XCTAssertFalse(canvas.restore(.redo))
        XCTAssertEqual(canvas.touches.count, 103)
        XCTAssertEqual(canvas.undo.count, 100)
    }

    func testUndoKeepsTheSelectionWhileItsElementExists() {
        canvas.add(Item(id: 1))
        canvas.add(Item(id: 2))
        XCTAssertEqual(canvas.selectedEntityId, 2)
        canvas.update(undoable: false) { $0.selectedEntityId = 1 }
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.selectedEntityId, 1)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertNil(canvas.selectedEntityId)
        XCTAssertTrue(canvas.restore(.redo))
        XCTAssertNil(canvas.selectedEntityId)
        canvas.update(undoable: false) { $0.selectedEntityId = 9 }
        XCTAssertNil(canvas.selectedEntityId)
    }

    func testDraggingASliderIsOneStepForTheElement() {
        canvas.add(Item(id: 1))
        for (size, final) in [(0.6, false), (0.7, false), (1.8, true)] {
            XCTAssertEqual(canvas.setSize(size, final: final), .element)
        }
        XCTAssertEqual(canvas.currentSizeValue, 1)
        XCTAssertEqual(canvas.undo.count, 2)
        XCTAssertEqual(canvas.setSize(-1, final: true), .element)
        XCTAssertEqual(canvas.currentSizeValue, 0)
        XCTAssertEqual(canvas.undo.count, 3)
        XCTAssertEqual(canvas.toolState, CanvasTool.pen.defaultState)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.currentSizeValue, 0.5)
    }

    func testAnOpenedColorPickerStartsANewStep() {
        canvas.add(Item(id: 1))
        XCTAssertEqual(canvas.setColor(red, final: false), .element)
        XCTAssertEqual(canvas.setColor(blue, final: false), .element)
        XCTAssertEqual(canvas.undo.count, 2)
        canvas.endContinuousChange()
        XCTAssertEqual(canvas.setColor(red, final: false), .element)
        XCTAssertEqual(canvas.undo.count, 3)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.currentColor, blue)
    }

    func testWithoutASelectionColorAndSizeBelongToTheChosenTool() {
        canvas.startDrawing(with: .marker)
        XCTAssertEqual(canvas.setColor(red, final: false), .tool)
        XCTAssertEqual(canvas.setSize(1.5, final: true), .tool)
        XCTAssertEqual(canvas.settings[.marker].color, red)
        XCTAssertEqual(canvas.settings[.marker].size, 1)
        XCTAssertEqual(canvas.settings[.pen], CanvasTool.pen.defaultState)
        canvas.startDrawing(with: nil)
        XCTAssertEqual(canvas.tool, .marker)
        XCTAssertFalse(canvas.canUndo)
    }

    func testAColorForAToolWithoutOneSwitchesToThePen() {
        canvas.startDrawing(with: .eraser)
        XCTAssertEqual(canvas.currentColor, CanvasTool.pen.defaultState.color)
        XCTAssertEqual(canvas.setSize(0.3, final: true), .tool)
        XCTAssertEqual(canvas.tool, .eraser)
        XCTAssertEqual(canvas.setColor(blue, final: true), .tool)
        XCTAssertEqual(canvas.tool, .pen)
        XCTAssertEqual(canvas.currentColor, blue)
        XCTAssertEqual(canvas.settings[.eraser].color, .white)
        XCTAssertEqual(canvas.settings[.eraser].size, 0.3)
    }

    func testAnElementWithoutAColorPassesItToTheToolAndLosesTheSelection() {
        canvas.add(Item(id: 1, color: nil, sizeValue: nil))
        XCTAssertNil(canvas.currentSizeValue)
        XCTAssertEqual(canvas.setColor(red, final: true), .tool)
        XCTAssertNil(canvas.selectedEntityId)
        XCTAssertEqual(canvas.drawingColor, red)
        XCTAssertEqual(canvas.undo.count, 1)
    }

    func testStartingToDrawDropsTheSelection() {
        canvas.add(Item(id: 1))
        canvas.startDrawing(with: .neon)
        XCTAssertEqual(canvas.tool, .neon)
        XCTAssertNil(canvas.selectedEntityId)
    }

    func testDeletingAndClearingAreStepsAndDropTheSelection() {
        XCTAssertFalse(canvas.clear())
        XCTAssertFalse(canvas.deleteSelected())
        stroke("a")
        canvas.add(Item(id: 1))
        canvas.add(Item(id: 2))
        canvas.delete(1)
        XCTAssertEqual(canvas.selectedEntityId, 2)
        XCTAssertTrue(canvas.deleteSelected())
        XCTAssertNil(canvas.selectedEntityId)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.entities.map(\.id), [2])
        canvas.update(undoable: false) { $0.selectedEntityId = 2 }
        XCTAssertTrue(canvas.clear())
        XCTAssertNil(canvas.selectedEntityId)
        XCTAssertEqual(canvas.snapshot, .init(touches: [], entities: []))
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.snapshot, .init(touches: ["a"], entities: [Item(id: 2)]))
    }

    func testStrokesOrElementsAloneCanBeCleared() {
        stroke("a")
        XCTAssertTrue(canvas.clear())
        XCTAssertFalse(canvas.canClear)
        canvas.add(Item(id: 1))
        XCTAssertTrue(canvas.clear())
        XCTAssertFalse(canvas.canClear)
    }

    func testMovingToTheFrontIsAStep() {
        (1 ... 3).forEach { canvas.add(Item(id: $0)) }
        canvas.moveToFront(1)
        XCTAssertEqual(canvas.entities.map(\.id), [2, 3, 1])
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(canvas.entities.map(\.id), [1, 2, 3])
    }

    func testChangingTheSelectedElementIsAStep() {
        XCTAssertFalse(canvas.changeSelected { $0.color = nil })
        XCTAssertFalse(canvas.changeSelectedText { $0.color = nil })
        canvas.add(Item(id: 1))
        XCTAssertFalse(canvas.changeSelectedText { $0.color = nil })
        XCTAssertTrue(canvas.changeSelected { $0.color = red })
        XCTAssertEqual(canvas.currentColor, red)
        XCTAssertEqual(canvas.undo.count, 2)
    }

    func testANewTextIsOneStepWithItsStyle() {
        canvas.startText(Item(id: 1, typedText: ""))
        type("Hel")
        XCTAssertTrue(canvas.changeSelectedText { $0.sizeValue = 0.9 })
        XCTAssertEqual(canvas.setColor(red, final: true), .element)
        type("Hello")
        XCTAssertEqual(canvas.selectedEntityId, 1)
        XCTAssertFalse(canvas.deleteSelected())
        canvas.startDrawing(with: nil)
        XCTAssertEqual(canvas.currentColor, red)
        XCTAssertFalse(canvas.canUndo)
        XCTAssertFalse(canvas.restore(.undo))
        XCTAssertTrue(canvas.finishText(commit: true))
        XCTAssertNil(canvas.editingEntityId)
        XCTAssertEqual(canvas.selectedEntityId, 1)
        XCTAssertEqual(canvas.undo, [.init(touches: [], entities: [])])
        XCTAssertTrue(canvas.changeSelectedText { $0.sizeValue = 0.1 })
        XCTAssertEqual(canvas.undo.count, 2)
    }

    func testAnUnchangedCancelledOrEmptyTextKeepsTheRedoneSteps() {
        write(1, "First")
        stroke("a")
        XCTAssertTrue(canvas.restore(.undo))
        write(2, "Draft", commit: false)
        write(3, "")
        XCTAssertTrue(canvas.editText(1))
        XCTAssertFalse(canvas.editText(1))
        XCTAssertTrue(canvas.finishText(commit: true))
        XCTAssertFalse(canvas.finishText(commit: true))
        XCTAssertEqual(texts, ["First"])
        XCTAssertEqual(canvas.undo.count, 1)
        XCTAssertTrue(canvas.restore(.redo))
        XCTAssertEqual(canvas.touches, ["a"])
    }

    func testCancellingAnEditedTextRestoresOnlyThatText() {
        write(1, "First")
        canvas.add(Item(id: 2))
        XCTAssertFalse(canvas.editText(2))
        XCTAssertTrue(canvas.editText(1))
        XCTAssertEqual(canvas.selectedEntityId, 1)
        XCTAssertFalse(canvas.restore(.undo))
        type("Draft")
        canvas.delete(2)
        XCTAssertEqual(canvas.undo.last?.entities.map(\.typedText), ["First", nil])
        XCTAssertTrue(canvas.finishText(commit: false))
        XCTAssertEqual(texts, ["First"])
        XCTAssertEqual(canvas.selectedEntityId, 1)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(texts, ["First", nil])
    }

    func testEmptyingATextDeletesItAsOneStep() {
        write(1, "First")
        XCTAssertTrue(canvas.editText(1))
        type("")
        XCTAssertTrue(canvas.finishText(commit: true))
        XCTAssertTrue(canvas.entities.isEmpty)
        XCTAssertNil(canvas.selectedEntityId)
        XCTAssertTrue(canvas.restore(.undo))
        XCTAssertEqual(texts, ["First"])
        write(2, "Second")
        XCTAssertEqual(canvas.undo.last?.entities.map(\.typedText), ["First"])
    }

    func testMovingAnElementToTheFrontKeepsTheSelection() {
        (1 ... 3).forEach { canvas.add(Item(id: $0)) }
        canvas.moveToFront(1)
        XCTAssertEqual(canvas.selectedEntityId, 3)
    }

    func testAStepWhileATextIsTypedDropsTheRedoneSteps() {
        canvas.add(Item(id: 2))
        stroke("a")
        XCTAssertTrue(canvas.restore(.undo))
        canvas.startText(Item(id: 1, typedText: ""))
        canvas.delete(2)
        XCTAssertFalse(canvas.canRedo)
    }

    func testASizeForASelectedElementWithoutOneLeavesTheToolAlone() {
        canvas.add(Item(id: 1, color: nil, sizeValue: nil))
        XCTAssertEqual(canvas.setSize(0.9, final: true), .element)
        XCTAssertEqual(canvas.toolState, CanvasTool.pen.defaultState)
    }
}
