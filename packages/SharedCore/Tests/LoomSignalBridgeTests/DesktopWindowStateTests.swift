#if !os(macOS)
import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopWindowStateTests: XCTestCase {
    private final class Host: StandInApplicationHost, DesktopApplicationHost {
        private final class Native {}
        var badge: String?
        var state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)

        init() {
            super.init()
            windows = [Native()]
        }

        func windowState(_ window: AnyObject) -> PlatformWindowState { window === windows[0] ? state : PlatformWindowState() }
        override func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class Application: DesktopApplication, PlatformApplication {
        var loop: () -> Void = {}
        override func runLoop() { loop() }
        func activate(ignoringOtherApps: Bool) {}
        func activateCooperatively() {}
        func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { 0 }
        func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
    }

    private final class Services: StandInServices, PlatformServicing {
        private let running: PlatformApplication
        override var application: PlatformApplication { running }

        init(_ base: PlatformServicing, _ application: PlatformApplication) {
            running = application
            super.init(base)
        }
    }

    private final class Presenter: LoomWindowPresenter {
        private var shown: [LoomPresentedWindow] = []
        func present(_ window: LoomPresentedWindow) {
            if window.canBecomeKey { for other in shown where other !== window { other.isKeyWindow = false } }
            if !shown.contains(where: { $0 === window }) { shown.append(window) }
        }

        func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

    private let host = Host()
    private lazy var app = Application(host: host, center: NotificationCenter(), eventPrefix: "Test")
    private var log: [PlatformWindowEvent] = []

    private func running(_ body: @escaping (PortableWindow, PlatformWindowWatch) -> Void) {
        let previous = Platform.current, presenter = Presenter()
        Platform.install(Services(Platform.headless(), app))
        LoomPresentedWindow.presenter = presenter
        defer {
            LoomPresentedWindow.presenter = nil
            Platform.install(previous)
        }
        app.loop = { [unowned self] in
            app.update(active: true, hidden: false)
            let main = PortableWindow(size: CGSize(width: 400, height: 300)), watch = PlatformWindowWatch(PlatformWindowEvent.allCases) { self.log.append($0) }
            main.makeKeyAndOrderFront(nil)
            watch.watch(main)
            body(main, watch)
        }
        app.run()
        app.loop = {}
    }

    func testAnotherWindowTakesTheFocusAndClosingIsReported() {
        running { [app, host] main, watch in
            XCTAssertEqual(watch.state, PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true, canBecomeMain: true))
            let chat = PortableWindow(size: CGSize(width: 200, height: 100))
            chat.setFrame(CGRect(x: 50, y: 50, width: 200, height: 100), display: true)
            chat.makeKeyAndOrderFront(nil)
            XCTAssertTrue(app.keyWindow === chat)
            XCTAssertTrue(app.windowHit(at: CGPoint(x: 60, y: 60))?.window === chat)
            XCTAssertEqual(self.log, [.focus])

            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            app.occlusionChanged()
            XCTAssertTrue(app.windowState(chat).isVisible && watch.state.isVisible)
            host.state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)

            chat.close()
            XCTAssertFalse(app.windowState(chat).isVisible)
            main.isKeyWindow = true
            XCTAssertTrue(app.keyWindow === main)
            XCTAssertEqual(self.log, [.focus, .focus])

            main.close()
            XCTAssertEqual(self.log, [.focus, .focus, .close, .focus, .occlusion])
            XCTAssertFalse(watch.state.isVisible)
            XCTAssertNil(app.keyWindow)
        }
    }

    func testAChildStaysInFrontOfItsWindowAndFollowsIt() {
        running { [app, host] main, watch in
            let child = main.makeOverlay(nil, size: CGSize(width: 100, height: 50)), point = CGPoint(x: 10, y: 10)
            XCTAssertFalse(app.windowState(child).isVisible)
            main.attach(child)
            XCTAssertEqual(app.windowState(child), PlatformWindowState(isVisible: true, isOrderedIn: true))
            XCTAssertTrue(app.keyWindow === main)
            main.isKeyWindow = false
            main.isKeyWindow = true
            XCTAssertTrue(app.windowHit(at: point)?.window === child)
            XCTAssertEqual(self.log, [.focus, .focus])

            host.state = PlatformWindowState(isMinimized: true, isOrderedIn: true)
            app.occlusionChanged()
            XCTAssertTrue(app.windowState(child).isMinimized && watch.state.isMinimized)
            XCTAssertEqual(self.log, [.focus, .focus, .minimization, .occlusion])

            main.close()
            XCTAssertEqual(app.windowState(child), PlatformWindowState())
        }
    }

    func testAnOverlayWindowLeavesTheFocusToItsWindow() {
        running { [app] main, _ in
            let overlay = Hosts.current.overlayWindow(over: main, margin: 10)!
            XCTAssertFalse(overlay.isAttached)
            overlay.attach()
            XCTAssertTrue(overlay.isAttached && !app.windowState(overlay).isVisible)
            XCTAssertTrue(app.openWindows.first === main && app.keyWindow === main)
            overlay.detach()
            XCTAssertFalse(overlay.isAttached)
            XCTAssertEqual(self.log, [])
        }
    }
}
#endif
