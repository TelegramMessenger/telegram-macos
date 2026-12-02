import XCTest
import Foundation
import SwiftSignalKit

final class ViewController {
    let ready = Promise<Bool>()
    var _frameRect = CGRect.zero
    func loadViewIfNeeded() {}
}
struct NSEvent {
    struct Phase: OptionSet {
        let rawValue: UInt8
        static let mayBegin = Phase(rawValue: 1)
        static let began = Phase(rawValue: 2)
        static let changed = Phase(rawValue: 4)
        static let ended = Phase(rawValue: 8)
        static let cancelled = Phase(rawValue: 16)
    }

    let phase: Phase
    var timestamp: TimeInterval = 1
    var scrollingDeltaX: CGFloat = 0
    var scrollingDeltaY: CGFloat = 0
    var momentumPhase: Phase = []
    var locationInWindow = CGPoint.zero
}

enum KeyHandlerResult { case invoked, rejected }

final class GenericView {
    let frame = CGRect(x: 0, y: 0, width: 100, height: 80)
}

final class SectionViewController {
    struct Item {
        let controller = ViewController()
    }

    enum Appearance { case appearing }

    __SECTION_GESTURE__
    private static let velocityWindow: TimeInterval = 0.1
    private static let switchVelocity: CGFloat = 180
    private static let switchFraction: CGFloat = 0.35
    private var gesture: Gesture?
    private var swallowsMomentum = false
    private var offset: CGFloat = 0
    private var parkedIndex: Int?
    private let attached: Set<Int> = [0, 1]
    private let sections = [Item(), Item()]
    private let frame = CGRect(x: 0, y: 0, width: 100, height: 80)
    private let genericView = GenericView()
    private var selectorPositionHandler: ((CGFloat, Bool) -> Void)?
    private var pendingIndex: Int?
    private let disposable = MetaDisposable()
    private(set) var selectedIndex = 0

    init(neighborReady: Bool = true) {
        if neighborReady { finishLoadingNeighbor() }
    }

    func finishLoadingNeighbor() { sections[1].controller.ready.set(.single(true)) }

    func send(_ event: NSEvent) { _ = handleScroll(event) }
    func canBeginPaging(towards delta: CGFloat, at point: CGPoint) -> Bool { true }
    func fingerDelta(_ event: NSEvent) -> CGFloat { event.scrollingDeltaX }
    func cancelPendingSelect() {
        pendingIndex = nil
        disposable.set(nil)
    }
    func catchSettle() {}
    func attach(_ index: Int, parked: Bool) {}
    func preparePage(_ index: Int) -> ViewController { sections[index].controller }
    func layoutPages() {}
    func setAppearance(_ index: Int, _ appearance: Appearance, animated: Bool) {}
    func performSelect(_ index: Int, animated: Bool) { settle(to: index, animated: animated) }
    func settle(to index: Int, animated: Bool) {
        selectedIndex = index
        offset = 0
    }

    __SECTION_HANDLER__
    __SECTION_SELECT__

    deinit { disposable.dispose() }
}

final class PeerMediaTabTests: XCTestCase {
    func testCancelledSectionSwipeKeepsSelectedPage() {
        let sections = SectionViewController()
        sections.send(.init(phase: .began, scrollingDeltaX: -60))
        sections.send(.init(phase: .cancelled, timestamp: 1.05))
        XCTAssertEqual(sections.selectedIndex, 0)
    }

    func testEndedSectionSwipeStillSelectsNeighbor() {
        let sections = SectionViewController()
        sections.send(.init(phase: .began, scrollingDeltaX: -60))
        sections.send(.init(phase: .ended, timestamp: 1.05))
        XCTAssertEqual(sections.selectedIndex, 1)
    }

    func testEndedSectionSwipeWaitsForTheNeighbor() {
        let sections = SectionViewController(neighborReady: false)
        sections.send(.init(phase: .began, scrollingDeltaX: -60))
        sections.send(.init(phase: .ended, timestamp: 1.05))
        XCTAssertEqual(sections.selectedIndex, 0)

        sections.finishLoadingNeighbor()
        XCTAssertEqual(sections.selectedIndex, 1)
    }
}
