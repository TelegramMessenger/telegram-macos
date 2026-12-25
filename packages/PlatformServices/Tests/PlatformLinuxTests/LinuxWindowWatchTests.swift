import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxWindowWatchTests: XCTestCase {
    private typealias Snapshot = LinuxWindowWatch.Snapshot

    private final class WindowToken: PlatformNamedWindow {
        let name: String
        init(_ name: String) { self.name = name }
    }

    private final class WatchHost: LinuxWindowWatchHost {
        var watches: [ObjectIdentifier: LinuxWindowWatch] = [:]
        var windows: [AnyObject] = []
        var badge: String?
        var icon: PlatformApplicationIcon?
        let isRightToLeft = false
        let effectiveAppearance = PlatformAppearance.light
        let accentColor: PlatformDeviceRGBA? = nil
        let deviceModelName = "Linux"

        func register(_ window: AnyObject, watch: LinuxWindowWatch) {
            windows.append(window)
            watches[ObjectIdentifier(window)] = watch
        }

        func windowWatch(for window: AnyObject) -> LinuxWindowWatch? {
            watches[ObjectIdentifier(window)]
        }

        func run(_ application: LinuxApplication) {}
        func quit() {}
        func dispatchModalEvent(for window: AnyObject) -> Bool { false }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
        func activate(force: Bool) {}
        func hide() {}
        func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
        func requestAttention(critical: Bool) -> Int { 0 }
        func makeStatusItem() -> PlatformStatusItem? { nil }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws {}
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
            PlatformColor(red: 0, green: 0, blue: 0)
        }
    }

    func testInitialStateMinimizeAndRestoreBehindAnotherWindow() {
        let initial = Snapshot(focused: true, mapped: true)
        let watch = LinuxWindowWatch(initial)
        var events: [PlatformWindowEvent] = []
        var observedStates: [PlatformWindowState] = []
        let token = watch.observe(PlatformWindowEvent.allCases) { [weak watch] event in
            events.append(event)
            if let watch { observedStates.append(watch.state) }
        }
        defer { token.cancel() }

        XCTAssertEqual(watch.state, PlatformWindowState(isKey: true, isVisible: true, isMinimized: false, isOrderedIn: true))
        watch.update(initial)
        XCTAssertTrue(events.isEmpty)

        watch.update(Snapshot(focused: false, mapped: true, minimized: true))
        watch.update(Snapshot(focused: false, mapped: true, minimized: true))
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: false, isVisible: false, isMinimized: true, isOrderedIn: true))
        XCTAssertEqual(events, [.focus, .minimization, .occlusion])
        XCTAssertTrue(observedStates.allSatisfy { $0 == watch.state })

        watch.update(Snapshot(focused: false, mapped: true))
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: false, isVisible: true, isMinimized: false, isOrderedIn: true))
        XCTAssertEqual(events.suffix(2), [.minimization, .occlusion])

        watch.update(Snapshot(focused: true, mapped: true))
        XCTAssertTrue(watch.state.isKey)
        XCTAssertEqual(events, [.focus, .minimization, .occlusion, .minimization, .occlusion, .focus])
    }

    func testUnmapAndMapBehindAnotherWindowKeepsFocusFalse() {
        let watch = LinuxWindowWatch(Snapshot(focused: true, mapped: true))
        var events: [PlatformWindowEvent] = []
        let token = watch.observe([.focus, .occlusion]) { events.append($0) }
        defer { token.cancel() }

        watch.update(Snapshot(focused: false, mapped: false))
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: false, isVisible: false, isMinimized: false, isOrderedIn: false))
        watch.update(Snapshot(focused: true, mapped: false))
        XCTAssertFalse(watch.state.isKey)
        watch.update(Snapshot(focused: false, mapped: true))
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: false, isVisible: true, isMinimized: false, isOrderedIn: true))
        XCTAssertEqual(events, [.focus, .occlusion, .occlusion])
    }

    func testOcclusionAndScaleTransitionsAreIndependent() {
        let watch = LinuxWindowWatch(Snapshot(focused: false, mapped: true, scale: 1.0))
        var events: [PlatformWindowEvent] = []
        let token = watch.observe([.occlusion, .scale]) { events.append($0) }
        defer { token.cancel() }

        watch.update(Snapshot(focused: false, mapped: true, occluded: true))
        XCTAssertFalse(watch.state.isVisible)
        XCTAssertTrue(watch.state.isOrderedIn)
        watch.update(Snapshot(focused: false, mapped: true, occluded: true, scale: 2.0))
        watch.update(Snapshot(focused: false, mapped: true, occluded: true, scale: 2.0))
        XCTAssertEqual(watch.scale, 2.0)
        XCTAssertEqual([0, .nan].map { Snapshot(focused: false, mapped: true, scale: $0).scale }, [1, 1])
        watch.update(Snapshot(focused: false, mapped: true, scale: 2.0))
        XCTAssertTrue(watch.state.isVisible)
        XCTAssertEqual(events, [.occlusion, .scale, .occlusion])
    }

    func testSwitchingFocusBetweenTwoWindowsIsolatesStateAndDetach() {
        let host = WatchHost()
        let firstWindow = WindowToken("first")
        let secondWindow = WindowToken("second")
        let firstWatch = LinuxWindowWatch(Snapshot(focused: true, mapped: true))
        let secondWatch = LinuxWindowWatch(Snapshot(focused: false, mapped: true))
        host.register(firstWindow, watch: firstWatch)
        host.register(secondWindow, watch: secondWatch)

        let application = LinuxApplication(host: host)

        var events: [String] = []
        let obsA = application.observeWindow(firstWindow, [.focus]) { _ in events.append("first") }
        let obsB = application.observeWindow(secondWindow, [.focus]) { _ in events.append("second") }
        defer { obsB.cancel() }

        XCTAssertTrue(application.windowState(firstWindow).isKey)
        XCTAssertFalse(application.windowState(secondWindow).isKey)
        XCTAssertTrue(application.keyWindow === firstWindow)

        firstWatch.update(Snapshot(focused: false, mapped: true))
        secondWatch.update(Snapshot(focused: true, mapped: true))
        XCTAssertEqual(events, ["first", "second"])
        XCTAssertFalse(application.windowState(firstWindow).isKey)
        XCTAssertTrue(application.windowState(secondWindow).isKey)
        XCTAssertTrue(application.keyWindow === secondWindow)

        obsA.cancel()
        firstWatch.update(Snapshot(focused: true, mapped: true))
        secondWatch.update(Snapshot(focused: false, mapped: true))
        XCTAssertEqual(events, ["first", "second", "second"])
    }

    func testClosingDuringCallbackAvoidsReentrancyAndReleasesObservers() {
        final class Owner {
            var token: PlatformObservation?
        }

        var detached = 0
        let watch = LinuxWindowWatch(Snapshot(focused: false, mapped: true)) {
            detached += 1
        }
        var events: [PlatformWindowEvent] = []
        var active = false
        weak var weakOwner: Owner?
        do {
            let owner = Owner()
            weakOwner = owner
            owner.token = watch.observe(PlatformWindowEvent.allCases) { [weak watch, owner] event in
                XCTAssertFalse(active)
                active = true
                XCTAssertNotNil(owner)
                events.append(event)
                if event == .focus {
                    watch?.close()
                }
                active = false
            }
        }
        XCTAssertNotNil(weakOwner)

        watch.update(Snapshot(focused: true, mapped: true, scale: 2.0))
        watch.update(Snapshot(focused: false, mapped: true))
        watch.close()

        XCTAssertEqual(events, [.focus, .close])
        XCTAssertEqual(watch.state, PlatformWindowState())
        XCTAssertEqual(detached, 1)
        XCTAssertNil(weakOwner)
    }

    func testCancellingAnotherObserverAndDeinitDetachCleanly() {
        var detached = 0
        var watch: LinuxWindowWatch? = LinuxWindowWatch(Snapshot(focused: false, mapped: true)) {
            detached += 1
        }
        var secondEvents: [PlatformWindowEvent] = []
        var secondToken: PlatformObservation?
        let firstToken = watch?.observe([.focus]) { _ in secondToken?.cancel() }
        secondToken = watch?.observe(PlatformWindowEvent.allCases) { secondEvents.append($0) }
        watch?.update(Snapshot(focused: true, mapped: true))
        XCTAssertTrue(secondEvents.isEmpty)
        firstToken?.cancel()
        watch = nil
        XCTAssertEqual(detached, 1)
    }
}
