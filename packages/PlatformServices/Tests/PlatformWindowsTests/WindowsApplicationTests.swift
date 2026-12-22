import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsApplicationTests: XCTestCase {
    private final class Window: PlatformNamedWindow { let name = "chat" }

    private final class Host: WindowsApplicationHost {
        var loop: ((Host, WindowsApplication) -> Void)?
        var events: [() -> Void] = []
        var windows: [AnyObject] = [Window()]
        var quits = 0
        var activations: [Bool] = []
        var activationResult = true
        var flashes: [Bool] = []
        var cancelled: [Int] = []
        private var nextFlash = 1
        var policy = PlatformActivationPolicy.regular
        var badge: String? { didSet { writes += 1 } }
        var writes = 0
        var icon: PlatformApplicationIcon?
        var status: PlatformStatusItem?
        var isRightToLeft = false
        var effectiveAppearance = PlatformAppearance.dark
        var accentColor: PlatformDeviceRGBA?
        var appearanceChanged: (() -> Void)?
        var windowChanged: ((PlatformWindowEvent) -> Void)?

        func run(_ application: WindowsApplication) { loop?(self, application) }
        func quit() { quits += 1 }
        func dispatchModalEvent(for window: AnyObject) -> Bool {
            guard !events.isEmpty else { return false }
            events.removeFirst()()
            return true
        }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { sender === windows.first }
        func activate(force: Bool) -> Bool {
            activations.append(force)
            return activationResult
        }
        func flashTaskbar(critical: Bool) -> Int {
            flashes.append(critical)
            defer { nextFlash += 1 }
            return nextFlash
        }
        func cancelTaskbarFlash(_ request: Int) { cancelled.append(request) }
        func hide() { windows.removeAll() }
        func setActivationPolicy(_ policy: PlatformActivationPolicy) { self.policy = policy }
        func makeStatusItem() -> PlatformStatusItem? { status }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
            appearanceChanged = handler
            return PlatformBlockObservation { [weak self] in self?.appearanceChanged = nil }
        }
        func windowState(_ window: AnyObject) -> PlatformWindowState {
            PlatformWindowState(isKey: window === windows.first, isVisible: windows.contains { $0 === window })
        }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? {
            windows.first.map { PlatformWindowHit(window: $0, point: point) }
        }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
            windowChanged = { if events.contains($0) { handler($0) } }
            return PlatformBlockObservation { [weak self] in self?.windowChanged = nil }
        }
    }

    private final class Log {
        var events: [PlatformApplicationEvent] = []
        var onResign: (() -> Void)?
    }

    private func observe(_ app: WindowsApplication, center: NotificationCenter, log: Log) -> [NSObjectProtocol] {
        PlatformApplicationEvent.allCases.map { event in
            center.addObserver(forName: app.notification(event), object: nil, queue: nil) { _ in
                log.events.append(event)
                if event == .willResignActive { log.onResign?() }
            }
        }
    }

    func testReentrantFocusAndShutdown() {
        let host = Host(), center = NotificationCenter(), log = Log()
        let app = WindowsApplication(host: host, center: center)
        let tokens = observe(app, center: center, log: log)
        defer { tokens.forEach { center.removeObserver($0) } }
        log.onResign = {
            XCTAssertTrue(app.isActive)
            app.update(active: true, hidden: false)
        }
        host.loop = { _, app in
            app.run()
            app.update(active: true, hidden: false)
            app.update(active: true, hidden: false)
            app.update(active: true, hidden: true)
            XCTAssertTrue(app.isActive && !app.isHidden)
            app.terminate()
            app.terminate()
        }
        app.run()
        app.run()
        XCTAssertFalse(app.isRunning || app.isActive)
        XCTAssertEqual(host.quits, 1)
        XCTAssertEqual(log.events, [.didFinishLaunching, .didBecomeActive, .willResignActive, .didResignActive,
                                    .didHide, .didUnhide, .didBecomeActive, .willTerminate])
    }

    func testNestedModalResponsesAreIndependent() {
        let host = Host(), inner = Window(), outer = Window()
        host.windows = [outer, inner]
        host.loop = { host, app in
            host.events = [{ XCTAssertEqual(app.runModal(for: inner), -1001) }, { app.abortModal() }, {
                app.stopModal(code: 0)
                app.abortModal()
            }]
            XCTAssertEqual(app.runModal(for: outer), 0)
            host.events = [{ app.stopModal(code: nil) }]
            XCTAssertEqual(app.runModal(for: outer), -1000)
        }
        WindowsApplication(host: host).run()
    }

    func testClosedWindowAndEmptyQueue() {
        let host = Host(), window = Window()
        host.windows = [window]
        host.loop = { host, app in
            XCTAssertEqual(app.runModal(for: window), -1001)
            host.events = [{ host.windows.removeAll() }]
            XCTAssertEqual(app.runModal(for: window), -1001)
            XCTAssertEqual(app.runModal(for: window), -1)
        }
        WindowsApplication(host: host).run()
    }

    func testTerminationAbortsModal() {
        let host = Host(), window = Window()
        host.windows = [window]
        host.loop = { host, app in
            host.events = [{ app.terminate() }]
            XCTAssertEqual(app.runModal(for: window), -1001)
        }
        WindowsApplication(host: host).run()
        XCTAssertEqual(host.quits, 1)
    }

    func testSessionEndPostsWillTerminateOnce() {
        let host = Host(), center = NotificationCenter(), log = Log()
        let app = WindowsApplication(host: host, center: center)
        let tokens = observe(app, center: center, log: log)
        defer { tokens.forEach { center.removeObserver($0) } }
        host.loop = { host, app in
            host.events = [{ app.sessionWillEnd() }, { app.terminate() }]
            XCTAssertEqual(app.runModal(for: host.windows[0]), -1001)
            app.sessionWillEnd()
            app.terminate()
            XCTAssertEqual(host.quits, 0)
        }
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
    }

    func testEventLoopEndPostsWillTerminateOnce() {
        let host = Host(), center = NotificationCenter(), log = Log()
        let app = WindowsApplication(host: host, center: center)
        let tokens = observe(app, center: center, log: log)
        defer { tokens.forEach { center.removeObserver($0) } }
        app.run()
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
        XCTAssertEqual(host.quits, 0)
    }

    func testRefusedActivationFlashesTaskbar() {
        let host = Host(), app = WindowsApplication(host: host)
        host.activationResult = false
        app.activate(ignoringOtherApps: true)
        app.activateCooperatively()
        XCTAssertEqual(host.activations, [true, false])
        XCTAssertEqual(host.flashes, [false, false])
        XCTAssertTrue(host.cancelled.isEmpty)
    }

    func testSuccessfulActivationCancelsCriticalAttention() {
        let host = Host(), app = WindowsApplication(host: host)
        host.loop = { host, app in
            let critical = app.requestUserAttention(.critical)
            XCTAssertEqual(host.flashes, [true])
            app.activate(ignoringOtherApps: true)
            XCTAssertEqual(host.cancelled, [critical])
        }
        app.run()
    }

    func testCriticalAttentionStopsWhenWindowComesToFront() {
        let host = Host(), app = WindowsApplication(host: host)
        host.loop = { host, app in
            let critical = app.requestUserAttention(.critical)
            app.update(active: true, hidden: false)
            XCTAssertEqual(host.cancelled, [critical])
        }
        app.run()
    }

    func testInformationalAttentionIsNotCancelledByActivation() {
        let host = Host(), app = WindowsApplication(host: host)
        host.loop = { host, app in
            _ = app.requestUserAttention(.informational)
            app.update(active: true, hidden: false)
            XCTAssertEqual(host.flashes, [false])
            XCTAssertTrue(host.cancelled.isEmpty)
        }
        app.run()
    }

    func testWindowQueriesAndActionsUseCurrentHost() {
        let host = Host(), app = WindowsApplication(host: host)
        XCTAssertTrue(app.hasWindow(named: "chat"))
        XCTAssertTrue(app.isVisible)
        XCTAssertTrue(app.sendAction(named: "copy:", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "copy:\0", from: app.keyWindow))
        host.windows.removeAll()
        XCTAssertNil(app.keyWindow)
        XCTAssertFalse(app.hasWindow(named: "chat") || app.isVisible)
    }

    func testDesktopRequests() {
        let host = Host(), app = WindowsApplication(host: host)
        app.activateCooperatively()
        app.activate(ignoringOtherApps: true)
        XCTAssertEqual(host.activations, [false, true])
        XCTAssertFalse(app.isActive)
        XCTAssertEqual(app.requestUserAttention(.critical), 1)
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = nil
        XCTAssertEqual(host.writes, 2)
    }
}
