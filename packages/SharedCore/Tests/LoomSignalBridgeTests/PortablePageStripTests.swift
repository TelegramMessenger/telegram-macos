#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import XCTest
@testable import LoomSignalBridge

private final class FakePage: HostedPage {
    let id: String
    let view: LoomHostView
    var pageHost: LoomHost { view }
    init(_ id: String, _ view: LoomHostView) { (self.id, self.view) = (id, view) }
}

private final class FakePageStripSource: PageStripSource {
    var made: [String] = []
    var prepared: [String] = []
    var events: [String] = []
    var frames: [String: CGRect] = [:]
    var isLocked = false
    var onSelect: ((Int) -> Void)?
    var onEnd: (() -> Void)?
    var makeView: () -> LoomHostView = { LoomHostView(frame: .zero) }

    func pageIdentifier(for object: Any) -> String { object as! String }
    func pageFrame(for object: Any) -> CGRect { frames[object as! String] ?? CGRect(x: 0, y: 0, width: 320, height: 240) }

    func makePage(for identifier: String) -> HostedPage {
        made.append(identifier)
        let view = makeView()
        view.hostIdentifier = identifier
        return FakePage(identifier, view)
    }

    func prepare(_ page: HostedPage, for object: Any) {
        prepared.append(object as! String)
        page.pageHost.hostView.map(showPicture)
    }

    func showPicture(in view: LoomHostView) {
        guard let photo = view as? LoomMagnifyView, let size = frames[view.hostIdentifier ?? ""]?.size else { return }
        photo.contentSize = size
        if photo.frame.origin != .zero { photo.frame = CGRect(x: 0, y: 0, width: 800, height: 600) }
    }

    func pageTransitionBegan() { (isLocked, events) = (true, events + ["began"]) }
    func pageSelectionChanged(to index: Int) {
        events.append("selected:\(index)")
        onSelect?(index)
    }
    func pageTransitionEnded() {
        events.append("ended")
        onEnd?()
        isLocked = false
    }
}

private final class Scroll: LoomInputEvent {
    let eventKind = LoomEventKind.scroll
    let eventWindow: LoomHostWindow?
    let eventPhase: LoomEventPhase
    let scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat
    let locationInWindow: CGPoint
    let timestamp: TimeInterval
    let eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
    let rawScrollDelta = (x: 0.0, y: 0.0, count: 0)
    let eventNumber = 0, clickCount = 0
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, magnification: CGFloat = 0
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
    let rotation: Float = 0
    let keyCode: UInt16 = 0
    let characters: String? = nil, charactersIgnoringModifiers: String? = nil

    init(_ phase: LoomEventPhase, _ x: CGFloat, _ y: CGFloat, at point: CGPoint, time: TimeInterval, in window: LoomViewWindow) {
        (eventPhase, scrollingDeltaX, scrollingDeltaY, locationInWindow, timestamp, eventWindow) = (phase, x, y, point, time, window)
    }
}

private final class Viewer {
    let window = PortableWindow(size: CGSize(width: 800, height: 600))
    let host = LoomHostView(frame: .zero)
    let source = FakePageStripSource()
    var strip: PortablePageStrip? = PortablePageStrip()
    private static var time = LoomHostClock.now

    init(_ objects: [String], at index: Int, frames: [String: CGRect] = [:]) {
        LoomHostMotion.now = { Self.time }
        source.frames = frames.merging(objects.map { ($0, CGRect(x: 100, y: 50, width: 600, height: 500)) }) { given, _ in given }
        source.makeView = { LoomMagnifyView(LoomHostView(frame: .zero), contentSize: CGSize(width: 600, height: 500)) }
        window.root.addSubview(host)
        window.set(.scroll, with: self, priority: .low) { [weak self] _ in self?.source.isLocked == true ? .invoked : .invokeNext }
        strip?.install(in: host, source: source, cacheLimit: 10)
        strip?.arrangedObjects = objects
        strip?.selectedIndex = index
        host.setFrameSize(CGSize(width: 800, height: 600))
        (source.events, source.made, source.prepared) = ([], [], [])
    }

    var pages: [LoomHostView] { Self.pages(in: host) }
    private static func pages(in view: LoomHostView) -> [LoomHostView] { view.hostIdentifier == nil ? view.subviews.flatMap(pages(in:)) : [view] }

