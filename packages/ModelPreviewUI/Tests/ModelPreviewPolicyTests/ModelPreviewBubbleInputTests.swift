import ModelPreviewPolicy
import XCTest

final class ModelPreviewBubbleInputTests: XCTestCase {
    private typealias Input = ModelPreviewBubbleInput

    func testControlClicksAndRepeatedReleasesPassThroughWithoutActivating() {
        for input in [Input.press(control: true), .release(control: true, clickCount: 1), .release(control: false, clickCount: 2)] {
            let action = input.action(hasSource: false, failed: false) {
                XCTFail("Unexpected activation")
                return true
            }
            XCTAssertEqual(action, .passThrough)
        }
    }

    func testSingleReleaseSelectsFetchOrFallbackWithoutActivating() {
        for count in [0, 1] {
            let release = Input.release(control: false, clickCount: count)
            func activate() -> Bool { XCTFail("Unexpected activation"); return false }
            XCTAssertEqual(release.action(hasSource: false, failed: false, activate: activate), .fetch)
            XCTAssertEqual(release.action(hasSource: true, failed: true, activate: activate), .fallback)
            XCTAssertEqual(release.action(hasSource: true, failed: false, activate: activate), .consume)
        }
    }

    func testPressAndMagnifyUseTheOrbitAfterActivation() {
        var activations = 0
        var ready = false
        func activate() -> Bool { activations += 1; return ready }
        let press = Input.press(control: false)
        XCTAssertEqual(press.action(hasSource: true, failed: false, activate: activate), .consume)
        XCTAssertEqual(Input.magnify.action(hasSource: true, failed: false, activate: activate), .passThrough)
        ready = true
        XCTAssertEqual(press.action(hasSource: true, failed: false, activate: activate), .deliver)
        XCTAssertEqual(Input.magnify.action(hasSource: true, failed: false, activate: activate), .deliver)
        XCTAssertEqual(activations, 4)
        XCTAssertEqual(press.action(hasSource: true, failed: true, activate: activate), .consume)
        XCTAssertEqual(activations, 5)
        XCTAssertEqual(Input.magnify.action(hasSource: true, failed: true, activate: activate), .deliver)
        XCTAssertEqual(activations, 6)
    }

    func testLeavingDuringADragDefersDetachmentUntilTheDragEnds() {
        var hover = ModelPreviewHover()
        XCTAssertEqual(hover.update(.entered), .attach)
        XCTAssertTrue(hover.isInside)
        XCTAssertEqual(hover.update(.exited(interacting: true)), .keep)
        XCTAssertFalse(hover.isInside)
        XCTAssertEqual(hover.update(.interactionEnded), .detach)
    }

    func testReentryKeepsTheSceneButLosingTheWindowClearsHover() {
        var hover = ModelPreviewHover()
        XCTAssertEqual(hover.update(.entered), .attach)
        XCTAssertEqual(hover.update(.exited(interacting: true)), .keep)
        XCTAssertEqual(hover.update(.entered), .attach)
        XCTAssertEqual(hover.update(.interactionEnded), .keep)
        XCTAssertEqual(hover.update(.windowDetached), .detach)
        XCTAssertFalse(hover.isInside)
        XCTAssertEqual(hover.update(.entered), .attach)
        XCTAssertEqual(hover.update(.exited(interacting: false)), .detach)
    }

    private final class Owner {}

    func testHandoffLetsPreviousOwnerReleaseBeforeTransferringTheScene() {
        let ownership = ModelPreviewLiveOwner<Owner>()
        let first = Owner(), second = Owner()
        ownership.transfer(to: first) { _ in XCTFail() }
        ownership.transfer(to: first) { _ in XCTFail() }
        var detached = false
        ownership.transfer(to: second) { owner in
            XCTAssertTrue(owner === first)
            XCTAssertTrue(ownership.release(owner))
            detached = true
        }
        XCTAssertTrue(detached)
        XCTAssertFalse(ownership.release(first))
        XCTAssertTrue(ownership.release(second))
        XCTAssertFalse(ownership.release(second))
    }

    func testTheSceneDoesNotRetainItsOwner() {
        let ownership = ModelPreviewLiveOwner<Owner>()
        weak var previousOwner: Owner?
        do {
            let owner = Owner()
            previousOwner = owner
            ownership.transfer(to: owner) { _ in XCTFail() }
        }
        XCTAssertNil(previousOwner)
        ownership.transfer(to: Owner()) { _ in XCTFail() }
    }
}
