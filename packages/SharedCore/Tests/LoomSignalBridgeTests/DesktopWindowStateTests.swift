#if !os(macOS)
import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest

final class DesktopWindowStateTests: XCTestCase {
    private final class Host: DesktopApplicationHost {
        private final class Native {}
        let windows: [AnyObject] = [Native()]
        var state = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true)
        var badge: String?
        var icon: PlatformApplicationIcon?
        let isRightToLeft = false, effectiveAppearance = PlatformAppearance.light, deviceModelName = ""
        let accentColor: PlatformDeviceRGBA? = nil
        func quit() {}
        func dispatchModalEvent(for window: AnyObject) -> Bool { false }
        func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
        func hide() {}
        func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
        func makeStatusItem() -> PlatformStatusItem? { nil }
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func windowState(_ window: AnyObject) -> PlatformWindowState { window === windows[0] ? state : PlatformWindowState() }
        func windowHit(at point: CGPoint) -> PlatformWindowHit? { nil }
        func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
        func relaunchAfterExit() throws {}
        func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor { PlatformColor(red: 0, green: 0, blue: 0) }
    }

    private final class Application: DesktopApplication, PlatformApplication {
        var loop: () -> Void = {}
        override func runLoop() { loop() }
        func activate(ignoringOtherApps: Bool) {}
        func activateCooperatively() {}
        func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { 0 }
        func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
    }

    private final class Services: PlatformServicing {
        let base: PlatformServicing
        let application: PlatformApplication
        init(_ base: PlatformServicing, _ application: PlatformApplication) { (self.base, self.application) = (base, application) }
        var workspace: PlatformWorkspace { base.workspace }
        var accessibility: PlatformAccessibility { base.accessibility }
        var pasteboard: PlatformPasteboard { base.pasteboard }
        var screens: PlatformScreens { base.screens }
        var cursor: PlatformCursor { base.cursor }
        var haptics: PlatformHaptics { base.haptics }
        var sounds: PlatformSounds { base.sounds }
        var notifications: PlatformNotifications { base.notifications }
        var filePanels: PlatformFilePanels { base.filePanels }
        var sharing: PlatformSharing { base.sharing }
        var mediaControls: PlatformMediaControls { base.mediaControls }
        var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
        var location: PlatformLocation { base.location }
        var userVerification: PlatformUserVerification { base.userVerification }
        var input: PlatformInput { base.input }
        var glass: PlatformGlassFactory { base.glass }
        var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
        var compositor: PlatformCompositor { base.compositor }
        func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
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
            XCTAssertFalse(app.windowState(overlay).isVisible)
            overlay.attach()
            XCTAssertTrue(app.windowState(overlay).isVisible)
            XCTAssertTrue(app.openWindows.first === overlay && app.keyWindow === main)
            overlay.detach()
            XCTAssertFalse(app.windowState(overlay).isVisible)
            XCTAssertEqual(self.log, [])
        }
    }
}
#endif
