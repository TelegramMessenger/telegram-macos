import CoreGraphics
import LoomAppKit
import SwiftSignalKit
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasSaveTests: XCTestCase {
    private var answers: [(isCurrent: () -> Bool, finish: (Bool) -> Void)] = []
    private var events: [String] = []
    private var results: [Bool] = []
    private let stroke = EditImageDrawTouch(action: .draw, point: CGPoint(x: 4, y: 5), canvasSize: CGSize(width: 80, height: 60), color: PlatformColor(red: 1, green: 0, blue: 0), width: 3)

    private func makeSession(exports: Bool = true) throws -> EditImageCanvasSession {
        let image = try XCTUnwrap(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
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
            initialToolSettings: (EditImageCanvasToolSettings.defaults(), .pen), persistToolSettings: false)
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
        session.commitStroke(stroke)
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
        session.commitStroke(stroke)
        save(session)
        save(session)
        session.finishCancel()
        session.close()
        XCTAssertEqual(results, [true])
        XCTAssertEqual(events, ["updated 1", "closed"])
    }
}
