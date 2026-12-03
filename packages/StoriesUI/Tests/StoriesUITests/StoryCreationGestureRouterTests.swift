import XCTest
import Cocoa
@testable import StoriesUI

final class StoryCreationGestureRouterTests: XCTestCase {
    private final class Host: StoryScrollSwipeHost {
        var swipeBounds = CGSize(width: 400, height: 700)
        var swipeIsEditor = false
        var swipeEditorMode: StoryEditorDismissal?
        var swipeCanDismissCamera = true
        var enhanceAccepts = true
        var settlesOnUpdate = false
        var log: [String] = []

        func swipeUpdateEditor(_ mode: StoryEditorDismissal, translation: CGFloat) -> Bool {
            log.append("editor \(Int(translation))")
            return settlesOnUpdate
        }

        func swipeSettleEditor(complete: Bool, mode: StoryEditorDismissal) {
            log.append("settleEditor \(complete) \(mode)")
        }

        func swipeUpdateCamera(progress: CGFloat) {
            log.append(String(format: "camera %.2f", progress))
        }

        func swipeSettleCamera(complete: Bool) {
            log.append("settleCamera \(complete)")
        }

        func swipeEnhance(delta: CGFloat, width: CGFloat) -> Bool {
            log.append("enhance \(Int(delta))")
            return enhanceAccepts
        }

        func swipeEndEnhance() {
            log.append("endEnhance")
        }
    }

    private func make() -> (StoryScrollSwipeRouter, Host) {
        let router = StoryScrollSwipeRouter()
        let host = Host()
        router.host = host
        return (router, host)
    }

    private func sample(_ phase: String, _ dx: CGFloat, _ dy: CGFloat, _ time: TimeInterval, inStage: Bool = true) -> StoryScrollSwipeRouter.Sample {
        StoryScrollSwipeRouter.Sample(phase: phase, dx: dx, dy: dy, time: time, inStage: inStage)
    }

    func testAHorizontalSwipeOnTheCameraDragsItAwayAndCompletesPastAThirdOfTheWidth() {
        let (router, host) = make()
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", -8, 0, 1.01))
        XCTAssertEqual(host.log, [])
        router.handle(sample("changed", -52, 0, 1.02))
        router.handle(sample("changed", -100, 0, 1.03))
        XCTAssertEqual(host.log, ["camera 0.15", "camera 0.40"])
        router.handle(sample("ended", 0, 0, 1.04))
        XCTAssertEqual(host.log.last, "settleCamera true")
        XCTAssertFalse(router.isCameraDismissing)
    }

    func testACameraSwipeThatStopsShortOrCannotDismissSettlesBack() {
        let (router, host) = make()
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", -60, 0, 1.01))
        router.handle(sample("ended", 0, 0, 1.02))
        XCTAssertEqual(host.log.last, "settleCamera false")
        host.log = []
        host.swipeCanDismissCamera = false
        router.handle(sample("began", 0, 0, 2))
        router.handle(sample("changed", -100, 0, 2.01))
        XCTAssertEqual(host.log, [])
    }

    func testAVerticalSwipeInTheEditorDragsTheEditorAndFastFlingsComplete() {
        let (router, host) = make()
        host.swipeIsEditor = true
        host.swipeEditorMode = .dismiss
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", 0, 14, 1.00))
        router.handle(sample("changed", 0, 30, 1.01))
        XCTAssertEqual(host.log, ["editor 14", "editor 44"])
        XCTAssertTrue(router.isEditorDismissing)
        router.handle(sample("ended", 0, 0, 1.02))
        XCTAssertEqual(host.log.last, "settleEditor true dismiss")
        XCTAssertFalse(router.isEditorDismissing)
    }

    func testAnEditorSwipeCancelledOrWithoutAModeDoesNotComplete() {
        let (router, host) = make()
        host.swipeIsEditor = true
        host.swipeEditorMode = .dismiss
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", 0, 400, 1.5))
        router.handle(sample("cancelled", 0, 0, 1.6))
        XCTAssertEqual(host.log.last, "settleEditor false dismiss")
    }