    var shown: [String: CGFloat] {
        Dictionary(pages.map { page in
            let photo = (page as? LoomMagnifyView)?.contentView ?? page
            let x = sequence(first: photo) { $0.superview }.prefix { $0 !== host }.reduce(0) { $0 + $1.shownFrame.minX }
            return (page.hostIdentifier ?? "", (x * 100).rounded() / 100)
        }) { first, _ in first }
    }

    @discardableResult
    func scroll(_ phase: LoomEventPhase, _ x: CGFloat = 0, _ y: CGFloat = 0, at point: CGPoint = CGPoint(x: 400, y: 300), after: TimeInterval = 0.02) -> Bool {
        Self.time += after
        return window.send(Scroll(phase, x, y, at: point, time: Self.time, in: window))
    }

    func swipe(_ steps: CGFloat...) {
        scroll(.began, steps[0])
        scroll(.changed, steps[0])
        for step in steps { scroll(.changed, step) }
    }

    func advance(_ seconds: TimeInterval) {
        Self.time += seconds
        LoomHostMotion.advance(to: Self.time)
    }
}

final class PortablePageStripTests: XCTestCase {
    override func tearDown() { LoomHostMotion.now = { LoomHostClock.now } }

    func testInvalidateVisiblePageKeepsItMountedUntilSelectionChanges() {
        let host = LoomHostView(frame: .zero)
        let source = FakePageStripSource()
        let strip = PortablePageStrip()
        strip.install(in: host, source: source, cacheLimit: 10)
        strip.arrangedObjects = ["a", "b"]
        strip.completeTransition()

        let initial = strip.selectedPage as? FakePage
        XCTAssertEqual(initial?.id, "a")
        XCTAssertTrue(source.events.isEmpty)
        XCTAssertEqual(host.subviews.count, 1)

        strip.invalidatePage("a")
        XCTAssertTrue(strip.selectedPage === initial)
        XCTAssertEqual(initial?.view.isDescendant(of: host), true)

        strip.selectedIndex = 1
        XCTAssertEqual((strip.selectedPage as? FakePage)?.id, "b")
        strip.selectedIndex = 0
        let rebuilt = strip.selectedPage as? FakePage
        XCTAssertEqual(rebuilt?.id, "a")
        XCTAssertFalse(rebuilt === initial)
        XCTAssertEqual(source.made, ["a", "b", "a"])
    }

    func testInvalidateVisiblePageThenUpdatingArrangedObjectsReplacesView() {
        let host = LoomHostView(frame: .zero)
        let source = FakePageStripSource()
        let strip = PortablePageStrip()
        strip.install(in: host, source: source, cacheLimit: 10)
        strip.arrangedObjects = ["a", "b"]
        let initial = strip.selectedPage as? FakePage

        strip.invalidatePage("a")
        strip.arrangedObjects = ["a", "b", "c"]
        let updated = strip.selectedPage as? FakePage
        XCTAssertEqual(updated?.id, "a")
        XCTAssertFalse(updated === initial)
        XCTAssertEqual(source.made, ["a", "a"])
        XCTAssertNil(initial?.view.superview)
        XCTAssertEqual(updated?.view.isDescendant(of: host), true)
    }

    func testCacheLimitOneEvictsPreviousPage() {
        let host = LoomHostView(frame: .zero)
        let source = FakePageStripSource()
        let strip = PortablePageStrip()
        strip.install(in: host, source: source, cacheLimit: 1)
        strip.arrangedObjects = ["a", "b"]

        strip.animateSelection(to: 1)
        XCTAssertEqual(source.events, ["began", "selected:1", "ended"])
        strip.selectedIndex = 0
        XCTAssertEqual(source.made, ["a", "b", "a"])
    }

    func testPhotosFollowTheFingersSideBySide() {
        let viewer = Viewer(["a", "b", "c"], at: 1, frames: ["c": CGRect(x: 250, y: 0, width: 300, height: 600)])
        viewer.swipe(-100)
        XCTAssertEqual(viewer.shown, ["b": 100 - 80, "c": 250 + 800 - 80])
        XCTAssertEqual(viewer.source.events, ["began"])
        XCTAssertEqual([viewer.source.made, viewer.source.prepared], [["c"], ["c"]])
        viewer.scroll(.changed, -50)
        XCTAssertEqual(viewer.shown, ["b": 100 - 120, "c": 250 + 800 - 120])
        viewer.scroll(.changed, -1050)
        XCTAssertEqual(viewer.shown, ["b": 100 - 800 - 40, "c": 250 - 40])
        XCTAssertEqual(viewer.strip?.selectedIndex, 1)
    }

