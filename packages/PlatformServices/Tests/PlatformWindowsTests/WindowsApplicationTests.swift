import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsApplicationTests: XCTestCase {
    private final class Window: PlatformNamedWindow {
        let name: String
        var isMinimized: Bool
        var isShown: Bool
        var isCovered = false
        var isEnabled = true

        init(_ name: String, isShown: Bool = true, isMinimized: Bool = false) {
            self.name = name
            self.isShown = isShown
            self.isMinimized = isMinimized
        }
    }

    private final class Desktop: WindowsApplicationHost {
        var open: [Window]
        var last: Window?
        var isInForeground = false
        var allowsForeground = true
        var isSlow = false
        var loop: () -> Void = {}
        var events: [() -> Void] = []
        var calls: [String] = []
        var flashes: [WindowsTaskbarFlash] = []
        var badges: [String?] = []
        var quits = 0
        var policy = PlatformActivationPolicy.regular
        var isRightToLeft = false
        var icon: PlatformApplicationIcon?
        private var signal: ((WindowsApplicationSignal) -> Void)?
        private var closing: [ObjectIdentifier: (PlatformWindowEvent) -> Void] = [:]

        init(_ open: [Window]) {
            self.open = open
            last = open.first
        }

        var windowsFrontToBack: [AnyObject] { open }
        var lastKeyWindow: AnyObject? { last }
        var key: Window? { isInForeground ? last : nil }

        func send(_ signal: WindowsApplicationSignal) { self.signal?(signal) }

        func focus(_ window: Window?) {
            isInForeground = window != nil
            if let window { last = window }
            send(.stateChanged)
        }

        func close(_ window: Window) {
            closing[ObjectIdentifier(window)]?(.close)
            open.removeAll { $0 === window }
            leave(window)
        }

        private func leave(_ window: Window) {
            guard key === window else { return send(.stateChanged) }
            focus(nil)
        }

        private func set(_ window: AnyObject, shown: Bool) {
            guard let window = window as? Window else { return }
            calls.append((shown ? "show " : "hide ") + window.name)
            let change = {
                window.isShown = shown
                if shown { self.send(.stateChanged) } else { self.leave(window) }
            }
            if isSlow { events.append(change) } else { change() }
        }

        func observe(_ handler: @escaping (WindowsApplicationSignal) -> Void) -> PlatformObservation {
            signal = handler
            return PlatformBlockObservation { [weak self] in self?.signal = nil }
        }

        func run(_ started: @escaping () -> Void) {
            started()
            loop()
        }

        func dispatchNextEvent() -> Bool {
            guard !events.isEmpty else { return false }
            events.removeFirst()()
            return true
        }

        func quit() { quits += 1 }
        func isShown(_ window: AnyObject) -> Bool { (window as? Window)?.isShown == true }
        func show(_ window: AnyObject) { set(window, shown: true) }
        func hide(_ window: AnyObject) { set(window, shown: false) }
        func enable(_ window: AnyObject) { (window as? Window)?.isEnabled = true }

        func disable(_ window: AnyObject) -> Bool {
            guard let window = window as? Window, window.isEnabled else { return false }
            window.isEnabled = false
            return true
        }

        func bringToFront(_ window: AnyObject) {
            guard let window = window as? Window else { return }
            calls.append("front " + window.name)
            if allowsForeground { focus(window) } else { send(.stateChanged) }
        }

        func flash(_ window: AnyObject, _ flash: WindowsTaskbarFlash) { flashes.append(flash) }
        func setBadge(_ label: String?) { badges.append(label) }
        func setActivationPolicy(_ policy: PlatformActivationPolicy) { self.policy = policy }
        func makeStatusItem() -> PlatformStatusItem? { nil }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { name == "copy:" && sender === key }

        func windowState(_ window: AnyObject) -> PlatformWindowState {
            guard let window = window as? Window else { return PlatformWindowState() }
            let isOnScreen = window.isShown && !window.isMinimized
            return PlatformWindowState(isKey: key === window, isVisible: isOnScreen && !window.isCovered, isMinimized: window.isMinimized, isOrderedIn: isOnScreen)
        }

        func windowHit(at point: CGPoint) -> PlatformWindowHit? {
            open.first.map { PlatformWindowHit(window: $0, point: point) }
        }

        func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
            let id = ObjectIdentifier(window)
            if events.contains(.close) { closing[id] = handler }
            return PlatformBlockObservation { [weak self] in self?.closing[id] = nil }
        }
    }

    private final class Settings: WindowsSettingsSource {
        var snapshot = WindowsSystemSettingsSnapshot()
        var changed: () -> Void = {}

        func currentSettings() -> WindowsSystemSettingsSnapshot { snapshot }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation {}
        }
    }

    private final class Displays: WindowsDisplaySource {
        var width = 1920
        var changed: () -> Void = {}

        func currentMonitors() -> [WindowsMonitor] {
            let bounds = WindowsRect(left: 0, top: 0, right: width, bottom: 1080)
            return [WindowsMonitor(devicePath: "main", bounds: bounds, workArea: bounds, dpi: 96, refreshRate: 60, isPrimary: true)]
        }

        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation {}
        }
    }

    private let center = NotificationCenter()
    private let settings = Settings()
    private let displays = Displays()
    private lazy var screens = WindowsScreens(source: displays)
    private var log: [PlatformApplicationEvent] = []
    private var reactions: [PlatformApplicationEvent: () -> Void] = [:]
    private var tokens: [NSObjectProtocol] = []

    override func tearDown() {
        tokens.forEach { center.removeObserver($0) }
    }

    private func application(_ desktop: Desktop) -> WindowsApplication {
        let application = WindowsApplication(
            host: desktop,
            appearance: WindowsAppearanceCenter(source: settings, deliver: { $0() }),
            screens: screens,
            center: center
        )
        tokens += PlatformApplicationEvent.allCases.map { event in
            center.addObserver(forName: application.notification(event), object: nil, queue: nil) { [unowned self] _ in
                self.log.append(event)
                self.reactions.removeValue(forKey: event)?()
            }
        }
        return application
    }

    private func events(_ change: () -> Void) -> [PlatformApplicationEvent] {
        log = []
        change()
        return log
    }

    func testWindowMessages() {
        XCTAssertEqual(WindowsApplicationSignal.windowMessage(0x001C, wParam: 1), .stateChanged)
        XCTAssertEqual(WindowsApplicationSignal.windowMessage(0x0086, wParam: 1), .stateChanged)
        XCTAssertEqual(WindowsApplicationSignal.windowMessage(0x0016, wParam: 1), .sessionEnded)
        XCTAssertNil(WindowsApplicationSignal.windowMessage(0x0016, wParam: 0))
        XCTAssertNil(WindowsApplicationSignal.windowMessage(0x0006, wParam: 1))
    }

    func testRefusedActivationLeavesTheApplicationInactive() {
        let main = Window("main"), desktop = Desktop([main]), app = application(desktop)
        desktop.allowsForeground = false
        desktop.loop = {
            XCTAssertEqual(self.log, [.didFinishLaunching, .didChangeOcclusionState])
            XCTAssertEqual(self.events { app.activate(ignoringOtherApps: true) }, [])
            XCTAssertEqual(desktop.calls, ["front main"])
            XCTAssertFalse(app.isActive)
            XCTAssertNil(app.keyWindow)
            XCTAssertEqual(self.events { desktop.focus(main) }, [.didBecomeActive])
            XCTAssertTrue(app.isActive)
            XCTAssertTrue(app.keyWindow === main)
        }
        app.run()
        XCTAssertFalse(app.isRunning || app.isActive)
    }

    func testAHandlerCanActivateAgainWhileHiding() {
        let main = Window("main"), desktop = Desktop([main]), app = application(desktop)
        desktop.isInForeground = true
        desktop.loop = {
            XCTAssertEqual(self.log, [.didFinishLaunching, .didChangeOcclusionState, .didBecomeActive])
            self.reactions[.didHide] = {
                XCTAssertFalse(app.isActive || app.isVisible)
                app.activate(ignoringOtherApps: true)
                XCTAssertTrue(app.isHidden)
            }
            XCTAssertEqual(self.events { app.hide() }, [.willResignActive, .didResignActive, .didHide, .didUnhide, .didBecomeActive])
            XCTAssertTrue(app.isActive && app.isVisible && !app.isHidden)
        }
        app.run()
    }

    func testHiddenWindowsReturnInTheirOrder() {
        let player = Window("player"), main = Window("main"), chat = Window("chat", isMinimized: true), closed = Window("closed"), drafts = Window("drafts", isShown: false)
        let desktop = Desktop([player, main, chat, closed, drafts]), app = application(desktop)
        desktop.loop = {
            desktop.focus(main)
            app.hide()
            app.hide()
            XCTAssertEqual(desktop.calls, ["hide player", "hide chat", "hide closed", "hide main"])
            XCTAssertTrue(app.isHidden)
            desktop.close(closed)
            desktop.calls = []
            self.reactions[.didUnhide] = { XCTAssertTrue(player.isShown && main.isShown && chat.isShown) }
            app.activateCooperatively()
            XCTAssertEqual(desktop.calls, ["show chat", "show main", "show player", "front main"])
            XCTAssertFalse(app.isHidden)
        }
        app.run()
    }

    func testAWindowThatIsShownBringsBackTheOthers() {
        let main = Window("main"), chat = Window("chat"), desktop = Desktop([main, chat]), app = application(desktop)
        desktop.loop = {
            app.hide()
            desktop.calls = []
            desktop.isInForeground = true
            XCTAssertEqual(self.events { desktop.send(.stateChanged) }, [])
            XCTAssertFalse(app.isActive)
            XCTAssertEqual(self.events { desktop.show(chat) }, [.didUnhide, .didChangeOcclusionState, .didBecomeActive])
            XCTAssertTrue(main.isShown)
        }
        app.run()
    }

    func testHidingWaitsUntilTheWindowsAreGone() {
        let main = Window("main"), chat = Window("chat"), desktop = Desktop([main, chat]), app = application(desktop)
        desktop.isSlow = true
        desktop.loop = {
            desktop.focus(main)
            XCTAssertEqual(self.events { app.hide() }, [])
            XCTAssertEqual(self.events { _ = desktop.dispatchNextEvent() }, [])
            XCTAssertFalse(app.isHidden)
            XCTAssertEqual(self.events { _ = desktop.dispatchNextEvent() }, [.willResignActive, .didResignActive, .didHide, .didChangeOcclusionState])
            desktop.calls = []
            app.activate(ignoringOtherApps: true)
            XCTAssertEqual(desktop.calls, ["show chat", "show main", "front main"])
        }
        app.run()
    }

    func testAModalWindowReturnsFocusToTheApplication() {
        let main = Window("main"), locked = Window("locked"), alert = Window("alert", isShown: false)
        let desktop = Desktop([main, locked, alert]), app = application(desktop)
        locked.isEnabled = false
        desktop.loop = {
            desktop.focus(main)
            desktop.events = [{
                XCTAssertTrue(alert.isShown && app.keyWindow === alert)
                XCTAssertTrue(!main.isEnabled && alert.isEnabled)
            }, { desktop.close(alert) }]
            XCTAssertEqual(self.events { XCTAssertEqual(app.runModal(for: alert), -1001) }, [])
            XCTAssertTrue(app.isActive && app.keyWindow === main)
            XCTAssertTrue(main.isEnabled && !locked.isEnabled)
            XCTAssertEqual(desktop.calls, ["show alert", "front alert", "front main"])
            XCTAssertEqual(app.runModal(for: alert), -1)
        }
        app.run()
    }

    func testAnAnswerInTheBackgroundDoesNotTakeTheFocus() {
        let main = Window("main"), alert = Window("alert"), desktop = Desktop([main, alert]), app = application(desktop)
        desktop.loop = {
            desktop.focus(main)
            desktop.events = [{
                desktop.focus(nil)
                app.stopModal(code: 0)
            }]
            XCTAssertEqual(app.runModal(for: alert), 0)
            XCTAssertEqual(desktop.calls, ["show alert", "front alert"])
            main.isMinimized = true
            desktop.events = [{ app.stopModal(code: 1) }]
            XCTAssertEqual(app.runModal(for: alert), 1)
            XCTAssertEqual(desktop.calls.suffix(2), ["show alert", "front alert"])
        }
        app.run()
    }

    func testNestedModalWindowsKeepTheirOwnResults() {
        let main = Window("main"), outer = Window("outer"), inner = Window("inner")
        let desktop = Desktop([main, outer, inner]), app = application(desktop)
        desktop.loop = {
            desktop.events = [{
                XCTAssertFalse(inner.isEnabled)
                desktop.events.insert({
                    XCTAssertTrue(inner.isEnabled && !outer.isEnabled && !main.isEnabled)
                    desktop.focus(nil)
                    app.activate(ignoringOtherApps: true)
                    XCTAssertTrue(app.keyWindow === inner)
                    app.stopModal(code: nil)
                    app.stopModal(code: 7)
                }, at: 0)
                XCTAssertEqual(app.runModal(for: inner), -1000)
                XCTAssertTrue(outer.isEnabled && !inner.isEnabled && !main.isEnabled)
            }, {
                app.stopModal(code: 0)
                app.abortModal()
            }]
            XCTAssertEqual(app.runModal(for: outer), 0)
            XCTAssertTrue(main.isEnabled && outer.isEnabled && inner.isEnabled)
            app.stopModal(code: 5)
            desktop.events = [{ app.abortModal() }]
            XCTAssertEqual(app.runModal(for: inner), -1001)
        }
        app.run()
    }

    func testAStartupAlertWorksBeforeTheLoopRuns() {
        let alert = Window("alert", isShown: false), desktop = Desktop([alert]), app = application(desktop)
        desktop.events = [{ app.stopModal(code: 1) }]
        XCTAssertEqual(app.runModal(for: alert), 1)
        XCTAssertEqual(desktop.calls, ["show alert", "front alert"])
        XCTAssertEqual(log, [])
        app.run()
        XCTAssertEqual(log, [.didFinishLaunching, .didChangeOcclusionState, .didBecomeActive, .willTerminate])
    }

    func testAQuitMessageInsideAModalWindowReachesTheMainLoop() {
        let main = Window("main"), alert = Window("alert"), desktop = Desktop([main, alert]), app = application(desktop)
        desktop.loop = {
            desktop.focus(main)
            XCTAssertEqual(self.events { XCTAssertEqual(app.runModal(for: alert), -1001) }, [.willTerminate])
            XCTAssertEqual(desktop.quits, 1)
            XCTAssertTrue(main.isEnabled)
            XCTAssertEqual(app.runModal(for: alert), -1)
        }
        app.run()
        XCTAssertEqual(log, [.willTerminate])
        XCTAssertFalse(app.isRunning)
    }

    func testTheApplicationSavesItsStateBeforeTheSessionEnds() {
        let desktop = Desktop([Window("main")]), app = application(desktop)
        desktop.loop = {
            XCTAssertEqual(self.events { desktop.send(.sessionEnded) }, [.willTerminate])
            app.terminate()
            desktop.isInForeground = true
            XCTAssertEqual(self.events { desktop.send(.stateChanged) }, [])
        }
        app.run()
        app.run()
        XCTAssertEqual(desktop.quits, 1)
        XCTAssertEqual(log, [])
    }

    func testAttentionStopsWhenTheApplicationComesForward() {
        let main = Window("main", isMinimized: true), chat = Window("chat"), desktop = Desktop([main, chat]), app = application(desktop)
        XCTAssertNotEqual(app.requestUserAttention(.critical), 0)
        XCTAssertEqual(desktop.flashes, [.untilForeground])
        desktop.focus(chat)
        XCTAssertEqual(desktop.flashes, [.untilForeground, .stop])
        XCTAssertEqual(app.requestUserAttention(.informational), 0)
        desktop.focus(nil)
        XCTAssertNotEqual(app.requestUserAttention(.informational), 0)
        XCTAssertEqual(desktop.flashes, [.untilForeground, .stop, .brief])
        app.hide()
        XCTAssertEqual(app.requestUserAttention(.critical), 0)
        XCTAssertEqual(desktop.flashes.count, 3)
        XCTAssertEqual(WindowsTaskbarFlash.untilForeground.flags, 14)
    }

    func testTheBadgeReturnsWithTheTaskbarButton() {
        let desktop = Desktop([Window("main")]), app = application(desktop)
        desktop.send(.taskbarButtonCreated)
        app.dockBadgeLabel = "5"
        app.dockBadgeLabel = "5"
        XCTAssertEqual(desktop.badges, ["5"])
        desktop.send(.taskbarButtonCreated)
        XCTAssertEqual(desktop.badges, ["5", "5"])
        app.dockBadgeLabel = nil
        desktop.send(.taskbarButtonCreated)
        XCTAssertEqual(desktop.badges, ["5", "5", nil])
        XCTAssertNil(app.dockBadgeLabel)
    }

    func testChangesOfTheDesktopReachTheApplication() {
        let main = Window("main"), desktop = Desktop([main]), app = application(desktop)
        desktop.loop = {
            XCTAssertEqual(self.events { desktop.send(.stateChanged) }, [])
            main.isCovered = true
            XCTAssertEqual(self.events { desktop.send(.stateChanged) }, [.didChangeOcclusionState])
            self.displays.width = 2560
            XCTAssertEqual(self.events { self.displays.changed() }, [.didChangeScreenParameters])
            var changes = 0
            let observation = app.observeAppearance { changes += 1 }
            self.settings.snapshot.appsUseLightTheme = 0
            self.settings.changed()
            observation.cancel()
            XCTAssertEqual(app.effectiveAppearance, .dark)
            XCTAssertEqual(changes, 1)
        }
        app.run()
        XCTAssertTrue(app.hasWindow(named: "main"))
        XCTAssertFalse(app.hasWindow(named: "chat"))
        XCTAssertEqual((app as PlatformApplication).openWindows.count, 1)
        XCTAssertFalse(app.sendAction(named: "paste:", from: nil))
        app.setActivationPolicy(.accessory)
        XCTAssertEqual(desktop.policy, .accessory)
    }
}