    func testTheEditorDraftConfirmationSettlesInsideTheUpdate() {
        let (router, host) = make()
        host.swipeIsEditor = true
        host.swipeEditorMode = .confirmDraft
        host.settlesOnUpdate = true
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", 0, 30, 1.01))
        XCTAssertFalse(router.isEditorDismissing)
        router.handle(sample("ended", 0, 0, 1.02))
        XCTAssertEqual(host.log, ["editor 30"])
    }

    func testAHorizontalSwipeOverTheEditorPreviewEnhancesAndEndsOnce() {
        let (router, host) = make()
        host.swipeIsEditor = true
        host.swipeEditorMode = .dismiss
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", 6, 0, 1.01))
        XCTAssertEqual(host.log, [])
        router.handle(sample("changed", 8, 0, 1.02))
        router.handle(sample("changed", 5, 0, 1.03))
        XCTAssertEqual(host.log, ["enhance 14", "enhance 5"])
        XCTAssertTrue(router.isEnhancing)
        router.handle(sample("ended", 0, 0, 1.04))
        XCTAssertEqual(host.log.last, "endEnhance")
        XCTAssertFalse(router.isEnhancing)
    }

    func testEnhanceNeedsThePointerOverTheStageAndAHorizontalGesture() {
        let (router, host) = make()
        host.swipeIsEditor = true
        host.swipeEditorMode = nil
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", 15, 0, 1.01, inStage: false))
        XCTAssertEqual(host.log, [])
        XCTAssertFalse(router.isEnhancing)
    }

    func testANewGestureSettlesAnUnfinishedDismissalFirst() {
        let (router, host) = make()
        router.handle(sample("began", 0, 0, 1))
        router.handle(sample("changed", -60, 0, 1.01))
        router.handle(sample("began", 0, 0, 2))
        XCTAssertEqual(host.log.last, "settleCamera false")
        XCTAssertFalse(router.isCameraDismissing)
    }

    func testAPlainWheelNeverStartsAGesture() {
        let (router, host) = make()
        router.handle(sample("", -90, 0, 1))
        XCTAssertEqual(host.log, [])
        XCTAssertEqual(router.delta, .zero)
    }

    func testFlingVelocityUsesTheLastTenthOfASecond() {
        var velocity = StoryDragVelocity()
        velocity.add(CGPoint(x: 0, y: 0), at: 0)
        velocity.add(CGPoint(x: 100, y: 0), at: 0.05)
        velocity.add(CGPoint(x: 110, y: 20), at: 0.2)
        velocity.add(CGPoint(x: 130, y: 20), at: 0.25)
        XCTAssertEqual(velocity.velocity.x, 400, accuracy: 0.001)
        XCTAssertEqual(velocity.velocity.y, 0, accuracy: 0.001)
        velocity.reset()
        XCTAssertEqual(velocity.velocity, .zero)
    }

    func testFramingGesturesEndWhenTheLastOneEnds() {
        var set = StoryFramingGestureSet()
        set.begin(.drag)
        set.begin(.magnify)
        XCTAssertTrue(set.contains(.drag))
        XCTAssertFalse(set.end(.drag, cancelled: false))
        XCTAssertFalse(set.isEmpty)
        XCTAssertTrue(set.end(.magnify, cancelled: false))
        XCTAssertTrue(set.isEmpty)
        XCTAssertFalse(set.end(.magnify, cancelled: false))
    }

    func testCancelledSticksUntilTheNextGestureBegins() {
        var set = StoryFramingGestureSet()
        set.begin(.rotate)
        XCTAssertTrue(set.end(.rotate, cancelled: true))
        XCTAssertTrue(set.cancelled)
        set.begin(.drag)
        XCTAssertFalse(set.cancelled)
        set.reset()
        XCTAssertTrue(set.isEmpty)
    }
}
