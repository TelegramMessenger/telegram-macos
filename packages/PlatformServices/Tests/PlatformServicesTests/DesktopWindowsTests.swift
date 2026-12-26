import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopWindowsTests: XCTestCase {
    private final class Window: PlatformTrackedWindow {
        private static var numbers = 0
        let name: String
        let windowNumber: Int
        var frame: CGRect
        var isVisible = false
        var isKeyWindow = false
        var canBecomeKey = true
        var ignoresMouseEvents = false
        var staysOnTop = false
        var backingScaleFactor: CGFloat = 1
        weak var app: Application?

        init(_ name: String, _ app: Application, _ frame: CGRect = NSMakeRect(0, 0, 100, 100)) {
            Self.numbers += 1
            (self.name, windowNumber, self.app, self.frame) = (name, Self.numbers, app, frame)
        }

        func show(focused: Bool = true) {
            isVisible = true
            app?.track(self, .raised)
            guard focused else { return }
            isKeyWindow = true
            app?.track(self, .raised)
        }

        func hide() {
            (isKeyWindow, isVisible) = (false, false)
            app?.track(self, .changed)
        }

        func close() {
            app?.track(self, .closing)
            hide()
        }

        var isExposed: Bool { isVisible }
        let visibleScreenFrame: CGRect? = nil, contentHost: PlatformHost? = nil, pointerLocation = CGPoint()
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.origin.x, dy: frame.origin.y) }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.origin.x, dy: -frame.origin.y) }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class Native {}

    private final class Host: StandInApplicationHost, DesktopApplicationHost {
        var badge: String?
        let native = Native()
        var state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)
        var nativeHandler: ((PlatformWindowEvent) -> Void)?
        init() {
            super.init()
            windows = [native]
        }
        override func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func windowState(_ window: AnyObject) -> PlatformWindowState { window === native ? state : PlatformWindowState() }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
            if window === native { nativeHandler = handler }
            return PlatformBlockObservation {}
        }
    }

    private final class Application: DesktopApplication, PlatformApplication {
        var loop: () -> Void = {}
        override func runLoop() { loop() }
        func activate(ignoringOtherApps: Bool) {}
        func activateCooperatively() {}
        func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { 0 }
        func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
    }

    private let host = Host()
    private lazy var app = Application(host: host, center: NotificationCenter(), eventPrefix: "Test")

    private func running(_ body: () -> Void) {
        withoutActuallyEscaping(body) { body in
            app.loop = { [app] in
                app.update(active: true, hidden: false)
                body()
            }
            app.run()
            app.loop = {}
        }
    }

    private func names(_ windows: [AnyObject]) -> [String] { windows.compactMap { ($0 as? Window)?.name } }

    func testAWindowOfTheAppFollowsTheNativeWindowAndTheActivation() {
        let window = Window("main", app)
        var events: [PlatformWindowEvent] = []
        let observation = app.observeWindow(window, PlatformWindowEvent.allCases) { events.append($0) }
        defer { observation.cancel() }
        XCTAssertEqual(app.windowState(window), PlatformWindowState(canBecomeMain: true))
        running {
            window.show()
            XCTAssertEqual(app.windowState(window), PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true, canBecomeMain: true))
            XCTAssertTrue(app.keyWindow === window)
            XCTAssertEqual(events, [.occlusion, .focus])

            events = []
            app.update(active: false, hidden: false)
            XCTAssertEqual(events, [.focus])
            XCTAssertNil(app.keyWindow)
            XCTAssertTrue(app.windowState(window).isVisible)

            events = []
            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            app.occlusionChanged()
            XCTAssertEqual(events, [.minimization, .occlusion])
            XCTAssertEqual(app.windowState(window), PlatformWindowState(isMinimized: true, isOrderedIn: true, canBecomeMain: true))

            events = []
            host.state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)
            app.update(active: true, hidden: false)
            window.backingScaleFactor = 2
            app.screenParametersChanged()
            app.screenParametersChanged()
            XCTAssertEqual(events, [.focus, .minimization, .occlusion, .scale])

            events = []
            app.update(active: false, hidden: true)
            XCTAssertEqual(events, [.focus, .occlusion])
            XCTAssertFalse(app.windowState(window).isVisible)
        }
        XCTAssertFalse(app.windowState(window).isKey)
    }

    func testOnlyTheFrontWindowWithTheFocusIsKey() {
        let main = Window("main", app), panel = Window("panel", app), chat = Window("chat", app)
        panel.canBecomeKey = false
        var log: [String] = []
        let observations = [main, panel, chat].map { window in app.observeWindow(window, [.focus, .close]) { log.append("\(window.name) \($0)") } }
        defer { observations.forEach { $0.cancel() } }
        running {
            main.show()
            chat.show()
            panel.show(focused: false)
            XCTAssertEqual(log, ["main focus", "chat focus", "main focus"])
            XCTAssertTrue(app.keyWindow === chat)
            XCTAssertFalse(app.windowState(main).isKey)
            log = []
            panel.hide()
            panel.show(focused: false)
            XCTAssertEqual(log, [])
            main.show()
            XCTAssertEqual(names(app.windows), ["panel", "main", "chat"])
            XCTAssertEqual(log, ["main focus", "chat focus"])
            chat.show()
            log = []
            chat.close()
            XCTAssertEqual(log, ["chat close", "chat focus", "main focus"])
            XCTAssertTrue(app.keyWindow === main)
            main.hide()
            XCTAssertNil(app.keyWindow)
            log = []
            chat.show()
            chat.close()
            XCTAssertEqual(log, ["chat focus", "chat close", "chat focus"])
        }
    }

    func testSeveralWindowsDoNotShareTheStateOfOneSystemWindow() {
        let main = Window("main", app), chat = Window("chat", app), hint = Window("hint", app)
        hint.canBecomeKey = false
        running {
            main.show()
            hint.show(focused: false)
            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            app.occlusionChanged()
            for window in [main, hint] { XCTAssertTrue(app.windowState(window).isMinimized && !app.windowState(window).isVisible) }
            chat.show()
            for window in [main, chat] { XCTAssertTrue(app.windowState(window).isVisible && !app.windowState(window).isMinimized) }
            XCTAssertTrue(app.windowState(chat).isKey)
            chat.hide()
            XCTAssertTrue(app.windowState(main).isMinimized)
            host.windows = []
            XCTAssertTrue(app.windowState(main).isVisible && !app.windowState(main).isMinimized)
        }
        XCTAssertFalse(app.windowState(main).isVisible)
    }

    func testAPointFindsTheWindowInFront() {
        let main = Window("main", app, NSMakeRect(10, 20, 200, 200)), chat = Window("chat", app, NSMakeRect(100, 100, 200, 200)), hint = Window("hint", app, NSMakeRect(0, 0, 400, 400))
        (hint.ignoresMouseEvents, hint.canBecomeKey) = (true, false)
        running {
            main.show()
            chat.show()
            hint.show(focused: false)
            let both = CGPoint(x: 150, y: 150)
            XCTAssertTrue(app.windowHit(at: both)?.window === chat)
            XCTAssertEqual(app.windowHit(at: both)?.point, CGPoint(x: 50, y: 50))
            XCTAssertEqual(app.windowNumber(at: both, below: 0), chat.windowNumber)
            XCTAssertEqual(app.windowNumber(at: both, below: chat.windowNumber), main.windowNumber)
            XCTAssertEqual(app.windowNumber(at: both, below: main.windowNumber), 0)
            XCTAssertTrue(app.receiver(at: both, below: chat) === main)
            XCTAssertNil(app.windowHit(at: CGPoint(x: 350, y: 350)))
            main.show()
            XCTAssertTrue(app.windowHit(at: both)?.window === main)
            main.hide()
            XCTAssertTrue(app.windowHit(at: both)?.window === chat)
            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            XCTAssertNil(app.windowHit(at: both))
        }
    }

    func testAWindowThatStaysOnTopIsInFrontOfTheOneWithTheFocus() {
        let main = Window("main", app), film = Window("film", app), menu = Window("menu", app)
        (film.staysOnTop, menu.canBecomeKey) = (true, false)
        running {
            film.show()
            main.show()
            XCTAssertEqual(names(app.windows), ["film", "main"])
            menu.show(focused: false)
            main.show()
            XCTAssertEqual(names(app.windows), ["menu", "film", "main"])
        }
    }

    func testAFilmStaysInSightWhenTheOnlyWindowIsMinimized() {
        let main = Window("main", app), film = Window("film", app), middle = CGPoint(x: 50, y: 50)
        film.staysOnTop = true
        running {
            main.show()
            film.show(focused: false)
            XCTAssertTrue(app.windowHit(at: middle)?.window === film)
            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            app.occlusionChanged()
            XCTAssertTrue(app.windowState(main).isMinimized && !app.windowState(main).isVisible)
            XCTAssertTrue(app.windowState(film).isVisible && !app.windowState(film).isMinimized)
            film.hide()
            XCTAssertNil(app.windowHit(at: middle))
        }
    }

    func testTheListNamesTheWindowsFromFrontToBackAndForgetsReleasedOnes() {
        XCTAssertTrue(app.windows.first === host.native)
        let main = Window("main", app)
        running {
            main.show()
            autoreleasepool {
                let reactions = Window("reactions", app)
                reactions.show(focused: false)
                XCTAssertEqual(names(app.windows), ["reactions", "main"])
                XCTAssertEqual(names(app.windows(above: main).map { $0 as AnyObject }), ["reactions"])
                XCTAssertEqual(app.windows(above: reactions).count, 0)
                XCTAssertTrue(app.window(number: reactions.windowNumber) === reactions)
                reactions.hide()
            }
            XCTAssertEqual(names(app.windows), ["main"])
        }
    }

    func testAHandlerThatHidesTheWindowSeesEachChangeOnce() {
        let window = Window("main", app)
        var states: [PlatformWindowState] = [], delivering = false
        let observation = app.observeWindow(window, [.focus, .occlusion]) { [app, unowned window] event in
            XCTAssertFalse(delivering)
            delivering = true
            states.append(app.windowState(window))
            if event == .focus, window.isKeyWindow { window.hide() }
            delivering = false
        }
        defer { observation.cancel() }
        running {
            window.show()
            XCTAssertEqual(states.map(\.isVisible), [true, true, false, false])
            XCTAssertEqual(app.windowState(window), PlatformWindowState(canBecomeMain: true))
        }
    }

    func testNativeAndUnknownWindowsStayWithTheHost() {
        let window = Window("main", app)
        var events: [PlatformWindowEvent] = []
        let observation = app.observeWindow(host.native, [.close]) { events.append($0) }
        defer { observation.cancel() }
        host.nativeHandler?(.close)
        XCTAssertEqual(events, [.close])
        XCTAssertEqual(app.windowState(host.native), host.state)
        XCTAssertEqual(app.windowState(Native()), PlatformWindowState())
        host.windows = [window]
        XCTAssertEqual(app.windowState(window), PlatformWindowState())
    }
}
