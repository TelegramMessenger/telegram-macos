import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsApplicationTests: XCTestCase {
    private final class Window: PlatformNamedWindow {
        let name = "chat"
        let watch: WindowsWindowWatch
        var isEnabled = true
        weak var host: Host?

        init(foreground: Bool = true) {
            watch = WindowsWindowWatch(.init(foreground: foreground, shown: true))
            watch.controls = (setEnabled: { [unowned self] enabled in
                defer { isEnabled = enabled }
                return isEnabled != enabled
            }, focus: { [unowned self] in
                host?.focused.append(ObjectIdentifier(self))
                host?.setForeground(self)
            })
        }
    }
    private final class StatusItem: PlatformStatusItem {
        func remove() {}
    }

    final class Host: WindowsTaskbarBadgeHost, WindowsWindowWatchHost {
        var loop: ((Host, WindowsApplication) -> Void)?
        var events: [() -> Void] = []
        var windows: [AnyObject] = [Window()] {
            didSet { windows.forEach { ($0 as? Window)?.host = self } }
        }
        var quits = 0
        var allowsActivation = true
        var activations: [Bool] = []
        var flashes: [WindowsTaskbarFlash] = []
        var focused: [ObjectIdentifier] = []
        var hides = 0
        var policy = PlatformActivationPolicy.regular
        lazy var taskbarBadge = WindowsTaskbarBadge(badgeUpdater: { [weak self] _, done in
            self?.badgeWrites += 1
            done(true)
        })
        var badgeWrites = 0
        var icon: PlatformApplicationIcon?
        var status: PlatformStatusItem?
        var isRightToLeft = false
        var effectiveAppearance = PlatformAppearance.light
        var accentColor: PlatformDeviceRGBA?
        var appearanceChanged: (() -> Void)?
        func run(_ application: WindowsApplication) { loop?(self, application) }
        func quit() { quits += 1 }
        func dispatchModalEvent(for window: AnyObject) -> Bool {
            guard !events.isEmpty else { return false }
            events.removeFirst()()
            return true
        }
        func close(_ closing: AnyObject) {
            guard let window = closing as? Window else { return }
            window.watch.update(.init(foreground: false, shown: false))
            window.watch.close()
            windows.removeAll { $0 === window }
        }
        func setForeground(_ window: AnyObject?) {
            for case let other as Window in windows {
                other.watch.update(.init(foreground: other === window, shown: true, minimized: other.watch.state.isMinimized))
            }
        }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { sender === windows.first }
        func activate(force: Bool) -> Bool {
            activations.append(force)
            return allowsActivation
        }
        func flashTaskbar(_ flash: WindowsTaskbarFlash) { flashes.append(flash) }
        func hide() { hides += 1 }
        func setActivationPolicy(_ policy: PlatformActivationPolicy) { self.policy = policy }
        func makeStatusItem() -> PlatformStatusItem? { status }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
            appearanceChanged = handler
            return PlatformBlockObservation { [weak self] in self?.appearanceChanged = nil }
        }
        func windowWatch(for window: AnyObject) -> WindowsWindowWatch? {
            (windows.first { $0 === window } as? Window)?.watch
        }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? {
            windows.first.map { PlatformWindowHit(window: $0, point: point) }
        }
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws {}
        let deviceModelName = "Windows"
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
            appearance == .dark ? PlatformColor(red: 0, green: 0, blue: 0) : PlatformColor(red: 1, green: 0, blue: 0)
        }
    }

    private final class Log {
        var events: [PlatformApplicationEvent] = []
        var handlers: [PlatformApplicationEvent: () -> Void] = [:]
        private let center: NotificationCenter
        private var tokens: [NSObjectProtocol] = []

        init(_ app: WindowsApplication, _ center: NotificationCenter) {
            self.center = center
            tokens = PlatformApplicationEvent.allCases.map { event in
                center.addObserver(forName: app.notification(event), object: nil, queue: nil) { [weak self] _ in
                    self?.events.append(event)
                    self?.handlers.removeValue(forKey: event)?()
                }
            }
        }

        deinit { tokens.forEach(center.removeObserver) }
    }

    func testFocusAndHideOrderSurvivesReentrantUpdates() {
        let host = Host(), center = NotificationCenter()
        let app = WindowsApplication(host: host, center: center)
        let log = Log(app, center)
        host.loop = { _, app in
            app.update(active: true, hidden: false)
            app.update(active: true, hidden: false)
            log.handlers[.willResignActive] = {
                XCTAssertTrue(app.isActive)
                app.update(active: true, hidden: false)
            }
            app.update(active: true, hidden: true)
            XCTAssertTrue(app.isActive && !app.isHidden)
            log.handlers[.didHide] = { app.update(active: true, hidden: false) }
            app.update(active: false, hidden: true)
            XCTAssertTrue(app.isActive && !app.isHidden)
        }
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .didBecomeActive,
                                    .willResignActive, .didResignActive, .didHide, .didUnhide, .didBecomeActive,
                                    .willResignActive, .didResignActive, .didHide, .didUnhide, .didBecomeActive,
                                    .willTerminate])
    }

    func testNestedModalWindowsKeepSeparateResults() {
        let host = Host(), outer = Window(), inner = Window()
        host.windows = [outer, inner]
        host.loop = { host, app in
            host.events = [{
                host.events.insert({
                    app.stopModal(code: 0)
                    app.abortModal()
                }, at: 0)
                XCTAssertEqual(app.runModal(for: inner), 0)
            }, { app.stopModal(code: 7) }]
            XCTAssertEqual(app.runModal(for: outer), 7)
            host.events = [{ app.stopModal(code: nil) }]
            XCTAssertEqual(app.runModal(for: outer), -1000)
            app.stopModal(code: 3)
            host.events = [{ app.abortModal() }]
            XCTAssertEqual(app.runModal(for: outer), -1001)
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    func testClosedWindowAndEndedLoopFinishUnansweredModal() {
        let host = Host(), outer = Window(), inner = Window()
        host.windows = [outer, inner]
        host.loop = { host, app in
            XCTAssertEqual(app.runModal(for: outer), -1001)
            host.events = [{
                host.events.insert(contentsOf: [{ host.windows.removeAll { $0 === outer } }, { app.stopModal(code: 2) }], at: 0)
                XCTAssertEqual(app.runModal(for: inner), 2)
            }, { XCTFail("the closed window still dispatches") }]
            XCTAssertEqual(app.runModal(for: outer), -1001)
            XCTAssertEqual(host.events.count, 1)
            XCTAssertEqual(app.runModal(for: outer), -1)
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    private func background() -> Window { Window(foreground: false) }

    func testModalWindowDisablesTheOthersAndReturnsTheFocus() {
        let host = Host(), late = background(), chat = background(), side = background(), main = background(), alert = background()
        host.windows = [chat, side, main, alert]
        side.isEnabled = false
        host.loop = { host, app in
            host.setForeground(main)
            host.events = [{
                XCTAssertTrue(app.keyWindow === alert && alert.isEnabled && !main.isEnabled)
                host.windows.append(late)
                host.setForeground(late)
            }, {
                XCTAssertTrue(app.keyWindow === alert && !late.isEnabled)
                app.stopModal(code: 1)
                XCTAssertFalse(main.isEnabled)
            }]
            XCTAssertEqual(app.runModal(for: alert), 1)
            XCTAssertTrue(chat.isEnabled && main.isEnabled && late.isEnabled && !side.isEnabled)
            XCTAssertEqual(host.focused, [alert, alert, late].map(ObjectIdentifier.init))
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    func testModalWindowThatIsAlreadyInFrontReturnsTheFocusToTheLastUsedOne() {
        let host = Host(), main = background(), chat = background(), alert = background()
        host.windows = [main, chat, alert]
        host.loop = { host, app in
            for window in [main, chat, alert] { host.setForeground(window) }
            host.events = [{ app.stopModal(code: 0) }]
            XCTAssertEqual(app.runModal(for: alert), 0)
            XCTAssertTrue(app.keyWindow === chat)
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    func testModalWindowKeepsTheFocusWhileAWindowOfTheAppIsKey() {
        let host = Host(), main = background(), alert = background(), chat = TrackedWindow()
        host.windows = [main, alert]
        host.loop = { host, app in
            host.setForeground(main)
            app.update(active: true, hidden: false)
            app.track(chat, .raised)
            host.events = [{ XCTAssertTrue(app.hasModalWindow) }, { app.stopModal(code: 4) }]
            XCTAssertEqual(app.runModal(for: alert), 4)
            XCTAssertFalse(app.hasModalWindow)
            XCTAssertTrue(app.keyWindow === chat)
            XCTAssertEqual(host.focused, [alert, main].map(ObjectIdentifier.init))
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    private final class TrackedWindow: PlatformTrackedWindow {
        let frame = CGRect(), windowNumber = 1, backingScaleFactor: CGFloat = 1
        let canBecomeKey = true, isKeyWindow = true, isVisible = true, isExposed = true, ignoresMouseEvents = false
        let visibleScreenFrame: CGRect? = nil, contentHost: PlatformHost? = nil, pointerLocation = CGPoint()
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    func testNestedModalWindowReturnsTheFocusToTheOuterOne() {
        let host = Host(), main = background(), outer = background(), inner = background()
        host.windows = [main, outer, inner]
        host.loop = { host, app in
            host.setForeground(main)
            var answer: PlatformObservation?
            host.events = [{
                XCTAssertFalse(inner.isEnabled)
                host.events.insert({
                    XCTAssertTrue(inner.isEnabled && !outer.isEnabled && !main.isEnabled)
                    answer = app.observeWindow(outer, [.focus]) { _ in app.stopModal(code: 5) }
                    app.stopModal(code: 0)
                }, at: 0)
                XCTAssertEqual(app.runModal(for: inner), 0)
                answer?.cancel()
                XCTAssertTrue(outer.isEnabled && !inner.isEnabled && !main.isEnabled)
                XCTAssertTrue(app.keyWindow === outer)
                host.close(inner)
            }]
            XCTAssertEqual(app.runModal(for: outer), 5)
            XCTAssertTrue(main.isEnabled && outer.isEnabled)
            XCTAssertTrue(app.keyWindow === main)
        }
        WindowsApplication(host: host, center: NotificationCenter()).run()
    }

    func testModalWindowBehindAnotherApplicationDoesNotTakeTheFocus() {
        for closes in [false, true] {
            let host = Host(), main = background(), alert = background()
            host.windows = [main, alert]
            host.loop = { host, app in
                host.events = [{
                    host.setForeground(nil)
                    if closes { host.close(alert) } else { app.stopModal(code: 0) }
                }]
                XCTAssertEqual(app.runModal(for: alert), closes ? -1001 : 0)
                XCTAssertTrue(main.isEnabled)
                XCTAssertEqual(host.focused, [ObjectIdentifier(alert)])
            }
            WindowsApplication(host: host, center: NotificationCenter()).run()
        }
    }

    func testWindowOpenedByTheAnswerKeepsTheFocus() {
        for closes in [false, true] {
            let host = Host(), main = background(), alert = background(), settings = background()
            host.windows = [main, alert]
            host.loop = { host, app in
                host.setForeground(main)
                host.events = [{
                    if closes { host.close(alert) } else { app.stopModal(code: 0) }
                    host.windows.append(settings)
                    host.setForeground(settings)
                }]
                XCTAssertEqual(app.runModal(for: alert), closes ? -1001 : 0)
                XCTAssertTrue(main.isEnabled && settings.isEnabled && app.keyWindow === settings)
                XCTAssertEqual(alert.watch.setEnabled(false), !closes)
            }
            WindowsApplication(host: host, center: NotificationCenter()).run()
        }
    }

    func testModalWindowThatDisappearsReturnsTheFocusToAVisibleWindow() {
        for closes in [false, true] {
            let host = Host(), main = background(), chat = background(), alert = background()
            host.windows = [main, chat, alert]
            host.loop = { host, app in
                host.setForeground(main)
                main.watch.update(.init(foreground: false, shown: true, minimized: true))
                host.events = [{
                    if closes { return host.close(alert) }
                    alert.watch.update(.init(foreground: false, shown: false))
                    app.stopModal(code: 3)
                }]
                XCTAssertEqual(app.runModal(for: alert), closes ? -1001 : 3)
                XCTAssertTrue(main.isEnabled && chat.isEnabled)
                XCTAssertEqual(host.focused, [alert, chat].map(ObjectIdentifier.init))
            }
            WindowsApplication(host: host, center: NotificationCenter()).run()
        }
    }

    func testQuittingFinishesEveryUnansweredModal() {
        for quit in [{ (app: WindowsApplication) in app.terminate() }, { $0.sessionWillEnd() }] {
            let host = Host(), outer = Window(), inner = Window()
            host.windows = [outer, inner]
            host.loop = { host, app in
                host.events = [{
                    host.events = [{ quit(app) }]
                    XCTAssertEqual(app.runModal(for: inner), -1001)
                }]
                XCTAssertEqual(app.runModal(for: outer), -1001)
                XCTAssertEqual(app.runModal(for: outer), -1)
            }
            WindowsApplication(host: host, center: NotificationCenter()).run()
            XCTAssertEqual(host.quits, 1)
        }
    }

    func testTerminateAndClosedSessionPostWillTerminateOnce() {
        for quit in [{ (app: WindowsApplication) in app.terminate() }, { $0.sessionWillEnd() }] {
            let host = Host(), center = NotificationCenter()
            let app = WindowsApplication(host: host, center: center)
            let log = Log(app, center)
            host.loop = { host, app in
                log.handlers[.willTerminate] = {
                    XCTAssertEqual(host.quits, 0)
                    app.terminate()
                    app.sessionWillEnd()
                }
                quit(app)
                XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
                app.terminate()
                app.sessionWillEnd()
                app.update(active: true, hidden: false)
                app.screenParametersChanged()
                app.occlusionChanged()
            }
            app.run()
            app.sessionWillEnd()
            app.run()
            XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
            XCTAssertEqual(host.quits, 1)
            XCTAssertFalse(app.isRunning || app.isActive)
        }
    }

    func testEndOfEventLoopPostsWillTerminateOnce() {
        let host = Host(), center = NotificationCenter()
        let app = WindowsApplication(host: host, center: center)
        let log = Log(app, center)
        app.terminate()
        app.sessionWillEnd()
        XCTAssertEqual(log.events, [])
        host.loop = { _, app in
            XCTAssertTrue(app.isRunning)
            app.screenParametersChanged()
            app.occlusionChanged()
        }
        app.run()
        app.terminate()
        app.sessionWillEnd()
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .didChangeScreenParameters, .didChangeOcclusionState, .willTerminate])
        XCTAssertEqual(host.quits, 0)
    }

    func testRefusedActivationFlashesTaskbar() {
        let host = Host(), app = WindowsApplication(host: host)
        app.activate(ignoringOtherApps: true)
        app.activateCooperatively()
        XCTAssertEqual(host.flashes, [])
        host.allowsActivation = false
        app.activate(ignoringOtherApps: true)
        app.activateCooperatively()
        XCTAssertEqual(host.activations, [true, false, true, false])
        XCTAssertEqual(host.flashes, [.times(3), .times(3)])
        XCTAssertFalse(app.isActive)
    }

    func testUserAttentionFlashesUntilForegroundOnlyWhenCritical() {
        let host = Host(), app = WindowsApplication(host: host, center: NotificationCenter())
        let first = app.requestUserAttention(.informational)
        let second = app.requestUserAttention(.critical)
        XCTAssertTrue(first != 0 && second != 0 && first != second)
        XCTAssertEqual(host.flashes, [.times(3), .untilForeground])
        host.loop = { _, app in
            app.update(active: true, hidden: false)
            XCTAssertEqual(app.requestUserAttention(.informational), 0)
            XCTAssertEqual(app.requestUserAttention(.critical), 0)
        }
        app.run()
        XCTAssertEqual(host.flashes, [.times(3), .untilForeground])
    }

    func testWindowQueriesAndActionsUseCurrentHost() {
        let host = Host(), app = WindowsApplication(host: host)
        let window = Window()
        host.windows = [window]
        var changes: [PlatformWindowEvent] = []
        let observation = app.observeWindow(window, [.close]) { changes.append($0) }
        window.watch.update(.init(foreground: false, shown: true))
        XCTAssertNil(app.keyWindow)
        window.watch.update(.init(foreground: true, shown: true))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(app.windowState(window).isKey)
        XCTAssertTrue(app.windowHit(at: CGPoint(x: 1, y: 2))?.window === window)
        XCTAssertTrue(app.hasWindow(named: "chat") && app.isVisible)
        XCTAssertTrue(app.sendAction(named: "copy:", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "copy:\0", from: app.keyWindow))
        window.watch.close()
        observation.cancel()
        XCTAssertEqual(changes, [.close])
        XCTAssertEqual(app.windowState(window), PlatformWindowState())
        host.windows.removeAll()
        XCTAssertNil(app.keyWindow)
        XCTAssertFalse(app.hasWindow(named: "chat") || app.isVisible)
    }

    func testPackagedBadgeUsesNumericXMLAndPreservesHostLabel() {
        let host = Host(), app = WindowsApplication(host: host)
        var notifications: [WindowsBadgeNotification] = []
        host.taskbarBadge = WindowsTaskbarBadge(badgeUpdater: { notification, done in
            notifications.append(notification)
            done(true)
        })
        for label in ["12", "012", "1\"/>", "2147483648", "-1", "2147483647"] {
            app.dockBadgeLabel = label
            XCTAssertEqual(app.dockBadgeLabel, label)
        }
        app.dockBadgeLabel = nil
        XCTAssertEqual(notifications, [
            .update(xml: "<badge value=\"12\"/>"), .clear,
            .update(xml: "<badge value=\"2147483647\"/>"), .clear
        ])
    }

    func testOverlayPreservesExactAccessibleCountAndClears() {
        let host = Host(), app = WindowsApplication(host: host)
        var overlays: [WindowsTaskbarOverlay?] = []
        host.taskbarBadge = WindowsTaskbarBadge(describeUnread: { "Unread: \($0)" }) { overlay, done in
            overlays.append(overlay)
            done(true)
        }
        for label in ["99", "100", "101", "101", "0"] { app.dockBadgeLabel = label }
        XCTAssertEqual(overlays.map { $0?.text }, ["99", "99+", "99+", nil])
        XCTAssertEqual(overlays.compactMap { $0?.accessibilityDescription }, ["Unread: 99", "Unread: 100", "Unread: 101"])
    }

    func testLateCompletionCannotOverwritePendingClear() {
        var calls: [WindowsBadgeNotification] = []
        var replies: [WindowsTaskbarBadge.Completion] = []
        let badge = WindowsTaskbarBadge(badgeUpdater: { action, done in
            calls.append(action)
            replies.append(done)
        })
        badge.update("2")
        badge.update("4")
        badge.update(nil)
        XCTAssertEqual(calls.count, 1)
        replies[0](true)
        replies[0](false)
        badge.flush()
        XCTAssertEqual(calls, [.update(xml: "<badge value=\"2\"/>"), .clear])
        guard replies.count == 2 else { return XCTFail() }
        replies[1](false)
        XCTAssertEqual(calls.count, 2)
        badge.flush()
        XCTAssertEqual(calls.last, .clear)
        guard replies.count == 3 else { return XCTFail() }
        replies[2](true)
        badge.flush()
        XCTAssertEqual(calls.count, 3)
    }

    func testSynchronousFailureDrainsLatestUpdateWithoutNestedCalls() {
        weak var active: WindowsTaskbarBadge?
        var sending = false
        var labels: [String] = []
        let badge = WindowsTaskbarBadge(describeUnread: String.init) { overlay, done in
            XCTAssertFalse(sending)
            sending = true
            labels.append(overlay?.text ?? "clear")
            if labels.count == 1 {
                active?.update("6")
                active?.update("7")
                done(false)
            } else {
                done(true)
            }
            sending = false
        }
        active = badge
        badge.update("5")
        XCTAssertEqual(labels, ["5", "7"])
    }

    func testDesktopRequestsReachHost() {
        let host = Host(), app = WindowsApplication(host: host)
        let status = StatusItem()
        app.hide()
        app.setActivationPolicy(.accessory)
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = nil
        host.status = status
        host.isRightToLeft = true
        host.effectiveAppearance = .dark
        host.accentColor = (0, 0.5, 1, 1)
        var appearances = 0
        let observation = app.observeAppearance { appearances += 1 }
        host.appearanceChanged?()
        observation.cancel()
        XCTAssertEqual(host.hides, 1)
        XCTAssertEqual(host.policy, .accessory)
        XCTAssertEqual(host.badgeWrites, 2)
        XCTAssertNil(app.dockBadgeLabel)
        XCTAssertTrue(app.makeStatusItem() === status)
        XCTAssertTrue(app.isRightToLeft)
        XCTAssertEqual(app.effectiveAppearance, .dark)
        XCTAssertEqual(app.accentColor?.green, 0.5)
        XCTAssertEqual(app.systemColor(.red, appearance: nil), PlatformColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(app.systemColor(.red, appearance: .light), PlatformColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(appearances, 1)
        XCTAssertNil(host.appearanceChanged)
    }

    func testRelaunchIsIdempotentAndRestartsAfterWatcherExit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("windows-restart-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: root.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: root) }
        let app = WindowsApplication(host: Host())
        app.program = root.path
        var waiting = true
        var launches = 0
        app.start = { _, _ in
            launches += 1
            return WindowsRestart { waiting }
        }
        try app.relaunchAfterExit()
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 1)
        waiting = false
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 2)
    }

    func testRelaunchCanRetryAfterStartFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("windows-restart-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: root.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: root) }
        let app = WindowsApplication(host: Host())
        app.program = root.path
        var launches = 0
        app.start = { _, _ in
            launches += 1
            if launches == 1 { throw CocoaError(.fileReadNoPermission) }
            return WindowsRestart { true }
        }
        XCTAssertThrowsError(try app.relaunchAfterExit())
        XCTAssertNil(app.restart)
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 2)
    }

    func testRelaunchRejectsMissingAndDirectoryPathsWithoutStarting() throws {
        let app = WindowsApplication(host: Host())
        var launches = 0
        app.start = { _, _ in
            launches += 1
            return WindowsRestart { true }
        }
        for path in [nil, "", FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path] {
            app.program = path
            XCTAssertThrowsError(try app.relaunchAfterExit()) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .executableNotLoadable)
            }
        }
        app.program = FileManager.default.temporaryDirectory.path
        XCTAssertThrowsError(try app.relaunchAfterExit())
        XCTAssertEqual(launches, 0)
    }

    func testRelaunchCommandRoundTripsSpecialProgramPath() throws {
        let path = "C:\\Program Files\\Telegram & 'quote' \"unicode\" \("🦄")"
        let command = WindowsRestart.command(program: path, programArguments: ["--root", "D:\\my data\\"], systemDirectory: "C:\\Windows")
        XCTAssertEqual(command.shell, "C:\\Windows\\WindowsPowerShell\\v1.0\\powershell.exe")
        let encoded = try XCTUnwrap(command.arguments.split(separator: " ").last)
        let scriptData = try XCTUnwrap(Data(base64Encoded: String(encoded)))
        let codeUnits = stride(from: 0, to: scriptData.count, by: 2).map { UInt16(scriptData[$0]) | UInt16(scriptData[$0 + 1]) << 8 }
        let script = String(decoding: codeUnits, as: UTF16.self)
        let prefix = "[Console]::In.ReadToEnd() | Out-Null; Start-Process -FilePath ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"
        XCTAssertTrue(script.hasPrefix(prefix))
        XCTAssertTrue(script.hasSuffix(" -ArgumentList ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data(#""--root" "D:\my data\\""#.utf8).base64EncodedString())')))"))
        XCTAssertTrue(script.contains(Data(path.utf8).base64EncodedString()))
    }
}
