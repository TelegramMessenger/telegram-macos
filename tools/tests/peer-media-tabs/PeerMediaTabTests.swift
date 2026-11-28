import XCTest
import Foundation
import SwiftSignalKit

enum PeerMediaCollectionMode: Equatable { case photos, files, links }
final class ViewController {
    let ready = Promise<Bool>()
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
}

enum KeyHandlerResult { case invoked, rejected }

final class GenericView {
    let mainTable = 0
    let frame = CGRect(x: 0, y: 0, width: 100, height: 80)
    let view = Pages()
    let tabsView = Tabs()

    private(set) var headerPinned = false
    var superview: NSObject? = NSObject()
    func setHeaderPinned(_ pinned: Bool, animated: Bool) { headerPinned = pinned }
    func removeFromSuperview() { superview = nil }
}

final class Pages {
    let contentBounds = CGRect(x: 0, y: 0, width: 100, height: 80)
    let hasNextPage = true
    let hasPreviousPage = false
    var offset: CGFloat = 0

    func finishTransition() {}
    func updateSwipeOffset(_ offset: CGFloat) { self.offset = offset }
    func cancelSwipe(animated: Bool) { offset = 0 }
}

final class Tabs {
    var position: CGFloat = 0
    func setSelection(position: CGFloat, animated: Bool) { self.position = position }
}

final class SectionViewController {
    __SECTION_GESTURE__
    private static let velocityWindow: TimeInterval = 0.1
    private static let switchVelocity: CGFloat = 180
    private static let switchFraction: CGFloat = 0.35
    private var gesture: Gesture?
    private var swallowsMomentum = false
    private var offset: CGFloat = 0
    private var parkedIndex: Int?
    private let attached: Set<Int> = [0, 1]
    private let sections = [0, 1]
    private let genericView = GenericView()
    private var selectorPositionHandler: ((CGFloat, Bool) -> Void)?
    private(set) var selectedIndex = 0

    func send(_ event: NSEvent) { _ = handleScroll(event) }
    func canBeginPaging(towards delta: CGFloat) -> Bool { true }
    func fingerDelta(_ event: NSEvent) -> CGFloat { event.scrollingDeltaX }
    func cancelPendingSelect() {}
    func catchSettle() {}
    func attach(_ index: Int, parked: Bool) {}
    func layoutPages() {}
    func settle(to index: Int, animated: Bool) {
        selectedIndex = index
        offset = 0
    }

    __SECTION_HANDLER__
}

private let tabSwipeVelocityWindow: TimeInterval = 0.1
private let tabSwipeSwitchVelocity: CGFloat = 180
private let tabSwipeSwitchFraction: CGFloat = 0.35
final class MediaController {
    var mode: PeerMediaCollectionMode? = .photos
    var currentController: ViewController? { mode.map(controller(for:)) }
    private let currentTabs: (tabs: [PeerMediaCollectionMode], selected: PeerMediaCollectionMode?)? = ([.photos, .files, .links], .photos)
    private var pendingInitialMode: PeerMediaCollectionMode?
    __MEDIA_GESTURE__
    var interactiveTarget: PeerMediaCollectionMode? { interactiveSwitchMode }

    private let isProfileIntended = true
    private(set) var appearances = 0
    private(set) var disappearances = 0
    func viewWillAppear(_ animated: Bool) {}
    func viewWillDisappear(_ animated: Bool) {}
    func viewDidAppear(_ animated: Bool) { appearances += 1 }
    func viewDidDisappear(_ animated: Bool) { disappearances += 1 }

    __PROFILE_VISIBILITY__

    func receiveTabs(_ tabs: [PeerMediaCollectionMode]) {
        __EMPTY_PROFILE__
    }

    func send(_ event: NSEvent) { _ = handleTabSwipe(event) }
    func isOverTabSwipeArea() -> Bool { true }
    func tabSwipeFingerDelta(_ event: NSEvent) -> CGFloat { event.scrollingDeltaX }

    __MEDIA_HANDLER__

    let modeValue = ValuePromise<PeerMediaCollectionMode?>(.photos, ignoreRepeated: true)
    let toggleDisposable = MetaDisposable()
    let genericView = GenericView()
    var currentMainTableView: ((Int, Bool, Bool) -> Void)?
    let controllers: [PeerMediaCollectionMode: ViewController] = [.photos: ViewController(), .files: ViewController(), .links: ViewController()]
    var applied: [PeerMediaCollectionMode] = []

    func controller(for mode: PeerMediaCollectionMode) -> ViewController { controllers[mode]! }
    func applyReadyController(mode: PeerMediaCollectionMode, animated: Bool) {
        self.mode = mode
        applied.append(mode)
    }
    func select(_ mode: PeerMediaCollectionMode) { toggle(with: mode, animated: true) }
    __TOGGLE__
    deinit { toggleDisposable.dispose() }
}

