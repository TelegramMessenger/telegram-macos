#if !os(macOS)
import Foundation
import LoomNavigation
@_spi(LoomDesktop) import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class PortableAuxiliaryWindowTests: XCTestCase {
    private let frame = CGRect(x: 30, y: 40, width: 320, height: 180), previous = Platform.current, presenter = TestWindowPresenter()

    override func setUp() { PortableHosts.installBridge(); LoomPresentedWindow.presenter = presenter }
    override func tearDown() { LoomPresentedWindow.presenter = nil; Platform.install(previous) }

    private func make(_ kind: PlatformAuxiliaryWindowKind) throws -> PortableAuxiliaryWindow {
        try XCTUnwrap(Platform.current.application.makeAuxiliaryWindow(kind, contentRect: frame, title: "Title") as? PortableAuxiliaryWindow)
    }

    func testEveryKindStartsHiddenInItsFrameAndAnEffectStaysInTheWindowOfTheApp() throws {
        for kind in [PlatformAuxiliaryWindowKind.panel, .dialog, .window, .media] {
            let window = try make(kind)
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(window.title, "Title")
            XCTAssertFalse(window.isVisible || window.isKeyWindow)
            XCTAssertTrue(window.canBecomeKey)
            XCTAssertEqual([window.isBorderless, window.isFloating, window.root.backgroundColor == .black], Array(repeating: kind == .media, count: 3))
        }
        XCTAssertNil(Platform.current.application.makeAuxiliaryWindow(.effect, contentRect: frame, title: "Title"))
        LoomPresentedWindow.presenter = nil
        XCTAssertNil(Platform.current.application.makeAuxiliaryWindow(.media, contentRect: frame, title: "Title"), "a film would play in a window that nobody shows")
    }

    func testContentFillsTheWindowAndLeavesIt() throws {
        let window = try make(.panel), first = LoomHostView(frame: .zero), second = LoomHostView(frame: .zero)
        window.content = first
        window.content = second
        XCTAssertNil(first.superview)
        XCTAssertTrue(window.content === second && second.hostWindow === window)
        window.setFrame(CGRect(x: 1, y: 2, width: 400, height: 300))
        XCTAssertEqual(second.frame, CGRect(x: 0, y: 0, width: 400, height: 300))
        window.content = nil
        XCTAssertNil(second.superview)
    }

    func testClosingAsksTheOwnerOfAPanelAndHidesAFilm() throws {
        for kind in [PlatformAuxiliaryWindowKind.panel, .media] {
            let window = try make(kind)
            var closes = 0
            window.onClose = { closes += 1 }
            window.show(makingKey: false)
            window.close()
            XCTAssertEqual(window.isVisible, kind == .panel)
            XCTAssertEqual(closes, 1)
            window.onClose = nil
            window.close()
            XCTAssertFalse(window.isVisible)
        }
    }

    func testAWindowThatTheSystemTakesAwayTellsItsOwnerOnce() throws {
        for kind in [PlatformAuxiliaryWindowKind.panel, .dialog, .media] {
            let window = try make(kind)
            var closes = 0
            window.onClose = { [weak window] in
                closes += 1
                window?.onClose = nil
                window?.hide()
                window?.close()
            }
            window.show(makingKey: true)
            window.closedBySystem()
            XCTAssertEqual(closes, 1, "\(kind)")
            XCTAssertFalse(window.isVisible)
        }
    }

    func testEscapeReachesTheOwnerOfADialogOnly() throws {
        for kind in [PlatformAuxiliaryWindowKind.dialog, .media] {
            let window = try make(kind)
            var escapes = 0
            window.onEscape = { escapes += 1 }
            window.show(makingKey: true)
            window.sendEvent(event(.keyDown, key: 53, in: window))
            XCTAssertEqual(escapes, kind == .dialog ? 1 : 0)
        }
    }

    func testTheSystemCarriesTheWindowAndHoldsItsLimits() throws {
        let window = try make(.media), sizes = [CGSize(width: 160, height: 90), CGSize(width: 640, height: 360), CGSize(width: 16, height: 9)]
        window.drag(with: event(.mouseDown, in: window))
        XCTAssertTrue(presenter.carried.first === window)
        (window.minimumContentSize, window.maximumContentSize, window.aspectRatio) = (sizes[0], sizes[1], sizes[2])
        XCTAssertEqual([window.limits.minimum, window.limits.maximum, window.limits.aspectRatio], sizes)
        XCTAssertEqual([window.minimumContentSize, window.maximumContentSize, window.aspectRatio], sizes)
    }

    func testEveryWindowKnowsWhichOfTwoMonitorsItIsOn() {
        let areas = [CGRect(x: 0, y: 0, width: 1920, height: 1040), CGRect(x: 1920, y: 0, width: 1280, height: 680)], window = PortableWindow(size: frame.size)
        let screens = [CGRect(x: 0, y: 40, width: 1920, height: 1040), CGRect(x: 1920, y: 400, width: 1280, height: 680)].map { PlatformScreen(displayID: nil, frame: CGRect(x: $0.minX, y: $0.minY - 40, width: $0.width, height: $0.height + 40), visibleFrame: $0, backingScaleFactor: 1) }
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        for (corner, area) in [(CGPoint(x: 30, y: 40), areas[0]), (CGPoint(x: 2000, y: 40), areas[1]), (CGPoint(x: 9000, y: 40), areas[0])] {
            window.origin = corner
            XCTAssertEqual(window.visibleScreenFrame, area)
        }
    }

    func testAFilmThatShrinksAwayKeepsItsFrame() throws {
        let window = try make(.media), next = CGRect(x: 1, y: 2, width: 200, height: 100)
        window.glide(to: CGRect(x: 190, y: 130, width: 0, height: 0))
        XCTAssertEqual(window.frame, frame)
        window.glide(to: next)
        XCTAssertEqual(window.frame, next)
    }
}
#endif