    func testALongSwipeTurnsToTheNextPhoto() {
        let viewer = Viewer(["a", "b", "c"], at: 1, frames: ["c": CGRect(x: 250, y: 0, width: 300, height: 600)])
        viewer.swipe(-200, -60)
        viewer.scroll(.ended, after: 0.2)
        XCTAssertEqual(viewer.source.events, ["began", "selected:2"])
        XCTAssertEqual(viewer.strip?.selectedIndex, 2)
        XCTAssertEqual((viewer.strip?.selectedPage as? FakePage)?.id, "c")
        XCTAssertEqual(viewer.shown, ["b": 100 - 208, "c": 250 + 800 - 208])
        viewer.advance(0.2)
        let moving = viewer.shown
        XCTAssertEqual((moving["c"] ?? 0) - (moving["b"] ?? 0), 950, accuracy: 0.02)
        XCTAssertTrue((250.0 ..< 842).contains(moving["c"] ?? 0))
        XCTAssertEqual(viewer.source.events, ["began", "selected:2"])
        viewer.advance(0.31)
        XCTAssertEqual(viewer.shown, ["c": 250])
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended"])
        viewer.advance(1)
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended"])
        viewer.swipe(200, 60)
        XCTAssertEqual(viewer.shown, ["c": 250 + 208, "b": 100 - 800 + 208])
        viewer.scroll(.ended, after: 0.2)
        viewer.advance(0.51)
        XCTAssertEqual(viewer.shown, ["b": 100])
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "began", "selected:1", "ended"])
        XCTAssertEqual(viewer.source.made, ["c"])
    }

    func testAPictureThatArrivesInTheMiddleMovesNothing() {
        let viewer = Viewer(["a", "b", "c"], at: 1, frames: ["c": CGRect(x: 250, y: 0, width: 300, height: 600)])
        viewer.swipe(-300)
        viewer.pages.forEach(viewer.source.showPicture)
        XCTAssertEqual(viewer.shown, ["b": 100 - 240, "c": 250 + 800 - 240])
        viewer.scroll(.ended, after: 0.2)
        viewer.advance(0.1)
        let moving = viewer.shown
        XCTAssertEqual(moving.count, 2)
        viewer.pages.forEach(viewer.source.showPicture)
        XCTAssertEqual(viewer.shown, moving)
        viewer.advance(0.41)
        XCTAssertEqual(viewer.shown, ["c": 250])
    }

    func testAShortOrACancelledSwipeGoesBack() {
        for (distance, end) in [(-200, .ended), (-900, .cancelled)] as [(CGFloat, LoomEventPhase)] {
            let viewer = Viewer(["a", "b", "c"], at: 1)
            viewer.swipe(distance)
            viewer.scroll(end, after: 0.2)
            XCTAssertEqual(viewer.shown, ["b": 100 + distance * 0.8, "c": 900 + distance * 0.8])
            viewer.advance(0.45)
            XCTAssertEqual(viewer.shown.count, 2)
            XCTAssertEqual(viewer.source.events, ["began"])
            viewer.advance(0.06)
            XCTAssertEqual(viewer.shown, ["b": 100])
            XCTAssertEqual(viewer.source.events, ["began", "ended"])
            XCTAssertEqual(viewer.strip?.selectedIndex, 1)
        }
    }

    func testAFlickTurnsThePhotoBeforeAQuarterOfTheWay() {
        for (step, events) in [(-40, ["began", "selected:2"]), (-10, ["began"])] as [(CGFloat, [String])] {
            let viewer = Viewer(["a", "b", "c"], at: 1)
            viewer.swipe(step, step, step)
            viewer.scroll(.ended, after: 0.01)
            XCTAssertEqual(viewer.source.events, events)
        }
    }

    func testTheFirstAndTheLastPhotoGiveWayAndSpringBack() {
        for (index, distance) in [(0, 900), (2, -900)] as [(Int, CGFloat)] {
            let viewer = Viewer(["a", "b", "c"], at: index)
            viewer.swipe(distance)
            XCTAssertEqual(viewer.shown.values.map { $0 }, [100 + distance * 0.8 / 4])
            XCTAssertTrue(viewer.source.made.isEmpty)
            viewer.scroll(.ended, after: 0.01)
            viewer.advance(0.2)
            XCTAssertEqual(viewer.source.events, ["began"])
            XCTAssertTrue(viewer.shown.values.allSatisfy { $0 != 100 })
            viewer.advance(0.31)
            XCTAssertEqual(viewer.shown.values.map { $0 }, [100])
            XCTAssertEqual(viewer.source.events, ["began", "ended"])
        }
    }

    func testFingersThatTurnBackShowTheOtherNeighbour() {
        let viewer = Viewer(["a", "b", "c"], at: 1)
        viewer.swipe(-100, 150)
        XCTAssertEqual(viewer.shown, ["b": 100 + 40, "a": 100 - 800 + 40])
        viewer.scroll(.changed, 250)
        XCTAssertEqual(viewer.shown, ["b": 100 + 240, "a": 100 - 800 + 240])
        viewer.scroll(.ended, after: 0.2)
        viewer.advance(0.51)
        XCTAssertEqual(viewer.shown, ["a": 100])
        XCTAssertEqual(viewer.source.events, ["began", "selected:0", "ended"])
    }

    func testAZoomedPhotoKeepsItsOwnPan() {
        let viewer = Viewer(["a", "b", "c"], at: 1)
        let photo = viewer.pages.first as? LoomMagnifyView
        photo?.zoomIn()
        viewer.advance(0.5)
        let before = photo?.contentView.frame.minX ?? 0
        viewer.swipe(-10, -20)
        XCTAssertLessThan(photo?.contentView.frame.minX ?? 0, before)
        XCTAssertTrue(viewer.source.events.isEmpty)
        photo?.resetMagnify()
        viewer.swipe(-100)
        XCTAssertEqual(viewer.source.events, ["began"])
    }

    func testTheCaptionStaysOnTopAndKeepsItsScroll() throws {
        let viewer = Viewer(["a", "b", "c"], at: 1), caption = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 200, height: 100)"), frame: CGRect(x: 300, y: 450, width: 200, height: 100), trust: .app)
        var scrolls = 0
        caption.onHostScrollWheel = { _ in scrolls += 1; return true }
        viewer.host.addSubview(caption)
        for phase in [.began, .changed, .ended] as [LoomEventPhase] { viewer.scroll(phase, -10, at: CGPoint(x: 400, y: 500)) }
        XCTAssertEqual(scrolls, 3)
        XCTAssertTrue(viewer.source.events.isEmpty)
        viewer.strip?.selectedIndex = 2
        XCTAssertTrue(viewer.host.subviews.last === caption)
        viewer.swipe(100)
        viewer.source.isLocked = false
        viewer.scroll(.changed, 100, at: CGPoint(x: 400, y: 500))
        XCTAssertEqual(viewer.shown, ["c": 100 + 160, "b": 100 - 800 + 160])
        XCTAssertEqual(scrolls, 3)
    }

    func testOnlyASidewaysTouchTurns() {
        let viewer = Viewer(["a", "b", "c"], at: 1)
        for (phase, x, y) in [(.began, 0, -9), (.began, -9, -9), ([], -9, 0), (.changed, -9, 0)] as [(LoomEventPhase, CGFloat, CGFloat)] {
            viewer.scroll(phase, x, y)
            XCTAssertTrue(viewer.source.events.isEmpty)
        }
        viewer.swipe(-100)
        viewer.scroll([], -500)
        XCTAssertEqual(viewer.shown, ["b": 20, "c": 820])
        let other = PortableWindow(size: CGSize(width: 100, height: 100))
        _ = other.send(Scroll(.ended, 0, 0, at: .zero, time: 0, in: other))
        XCTAssertEqual(viewer.source.events, ["began"])
        viewer.scroll(.began, -9)
        viewer.advance(0.51)
        XCTAssertEqual(viewer.shown, ["b": 100])
        XCTAssertEqual(viewer.source.events, ["began", "ended"])
    }

    func testAJumpSlidesFromThePhotoToTheChosenOne() {
        let viewer = Viewer(["a", "b", "c", "d"], at: 0, frames: ["d": CGRect(x: 350, y: 50, width: 100, height: 500)])
        viewer.strip?.animateSelection(to: 3)
        XCTAssertEqual(viewer.source.events, ["began", "selected:3"])
        XCTAssertEqual(viewer.shown, ["a": 100, "d": 350 + 800])
        viewer.advance(0.1)
        let moving = viewer.shown
        XCTAssertEqual((moving["d"] ?? 0) - (moving["a"] ?? 0), 1050, accuracy: 0.02)
        XCTAssertTrue((350.0 ..< 1150).contains(moving["d"] ?? 0))
        viewer.advance(0.16)
        XCTAssertEqual(viewer.shown, ["d": 350])
        XCTAssertEqual(viewer.source.events, ["began", "selected:3", "ended"])
        XCTAssertEqual(viewer.source.made, ["d"])
        viewer.strip?.animateSelection(to: 0)
        viewer.advance(0.1)
        XCTAssertLessThan(viewer.shown["a"] ?? 0, 100)
        viewer.advance(0.16)
        XCTAssertEqual(viewer.shown, ["a": 100])
        for id in ["b", "a"] {
            viewer.source.events = []
            viewer.strip?.invalidatePage(id)
            viewer.strip?.animateSelection(to: 0)
            XCTAssertEqual(viewer.source.events, ["began", "ended"])
            XCTAssertEqual(viewer.shown, ["a": 100])
        }
    }

    func testTheSamePhotoTwiceStaysInItsPlace() {
        let viewer = Viewer(["a", "a"], at: 0)
        viewer.strip?.animateSelection(to: 1)
        XCTAssertEqual(viewer.source.events, ["began", "selected:1", "ended"])
        viewer.swipe(400)
        viewer.scroll(.ended)
        viewer.advance(0.51)
        XCTAssertEqual(viewer.shown, ["a": 100])
        XCTAssertEqual(viewer.strip?.selectedIndex, 1)
    }

    func testANewChoiceInTheMiddleEndsTheMotionOnce() {
        let choices: [(change: (PortablePageStrip) -> Void, events: [String], shown: [String: CGFloat])] = [
            ({ $0.selectedIndex = 0 }, ["ended", "selected:0"], ["a": 100]),
            ({ $0.arrangedObjects = ["a"] }, ["ended", "selected:0"], ["a": 100]),
            ({ $0.arrangedObjects = [] }, ["ended"], [:]),
        ]
        for (change, events, shown) in choices {
            let held = Viewer(["a", "b", "c"], at: 1), sliding = Viewer(["a", "b", "c"], at: 1)
            held.swipe(-400)
            sliding.strip?.animateSelection(to: 2)
            for (viewer, start) in [(sliding, ["began", "selected:2"]), (held, ["began"])] {
                viewer.strip.map(change)
                XCTAssertEqual(viewer.source.events, start + events)
                XCTAssertEqual(viewer.shown, shown)
                viewer.scroll(.changed, -400)
                viewer.scroll(.ended)
                viewer.advance(1)
                XCTAssertEqual(viewer.source.events, start + events)
                XCTAssertEqual(viewer.shown, shown)
            }
        }
        let viewer = Viewer(["a", "b", "c"], at: 1)
        viewer.strip?.animateSelection(to: 2)
        viewer.advance(0.1)
        viewer.strip?.animateSelection(to: 0)
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "began", "selected:0"])
        XCTAssertEqual(viewer.shown, ["c": 100, "a": -700])
        viewer.advance(0.26)
        XCTAssertEqual(viewer.shown, ["a": 100])
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "began", "selected:0", "ended"])
    }

    func testTheSourceMayChooseAgainFromInsideTheChoice() {
        let viewer = Viewer(["a", "b", "c"], at: 1, frames: ["c": CGRect(x: 250, y: 0, width: 300, height: 600)])
        viewer.source.onSelect = { [weak viewer] in if $0 == 2 { viewer?.strip?.selectedIndex = 0 } }
        viewer.strip?.animateSelection(to: 2)
        for _ in 0 ..< 2 {
            XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "selected:0"])
            XCTAssertEqual(viewer.shown, ["a": 100])
            viewer.advance(1)
        }
    }

    func testTheEndOfAnotherMotionMayStartAJump() {
        let viewer = Viewer(["a", "b", "c"], at: 1), other = LoomHostView(frame: .zero)
        viewer.window.root.addSubview(other)
        viewer.strip?.animateSelection(to: 2)
        LoomNavigationStage.move(other, to: 10, duration: 0.1) { _ in viewer.strip?.animateSelection(to: 0) }
        viewer.advance(0.11)
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "began", "selected:0"])
        XCTAssertEqual(viewer.shown.count, 2)
        viewer.advance(0.26)
        XCTAssertEqual(viewer.source.events, ["began", "selected:2", "ended", "began", "selected:0", "ended"])
        XCTAssertEqual(viewer.shown, ["a": 100])
    }

    func testTheSourceMayFinishAndRefillFromInsideTheEnd() {
        let viewer = Viewer(["a", "b", "c"], at: 1)
        viewer.source.onEnd = { [weak viewer] in
            viewer?.strip?.completeTransition()
            viewer?.strip?.arrangedObjects = ["a", "b", "c", "d"]
        }
        viewer.swipe(-100)
        viewer.strip?.completeTransition()
        XCTAssertEqual(viewer.shown, ["b": 100])
        viewer.swipe(-400)
        viewer.scroll(.ended)
        viewer.advance(0.51)
        XCTAssertEqual(viewer.shown, ["c": 100])
        XCTAssertEqual(viewer.source.events, ["began", "ended", "began", "selected:2", "ended"])
    }

    func testClosingInTheMiddleEndsTheMotionOnce() {
        let held = Viewer(["a", "b", "c"], at: 1), sliding = Viewer(["a", "b", "c"], at: 1)
        held.swipe(-400)
        sliding.strip?.animateSelection(to: 2)
        for (viewer, events, shown) in [(sliding, ["began", "selected:2", "ended"], ["c": 100]), (held, ["began", "ended"], ["b": 100])] as [(Viewer, [String], [String: CGFloat])] {
            viewer.host.removeFromSuperview()
            XCTAssertEqual(viewer.source.events, events)
            XCTAssertEqual(viewer.shown, shown)
            XCTAssertFalse(viewer.scroll(.changed, -400))
            viewer.advance(1)
            XCTAssertEqual(viewer.source.events, events)
            viewer.strip?.animateSelection(to: 0)
            XCTAssertEqual(viewer.source.events, events + ["began", "selected:0", "ended"])
            XCTAssertEqual(viewer.shown, ["a": 100])
        }
    }

    func testAStripThatIsGoneTakesNoMoreEvents() {
        let held = Viewer(["a", "b", "c"], at: 1), sliding = Viewer(["a", "b", "c"], at: 1)
        held.swipe(-400)
        sliding.strip?.animateSelection(to: 2)
        for viewer in [sliding, held] {
            weak var strip = viewer.strip
            viewer.strip = nil
            XCTAssertNil(strip)
            let events = viewer.source.events
            viewer.source.isLocked = false
            viewer.scroll(.changed, -400)
            viewer.advance(1)
            XCTAssertEqual(viewer.source.events, events)
        }
        XCTAssertEqual(held.shown["b"], 100 - 320)
    }

    func testTheWayOfAPhotoFollowsTheSizeOfTheHost() {
        let viewer = Viewer(["a", "b", "c"], at: 1)
        viewer.host.setFrameSize(CGSize(width: 500, height: 600))
        viewer.swipe(-100)
        XCTAssertEqual(viewer.shown, ["b": 100 - 50, "c": 100 + 500 - 50])
    }

    func testLayerMountPlacementAndTint() {
        let layer = SimpleLayer()
        let frame = CGRect(x: 10, y: 20, width: 100, height: 80)
        let mount = LayerMount(layer: layer, frame: frame)
        XCTAssertEqual(mount.frame, frame)
        XCTAssertEqual(mount.bounds, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertFalse(mount.attached)
        XCTAssertTrue(layer.superlayer === mount.slot.view.layer)

        let container = SimpleLayer()
        mount.place(in: container)
        XCTAssertTrue(layer.superlayer === container)
        mount.place(in: nil)
        XCTAssertTrue(layer.superlayer === mount.slot.view.layer)

        XCTAssertEqual(mount.tint(PlatformColor(red: 0.2, green: 0.4, blue: 0.6), amount: 0.001), .zero)
        XCTAssertEqual(mount.tint(PlatformColor(red: 0.2, green: 0.4, blue: 0.6), amount: 2.0), SIMD4(0.2, 0.4, 0.6, 1.0))
        XCTAssertEqual(mount.tint(PlatformColor(space: .sRGB, components: [0.5, 1.0]), amount: 0.5), SIMD4(0.5, 0.5, 0.5, 0.5))
    }
}
#endif
