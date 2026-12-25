import Foundation
import PlatformServices
import XCTest

final class DesktopWindowWatchTests: XCTestCase {
    private typealias Snapshot = DesktopWindowStateSnapshot<Int>

    private final class RecordingWatch: DesktopWindowWatch<Int> {
        var trace: [String] = []

        override func willClose() {
            trace.append("willClose:\(isClosed):\(state == PlatformWindowState())")
        }
    }

    private final class WindowToken {}

    private final class WatchHost: DesktopWindowWatchHost {
        var watches: [ObjectIdentifier: DesktopWindowWatching] = [:]
        var windows: [AnyObject] = []
        var badge: String?
        var icon: PlatformApplicationIcon?
        let isRightToLeft = false
        let effectiveAppearance = PlatformAppearance.light
        let accentColor: PlatformDeviceRGBA? = nil
        let deviceModelName = "Desktop"

        func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching? {
            watches[ObjectIdentifier(window)]
        }

        func quit() {}
        func dispatchModalEvent(for window: AnyObject) -> Bool { false }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
        func hide() {}
        func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
        func makeStatusItem() -> PlatformStatusItem? { nil }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws {}
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
            PlatformColor(red: 0, green: 0, blue: 0)
        }
    }

    func testSnapshotDerivationAndOrderedEventDispatch() {
        XCTAssertEqual(Snapshot(focused: true, shown: false, scale: 1).state, PlatformWindowState())
        XCTAssertEqual(Snapshot(focused: true, shown: true, minimized: true, scale: 1).state,
                       PlatformWindowState(isMinimized: true, isOrderedIn: true))
        XCTAssertEqual(Snapshot(focused: true, shown: true, occluded: true, scale: 1).state,
                       PlatformWindowState(isKey: true, isVisible: false, isMinimized: false, isOrderedIn: true))

        let initial = Snapshot(focused: true, shown: true, scale: 100)
        let watch = DesktopWindowWatch(initial: initial)
        var events: [PlatformWindowEvent] = []
        var seenStates: [PlatformWindowState] = []
        var seenScales: [Int] = []
        let empty = watch.observe([]) { _ in XCTFail("empty subscription fired") }
        let token = watch.observe(PlatformWindowEvent.allCases) { [weak watch] event in
            events.append(event)
            if let watch {
                seenStates.append(watch.state)
                seenScales.append(watch.scale)
            }
        }
        defer { empty.cancel(); token.cancel() }

        watch.commit(initial)
        XCTAssertTrue(events.isEmpty)

        watch.commit(Snapshot(focused: false, shown: true, minimized: true, scale: 200))
        XCTAssertEqual(events, [.focus, .minimization, .occlusion, .scale])
        XCTAssertEqual(watch.state, PlatformWindowState(isMinimized: true, isOrderedIn: true))
        XCTAssertEqual(watch.scale, 200)
        XCTAssertTrue(seenStates.allSatisfy { $0 == watch.state })
        XCTAssertTrue(seenScales.allSatisfy { $0 == 200 })
    }

    func testReentrantCommitsCoalesceWithoutNestedDelivery() {
        let watch = DesktopWindowWatch(initial: Snapshot(focused: false, shown: true, scale: 100))
        var events: [PlatformWindowEvent] = []
        var delivering = false
        var stepped = false
        let token = watch.observe(PlatformWindowEvent.allCases) { [weak watch] event in
            XCTAssertFalse(delivering)
            delivering = true
            events.append(event)
            if !stepped, event == .focus, let watch {
                stepped = true
                let intermediate = Snapshot(focused: true, shown: true, minimized: true, scale: 150)
                let final = Snapshot(focused: true, shown: true, occluded: true, scale: 200)
                watch.commit(intermediate)
                XCTAssertEqual(watch.latestSnapshot, intermediate)
                watch.commit(final)
                XCTAssertEqual(watch.latestSnapshot, final)
            }
            delivering = false
        }
        defer { token.cancel() }

        watch.commit(Snapshot(focused: true, shown: true, scale: 100))
        XCTAssertEqual(events, [.focus, .occlusion, .scale])
        XCTAssertEqual(watch.scale, 200)
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: true, isVisible: false, isMinimized: false, isOrderedIn: true))
    }

    func testCloseRunsWillCloseBeforeDispatchIsTerminalAndReleasesObservers() {
        final class Owner {
            var token: PlatformObservation?
        }

        var detached = 0
        let watch = RecordingWatch(initial: Snapshot(focused: false, shown: true, scale: 100)) {
            detached += 1
        }
        var delivering = false
        weak var retained: Owner?
        do {
            let owner = Owner()
            retained = owner
            owner.token = watch.observe(PlatformWindowEvent.allCases) { [weak watch, owner] event in
                XCTAssertFalse(delivering)
                delivering = true
                XCTAssertNotNil(owner)
                watch?.trace.append("event:\(event)")
                if event == .focus { watch?.close() }
                delivering = false
            }
        }
        XCTAssertNotNil(retained)

        watch.commit(Snapshot(focused: true, shown: true, scale: 200))
        watch.commit(Snapshot(focused: false, shown: true, scale: 100))
        watch.close()
        let late = watch.observe(PlatformWindowEvent.allCases) { _ in XCTFail("late observer fired") }
        late.cancel()

        XCTAssertTrue(watch.isClosed)
        XCTAssertEqual(watch.state, PlatformWindowState())
        XCTAssertEqual(detached, 1)
        XCTAssertNil(retained)
        XCTAssertEqual(watch.trace, ["event:focus", "willClose:true:true", "event:close"])
    }

    func testCancellingSiblingObserverMidDeliverySkipsIt() {
        let watch = DesktopWindowWatch(initial: Snapshot(focused: false, shown: true, scale: 100))
        var secondEvents: [PlatformWindowEvent] = []
        var secondToken: PlatformObservation?
        let firstToken = watch.observe([.focus]) { _ in secondToken?.cancel() }
        defer { firstToken.cancel() }
        secondToken = watch.observe(PlatformWindowEvent.allCases) { secondEvents.append($0) }

        watch.commit(Snapshot(focused: true, shown: true, scale: 150))
        watch.close()
        XCTAssertTrue(secondEvents.isEmpty)
    }

    func testKeepReplacesObservationCancelsAfterCloseAndDeinitDetaches() {
        var events: [String] = []
        var watch: DesktopWindowWatch<Int>? = DesktopWindowWatch(initial: Snapshot(focused: false, shown: true, scale: 100)) {
            events.append("initial")
        }
        let first = PlatformBlockObservation { events.append("first") }
        let second = PlatformBlockObservation { events.append("second") }

        watch?.keep(first)
        XCTAssertEqual(events, ["initial"])
        watch?.keep(first)
        XCTAssertEqual(events, ["initial"])
        watch?.keep(second)
        XCTAssertEqual(events, ["initial", "first"])
        watch = nil
        XCTAssertEqual(events, ["initial", "first", "second"])

        let closedWatch = DesktopWindowWatch(initial: Snapshot(focused: false, shown: true, scale: 100))
        let held = PlatformBlockObservation { events.append("held") }
        closedWatch.keep(held)
        closedWatch.keep(nil)
        XCTAssertEqual(events, ["initial", "first", "second", "held"])
        closedWatch.close()
        closedWatch.keep(PlatformBlockObservation { events.append("afterClose") })
        XCTAssertEqual(events, ["initial", "first", "second", "held", "afterClose"])
    }

    func testLastFocusAndHostForwarding() {
        let hidden = DesktopWindowWatch(initial: Snapshot(focused: true, shown: false, scale: 1))
        XCTAssertEqual(hidden.lastFocus, 0)

        let watch = DesktopWindowWatch(initial: Snapshot(focused: false, shown: true, scale: 1))
        XCTAssertEqual(watch.lastFocus, 0)
        watch.commit(Snapshot(focused: true, shown: true, scale: 1))
        let firstStamp = watch.lastFocus
        XCTAssertGreaterThan(firstStamp, 0)
        watch.commit(Snapshot(focused: false, shown: true, scale: 1))
        XCTAssertEqual(watch.lastFocus, firstStamp)

        let host = WatchHost()
        let known = WindowToken()
        let unknown = WindowToken()
        host.watches[ObjectIdentifier(known)] = watch

        XCTAssertEqual(host.windowState(unknown), PlatformWindowState())
        XCTAssertEqual(host.windowState(known), PlatformWindowState(isVisible: true, isOrderedIn: true))

        var hostEvents: [PlatformWindowEvent] = []
        let missingToken = host.observeWindow(unknown, events: [.focus]) { _ in XCTFail("unknown window fired") }
        let knownToken = host.observeWindow(known, events: [.focus]) { hostEvents.append($0) }
        defer { missingToken.cancel(); knownToken.cancel() }

        watch.commit(Snapshot(focused: true, shown: true, scale: 1))
        XCTAssertEqual(hostEvents, [.focus])
        XCTAssertGreaterThanOrEqual(watch.lastFocus, firstStamp)
    }
}
