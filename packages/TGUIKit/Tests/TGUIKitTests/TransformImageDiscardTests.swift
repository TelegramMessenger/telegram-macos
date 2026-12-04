import Cocoa
import XCTest
import SwiftSignalKit
@testable import TGUIKit
@testable import LoomNative

final class TransformImageDiscardTests: XCTestCase {
    override func setUp() { TGUIKitTestBootstrap.install() }

    func testNilTransformationPreservesViewAndLayerContentsWithoutCaching() throws {
        let image = try TransformImageAssignmentTests().makeImage(.blue)
        let arguments = TransformImageViewTests().arguments()
        let view = TransformImageView()
        let layer = TransformImageLayer()
        view.image = image
        layer.image = image
        view.set(arguments: arguments)
        layer.set(arguments: arguments)
        var updates = 0
        var cached = 0
        view.imageUpdated = { _ in updates += 1 }
        layer.imageUpdated = { _ in updates += 1 }
        view.setSignal(.single(ImageDataTransformation()), synchronousLoad: true, cacheImage: { _ in cached += 1 })
        layer.setSignal(.single(ImageDataTransformation()), synchronousLoad: true, cacheImage: { _ in cached += 1 })
        XCTAssertTrue(view.image === image)
        XCTAssertTrue(layer.image === image)
        XCTAssertTrue(view.layer?.contents as AnyObject? === image)
        XCTAssertTrue(layer.contents as AnyObject? === image)
        XCTAssertEqual(updates, 0)
        XCTAssertEqual(cached, 0)
        view.dispose()
        layer.dispose()
    }

    func testQueuedObsoleteRenderPreservesFrameUntilReplacementIsPrepared() throws {
        for protected in [false, true] {
            let view = TransformImageView()
            let previous = try TransformImageAssignmentTests().makeImage(.blue)
            view.image = previous
            view.set(arguments: TransformImageViewTests().arguments())
            var subscriber: Subscriber<ImageDataTransformation, NoError>?
            let source = Signal<ImageDataTransformation, NoError> {
                subscriber = $0
                return EmptyDisposable
            }
            let entered = DispatchSemaphore(value: 0)
            let resume = DispatchSemaphore(value: 0)
            let returned = expectation(description: "Obsolete render finished")
            let blank = expectation(description: "No blank frame or cache entry")
            blank.isInverted = true
            let replacement = expectation(description: "Replacement displayed")
            view.imageUpdated = { value in if value == nil { blank.fulfill() } }
            view.setSignal(source, cacheImage: { result in
                XCTAssertNotNil(result.image)
                if result.image != nil { replacement.fulfill() }
            }, isProtected: protected)
            subscriber?.putNext(ImageDataTransformation(execute: { _, _ in
                entered.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
                returned.fulfill()
                return nil
            }))
            XCTAssertEqual(entered.wait(timeout: .now() + 3), .success)
            var prepared: (() -> Void)?
            let next = TransformImageSignalTests().transform(.red)
            subscriber?.putNext(ImageDataTransformation(prepare: { _, _, completion in
                prepared = completion
            }, execute: next.execute))
            XCTAssertNotNil(prepared)
            resume.signal()
            wait(for: [returned, blank], timeout: 0.2)
            XCTAssertTrue(view.image === previous)
            prepared?()
            wait(for: [replacement], timeout: 3)
            XCTAssertNotNil(view.image)
            XCTAssertFalse(view.image === previous)
            view.dispose()
        }
    }

    func testExplicitClearingAndTransparentFramesStillWork() throws {
        let view = TransformImageView()
        let image = try TransformImageAssignmentTests().makeImage(.blue)
        view.set(arguments: TransformImageViewTests().arguments())
        view.image = image
        view.setSignal(.single(ImageDataTransformation()), clearInstantly: true, synchronousLoad: true)
        XCTAssertNil(view.image)
        view.image = image
        view.setSignal(signal: .single(TransformImageResult(nil, false)))
        XCTAssertNil(view.image)
        view.image = image
        view.clear()
        XCTAssertNil(view.image)
        var cached = 0
        view.setSignal(.single(ImageDataTransformation(execute: { arguments, _ in
            DrawingContext(size: arguments.drawingSize, scale: 1, clear: true)
        })), synchronousLoad: true, cacheImage: { _ in cached += 1 })
        XCTAssertNotNil(view.image)
        XCTAssertEqual(cached, 1)
        view.dispose()
    }
}
