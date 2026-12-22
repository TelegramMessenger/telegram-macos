import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxApplicationTests: XCTestCase {
    func testLauncherTracksHostBadgeAndClearsOnExit() throws {
        let host = Host()
        host.badge = "42"
        var updates: [LinuxLauncherUpdate] = []
        let launcher = try XCTUnwrap(LinuxLauncherBadge(desktopFile: "org.telegram.desktop") {
            updates.append($0)
            return true
        })
        let app = LinuxApplication(host: host, launcher: launcher)
        host.loop = { _, app in
            app.dockBadgeLabel = "42"
            app.dockBadgeLabel = nil
            app.dockBadgeLabel = "2147483647"
            XCTAssertEqual(app.dockBadgeLabel, "2147483647")
            launcher.launcherDidRestart()
        }
        app.run()
        XCTAssertEqual(updates.map(\.count), [42, 0, 2147483647, 2147483647, 0])
        XCTAssertEqual(Set(updates.map(\.uri)), ["application://org.telegram.desktop"])
    }

    func testLauncherRetriesFailuresAndCoalescesReentrantChanges() throws {
        var counts: [Int64] = []
        weak var active: LinuxLauncherBadge?
        let launcher = try XCTUnwrap(LinuxLauncherBadge(desktopFile: "telegram.desktop") { update in
            counts.append(update.count)
            if counts.count == 2 {
                active?.update("6")
                active?.update("7")
            }
            return counts.count != 1
        })
        active = launcher
        for label in ["5", "5", "007", "-1", "", "abc", "9223372036854775808"] { launcher.update(label) }
        XCTAssertEqual(counts, [5, 5, 7, 0])
        for name in [".desktop", "../a.desktop", "foo", "a#b.desktop", String(repeating: "a", count: 248) + ".desktop"] {
            XCTAssertNil(LinuxLauncherBadge(desktopFile: name) { _ in true })
        }
    }

    func testLauncherSignalWireFormat() throws {
        var messages: [Data] = []
        let launcher = try XCTUnwrap(LinuxLauncherBadge(desktopFile: "a.desktop") { update in
            XCTAssertNil(update.message(serial: 0))
            if let data = update.message(serial: 0x1234) { messages.append(data) }
            return true
        })
        launcher.update("4294967297")
        launcher.update(nil)
        let signal = try XCTUnwrap(messages.first)
        XCTAssertEqual(Array(signal.prefix(12)), [108, 4, 1, 1, 84, 0, 0, 0, 52, 18, 0, 0])
        XCTAssertTrue(signal.contains(Data("com.canonical.Unity.LauncherEntry\0".utf8)))
        XCTAssertTrue(signal.contains(Data("sa{sv}\0".utf8)))
        var properties = Data([5, 0, 0, 0])
        properties.append(contentsOf: "count\0\u{1}x\0\0\0\0".utf8)
        properties.append(contentsOf: [1, 0, 0, 0, 1, 0, 0, 0, 13, 0, 0, 0])
        properties.append(contentsOf: "count-visible\0\u{1}b\0\0\0\0".utf8)
        properties.append(contentsOf: [1, 0, 0, 0])
        XCTAssertEqual(signal.suffix(52), properties)
        XCTAssertEqual(Array(messages.last?.suffix(4) ?? Data()), [0, 0, 0, 0])
    }

    private final class Window: PlatformNamedWindow { let name = "chat" }

    private final class Host: LinuxApplicationHost {
        var loop: ((Host, LinuxApplication) -> Void)?
        var events: [() -> Void] = []
        var windows: [AnyObject] = [Window()]
        var quits = 0
        var activations: [Bool] = []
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
        func run(_ application: LinuxApplication) { loop?(self, application) }
        func quit() { quits += 1 }
        func dispatchModalEvent(for window: AnyObject) -> Bool {
            guard !events.isEmpty else { return false }
            events.removeFirst()()
            return true
        }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { sender === windows.first }
        func activate(force: Bool) { activations.append(force) }
        func hide() { windows.removeAll() }
        func setActivationPolicy(_ policy: PlatformActivationPolicy) { self.policy = policy }
        func requestAttention(critical: Bool) -> Int { critical ? 2 : 1 }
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
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws { quits += 1 }
        let deviceModelName = "Linux"
        func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
            PlatformColor(red: appearance == .dark ? 0 : 1, green: 0, blue: 0)
        }
    }

    private final class Log {
        var events: [PlatformApplicationEvent] = []
        var onResign: (() -> Void)?
    }

    func testReentrantFocusAndShutdown() {
        let host = Host(), center = NotificationCenter(), log = Log()
        let app = LinuxApplication(host: host, center: center)
        let tokens = PlatformApplicationEvent.allCases.map { event in
            center.addObserver(forName: app.notification(event), object: nil, queue: nil) { _ in
                log.events.append(event)
                if event == .willResignActive { log.onResign?() }
            }
        }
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
        LinuxApplication(host: host).run()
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
        LinuxApplication(host: host).run()
    }

    func testTerminationAbortsModal() {
        let host = Host(), window = Window()
        host.windows = [window]
        host.loop = { host, app in
            host.events = [{ app.terminate() }]
            XCTAssertEqual(app.runModal(for: window), -1001)
        }
        LinuxApplication(host: host).run()
        XCTAssertEqual(host.quits, 1)
    }

    func testWindowQueriesAndActionsUseCurrentHost() {
        let host = Host(), app = LinuxApplication(host: host)
        XCTAssertTrue(app.hasWindow(named: "chat"))
        XCTAssertTrue(app.isVisible)
        XCTAssertTrue(app.sendAction(named: "copy:", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "copy:\0", from: app.keyWindow))
        host.windows.removeAll()
        XCTAssertNil(app.keyWindow)
        XCTAssertFalse(app.hasWindow(named: "chat") || app.isVisible)
    }

    func testDesktopRequests() {
        let host = Host(), app = LinuxApplication(host: host)
        app.activateCooperatively()
        app.activate(ignoringOtherApps: true)
        XCTAssertEqual(host.activations, [false, true])
        XCTAssertFalse(app.isActive)
        XCTAssertEqual(app.requestUserAttention(.critical), 2)
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = nil
        XCTAssertEqual(host.writes, 2)
        XCTAssertEqual(app.systemColor(.red, appearance: nil), PlatformColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(app.systemColor(.red, appearance: .light), PlatformColor(red: 1, green: 0, blue: 0))
    }
}
