import PlatformServices
import SwiftSignalKit
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasSaveTests: XCTestCase {
    private var answers: [(isCurrent: () -> Bool, finish: (Bool) -> Void)] = []
    private var events: [String] = []
    private var results: [Bool] = []

    private func makeSession(exports: Bool = true) throws -> EditImageCanvasSession {
        let image = try canvasBitmap(80, 60)
        var options = EditImageCanvasOptions(onCancelled: { [unowned self] in self.events.append("cancelled") })
        if exports {
            options.exportImage = { [unowned self] _, _, isCurrent, finish in
                self.answers.append((isCurrent, finish))
                return EmptyDisposable
            }
        }
        return EditImageCanvasSession(image: image, actions: [], entities: [], context: nil,
            updatedImage: { [unowned self] touches, _ in self.events.append("updated \(touches.count)") },
            closeHandler: { [unowned self] in self.events.append("closed") }, options: options,
            savedTools: ([:], 0), persistToolSettings: false)
    }

    private func drawDot(_ session: EditImageCanvasSession) {
        let frame = session.canvas.contentFrame
        session.canvas.press(at: CGPoint(x: frame.midX, y: frame.midY))
        session.canvas.release()
    }

    func testAStrokeThatNoStepNeedsIsDroppedAndTheOthersStay() throws {
        let session = try makeSession()
        drawDot(session)
        let first = Set(session.strokes.keys)
        drawDot(session)
        let second = Set(session.strokes.keys).subtracting(first)
        session.send(.undo)
        XCTAssertEqual(session.strokes.count, 2)
        drawDot(session)
        XCTAssertEqual(session.strokes.count, 2)
        XCTAssertTrue(first.isSubset(of: session.strokes.keys))
        XCTAssertTrue(second.isDisjoint(with: session.strokes.keys))
    }

    func testAnEventThatChangesNothingIsNotReadBack() throws {
        let session = try makeSession()
        var published = 0
        session.stateUpdater = { _ in published += 1 }
        let frame = session.canvas.contentFrame
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        session.canvas.drag(to: middle)
        session.canvas.release()
        XCTAssertEqual(published, 0)
        session.addShape(["kind": "rectangle", "width": 40, "height": 30, "lineWidth": 0.3, "tailX": 0.25, "tailY": 60, "half": 30])
        session.canvas.press(at: middle)
        published = 0
        session.canvas.drag(to: middle)
        XCTAssertEqual(published, 0)
        session.canvas.drag(to: CGPoint(x: middle.x + 10, y: middle.y))
        XCTAssertEqual(published, 1)
        session.canvas.drag(to: CGPoint(x: middle.x + 10, y: middle.y))
        session.canvas.release()
        session.send(.deselect)
        published = 0
        XCTAssertEqual(session.send(.deselect), .unchanged)
        XCTAssertEqual(session.send(.zoomOut), .unchanged)
        session.canvas.secondaryPress(at: CGPoint(x: frame.minX + 1, y: frame.minY + 1), event: nil)
        session.canvas.release()
        XCTAssertEqual(published, 0)
    }

    func testEveryElementInSwiftIsTheOneTheSessionAnswered() throws {
        let editors = Platform.textEditors
        Platform.textEditors = nil
        defer { Platform.textEditors = editors }
        let session = try makeSession()
        let frame = session.canvas.contentFrame
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        func same(_ line: UInt = #line) {
            let held = session.state.snapshot
            session.list()
            XCTAssertEqual(session.state.snapshot, held, line: line)
        }
        drawDot(session)
        same()
        session.addShape(["kind": "bubble", "width": 40, "height": 30, "lineWidth": 0.3, "tailX": 0.25, "tailY": 60, "half": 30])
        same()
        session.canvas.press(at: middle)
        session.canvas.drag(to: CGPoint(x: middle.x + 7, y: middle.y + 5))
        same()
        session.canvas.release()
        session.send(.flipSelected)
        same()
        session.perform(.list([.string("addText")]))
        session.updateEditorText("Text")
        same()
        session.finishTextEditing(commit: true)
        same()
        session.send(.undo)
        same()
    }

    private func save(_ session: EditImageCanvasSession) {
        session.commitDone { [unowned self] in self.results.append($0) }
    }

    func testAChangeWhileSavingKeepsTheEditorOpen() throws {
        let session = try makeSession()
        save(session)
        save(session)
        XCTAssertEqual(answers.count, 1)
        XCTAssertTrue(answers[0].isCurrent())
        drawDot(session)
        XCTAssertFalse(answers[0].isCurrent())
        answers[0].finish(true)
        XCTAssertEqual(results, [false])
        XCTAssertEqual(events, [])
        save(session)
        XCTAssertTrue(answers[1].isCurrent())
        answers[0].finish(true)
        XCTAssertEqual(results, [false])
        answers[1].finish(true)
        XCTAssertEqual(results, [false, true])
        session.close()
        XCTAssertEqual(events, ["updated 1", "closed"])
    }

    func testCancelWhileSavingIgnoresTheLateAnswer() throws {
        let session = try makeSession()
        save(session)
        session.finishCancel()
        XCTAssertFalse(answers[0].isCurrent())
        answers[0].finish(true)
        answers[0].finish(false)
        session.finishCancel()
        session.close()
        save(session)
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(results, [])
        XCTAssertEqual(events, ["cancelled", "closed"])
    }

    func testAFailedSaveCanBeRepeated() throws {
        let session = try makeSession()
        save(session)
        answers[0].finish(false)
        XCTAssertEqual(events, [])
        save(session)
        answers[1].finish(true)
        XCTAssertEqual(results, [false, true])
        XCTAssertEqual(events, ["updated 0", "closed"])
    }

    func testWithoutAnExportTheEditIsAppliedOnce() throws {
        let session = try makeSession(exports: false)
        drawDot(session)
        save(session)
        save(session)
        session.finishCancel()
        session.close()
        XCTAssertEqual(results, [true])
        XCTAssertEqual(events, ["updated 1", "closed"])
    }
}