final class PeerMediaTabTests: XCTestCase {
    private func requestedMode(_ media: MediaController) -> PeerMediaCollectionMode? {
        var mode: PeerMediaCollectionMode?
        let disposable = (media.modeValue.get() |> take(1)).start(next: { mode = $0 })
        disposable.dispose()
        return mode
    }

    func testCancelledMediaSwipeRestoresOriginalTab() {
        let media = MediaController()
        media.send(.init(phase: .began, scrollingDeltaX: -60))
        XCTAssertEqual(media.genericView.view.offset, -60)
        media.send(.init(phase: .cancelled, timestamp: 1.05))

        XCTAssertEqual(requestedMode(media), .photos)
        XCTAssertNil(media.interactiveTarget)
        XCTAssertEqual(media.genericView.view.offset, 0)
        XCTAssertEqual(media.genericView.tabsView.position, 0)
    }

    func testEndedMediaSwipeStillSelectsNeighbor() {
        let media = MediaController()
        media.send(.init(phase: .began, scrollingDeltaX: -60))
        media.send(.init(phase: .ended, timestamp: 1.05))

        XCTAssertEqual(requestedMode(media), .files)
        XCTAssertEqual(media.interactiveTarget, .files)
    }

    func testReselectingVisibleTabUnblocksSwipesWhileDestinationLoads() {
        let media = MediaController()
        media.send(.init(phase: .began, scrollingDeltaX: -60))
        media.send(.init(phase: .ended, timestamp: 1.05))
        media.select(.files)

        media.select(.photos)
        media.controller(for: .files).ready.set(.single(true))

        XCTAssertNil(media.interactiveTarget)
        XCTAssertEqual(media.genericView.view.offset, 0)
        XCTAssertEqual(media.genericView.tabsView.position, 0)
        XCTAssertEqual(media.applied, [])
        media.send(.init(phase: .began, timestamp: 2, scrollingDeltaX: -50))
        XCTAssertEqual(media.genericView.view.offset, -50)
    }

    func testAnotherPendingTabDiscardsTheSwipePresentation() {
        let media = MediaController()
        media.send(.init(phase: .began, scrollingDeltaX: -60))
        media.send(.init(phase: .ended, timestamp: 1.05))
        media.select(.files)

        media.select(.links)
        XCTAssertNil(media.interactiveTarget)
        XCTAssertEqual(media.genericView.view.offset, 0)

        media.controller(for: .files).ready.set(.single(true))
        media.controller(for: .links).ready.set(.single(true))
        XCTAssertEqual(media.applied, [.links])
    }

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

    func testReturningToVisibleTabCancelsPendingSelection() {
        let media = MediaController()
        media.select(.files)
        media.select(.photos)
        media.controller(for: .files).ready.set(.single(true))
        XCTAssertEqual(media.mode, .photos)
        XCTAssertEqual(media.applied, [])
    }

    func testNewestPendingSelectionWins() {
        let media = MediaController()
        media.select(.files)
        media.select(.links)
        media.controller(for: .files).ready.set(.single(true))
        XCTAssertEqual(media.applied, [])
        media.controller(for: .links).ready.set(.single(true))
        XCTAssertEqual(media.applied, [.links])
    }

    func testReadySelectionAppliesImmediatelyAndOnlyOnce() {
        let media = MediaController()
        media.controller(for: .files).ready.set(.single(true))
        media.select(.files)
        media.select(.files)
        XCTAssertEqual(media.applied, [.files])
    }

    func testReselectVisibleTabRetainsTableCallback() {
        let media = MediaController()
        var calls = 0
        media.currentMainTableView = { _, animated, changed in
            XCTAssertTrue(animated)
            XCTAssertFalse(changed)
            calls += 1
        }
        media.select(.photos)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(media.applied, [])
    }

    func testLastTabLeavingResetsEmbeddedProfileVisibilityBeforeReattachment() {
        let media = MediaController()
        media.setProfileBlockVisible(true)
        XCTAssertTrue(media.genericView.headerPinned)
        XCTAssertEqual(media.appearances, 1)

        media.receiveTabs([])
        XCTAssertNil(media.genericView.superview)
        XCTAssertFalse(media.isProfileBlockVisible)
        XCTAssertFalse(media.genericView.headerPinned)
        XCTAssertEqual(media.disappearances, 1)

        media.genericView.superview = NSObject()
        media.receiveTabs([.photos])
        media.setProfileBlockVisible(true)
        XCTAssertEqual(media.appearances, 2)
    }

    func testControllerIsReleasedWhileTabIsLoading() {
        var media: MediaController? = MediaController()
        weak var weakMedia = media
        let files = media!.controller(for: .files)
        media?.select(.files)
        media = nil
        XCTAssertNil(weakMedia)
        files.ready.set(.single(true))
    }
}
