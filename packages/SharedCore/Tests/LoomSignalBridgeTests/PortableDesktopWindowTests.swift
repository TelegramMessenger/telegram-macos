#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class PortableDesktopWindowTests: XCTestCase {
    private final class KeyPress: LoomInputEvent {
        let eventKind = LoomEventKind.keyDown
        let eventWindow: LoomHostWindow?
        let keyCode: UInt16
        let locationInWindow = CGPoint.zero
        let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
        let rawScrollDelta = (x: 0.0, y: 0.0, count: 0)
        let timestamp: TimeInterval = 0
        let eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, magnification: CGFloat = 0
        let hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false, isARepeat = false
        let rotation: Float = 0
        let characters: String? = nil, charactersIgnoringModifiers: String? = nil

        init(_ key: UInt16, in window: LoomViewWindow) { (keyCode, eventWindow) = (key, window) }
    }

    private final class Presenter: LoomWindowPresenter {
        var presented: [LoomPresentedWindow] = []
        func present(_ window: LoomPresentedWindow) { presented.append(window) }
        func withdraw(_ window: LoomPresentedWindow) {}
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

    private let second = PlatformScreen(displayID: 2, frame: CGRect(x: 1920, y: 100, width: 1280, height: 720), visibleFrame: CGRect(x: 1920, y: 100, width: 1280, height: 680), backingScaleFactor: 1)

    private let letter: UInt16 = 8, space: UInt16 = 49, escape: UInt16 = 53, right: UInt16 = 124

    private func press(_ key: UInt16, in window: DesktopWindow) { window.deliver(KeyPress(key, in: window as! LoomViewWindow)) }

    func testAGalleryWindowHasItsSizeAndTitleAndWaitsToBeShown() {
        let window = Hosts.current.galleryWindow(CGRect(x: 0, y: 0, width: 1280, height: 720), title: "Gallery", on: second)
        XCTAssertEqual(window.frame, second.frame)
        XCTAssertEqual((window as? LoomViewWindow)?.title, "Gallery")
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        var shown: [Bool] = []
        let watching = window.exposure.start(next: { shown.append($0) })
        defer { watching.dispose() }
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.isVisible && window.isKeyWindow)
        window.orderOut(nil)
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        XCTAssertEqual(shown, [false, true, false])
    }

    func testAWindowStopsBeingKeyWhenTheProgramLosesTheFocusAndIsKeyAgainWhenItComesBack() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        window.makeKeyAndOrderFront(nil)
        var keys: [Bool] = []
        let watching = window.keyWindowUpdater.start(next: { keys.append($0) })
        defer { watching.dispose() }
        let application = Platform.current.application
        NotificationCenter.default.post(name: application.notification(.didResignActive), object: nil)
        XCTAssertFalse(window.isKeyWindow)
        NotificationCenter.default.post(name: application.notification(.didBecomeActive), object: nil)
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertEqual(keys, [true, false, true])
    }

    func testAWindowThatWasNotKeyStaysSoWhenTheProgramComesBack() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        window.orderOut(nil)
        XCTAssertFalse(window.isKeyWindow)
        let application = Platform.current.application
        NotificationCenter.default.post(name: application.notification(.didResignActive), object: nil)
        NotificationCenter.default.post(name: application.notification(.didBecomeActive), object: nil)
        XCTAssertFalse(window.isKeyWindow)
    }

    func testAGalleryWindowWithoutAScreenKeepsItsFrame() {
        let frame = CGRect(x: 10, y: 20, width: 300, height: 200)
        XCTAssertEqual(Hosts.current.galleryWindow(frame, title: "", on: nil).frame, frame)
    }

    func testAChildHidesReturnsAndClosesWithItsWindow() {
        let window: DesktopWindow = PortableWindow(size: CGSize(width: 400, height: 300)), content = LoomHostView(frame: .zero)
        let child = window.makeOverlay(content, size: CGSize(width: 100, height: 50))
        XCTAssertEqual(content.frame, CGRect(x: 0, y: 0, width: 100, height: 50))
        XCTAssertFalse(child.isVisible)
        var closed = 0
        (child as? PortableWindow)?.closeInterceptor = { closed += 1; return false }
        window.attach(child)
        XCTAssertTrue(child.isVisible)
        XCTAssertFalse(child.isKeyWindow || (child as? PortableWindow)?.canBecomeKey == true)
        window.orderOut(nil)
        XCTAssertFalse(child.isVisible)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(child.isVisible)
        XCTAssertEqual(closed, 0)
        (window as? PortableWindow)?.close()
        XCTAssertFalse(child.isVisible)
        XCTAssertEqual(closed, 1)
    }

    func testAChildClosesOnceWhenTheSystemClosesItsWindow() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        let child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        var closed = 0
        (child as? PortableWindow)?.closeInterceptor = { closed += 1; return false }
        window.attach(child)
        window.willClose()
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(child.isVisible)
    }

    func testAWindowThatRefusesToCloseKeepsItsChild() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        let child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        window.attach(child)
        window.closeInterceptor = { true }
        window.close()
        XCTAssertTrue(window.isVisible && child.isVisible)
    }

    func testAttachingAChildAgainDoesNotAddASecondOne() {
        let presenter = Presenter(), window = PortableWindow(size: CGSize(width: 400, height: 300))
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = nil }
        let child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        window.attach(child)
        window.attach(child)
        XCTAssertEqual(presenter.presented.count, 1)
        window.detach(child)
        window.orderOut(nil)
        XCTAssertTrue(child.isVisible)
    }

    func testABrowserReportsTheSizeOfItsPage() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300)), content = LoomHostView(frame: .zero)
        let browser = window.makeBrowser(CGRect(x: 5, y: 6, width: 200, height: 100))
        XCTAssertEqual(browser.frame, CGRect(x: 5, y: 6, width: 200, height: 100))
        XCTAssertFalse(browser.isVisible)
        var sizes: [CGSize] = []
        browser.host(content) { sizes.append($0) }
        browser.setFrame(CGRect(x: 5, y: 6, width: 250, height: 100), display: true, animate: false)
        XCTAssertEqual(sizes, [CGSize(width: 200, height: 100), CGSize(width: 250, height: 100)])
    }

    func testTypedTextIsTheTextOfTheFocusedField() throws {
        let window = PortableWindow(size: CGSize(width: 200, height: 100))
        let document = try LoomCompiler.compile(#"state name = "Hello"; state empty = ""; VStack { TextField(text: $name).id("full"); TextField(text: $empty).id("empty") }"#)
        let view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), trust: .app)
        window.show(view)
        view.updateNow()
        XCTAssertFalse(window.hasTypedText)
        XCTAssertTrue(view.focusField(id: "full"))
        XCTAssertTrue(window.hasTypedText)
        XCTAssertTrue(view.focusField(id: "empty"))
        XCTAssertTrue(window.isEditingText)
        XCTAssertFalse(window.hasTypedText)
    }

    func testAPlaybackWindowPassesTheKeysItDoesNotTakeToItsParent() {
        let parent = PortableWindow(size: CGSize(width: 400, height: 300))
        let window = Hosts.current.playbackWindow(CGRect(x: 0, y: 0, width: 1280, height: 720), on: second, routingKeysTo: parent)
        XCTAssertEqual(window.frame, second.frame)
        var log: [String] = []
        for (key, name) in [(escape, "escape"), (space, "space"), (letter, "letter")] {
            parent.router.setKey(key, with: self, priority: .low) { _ in log.append("parent \(name)"); return .invoked }
        }
        window.set(.Escape, nil, with: self, priority: .modal) { _ in log.append("player"); return .invoked }
        window.set(.Space, nil, with: self) { _ in log.append("refused"); return .rejected }
        press(space, in: window)
        XCTAssertEqual(log, [])
        parent.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        press(escape, in: window)
        press(space, in: window)
        press(letter, in: window)
        press(right, in: window)
        XCTAssertEqual(log, ["player", "refused", "parent space", "parent letter"])
    }

    func testAPlaybackWindowDoesNotKeepItsParent() {
        weak var left: PortableWindow?
        var window: StageWindow?
        do {
            let parent = PortableWindow(size: CGSize(width: 400, height: 300))
            left = parent
            window = Hosts.current.playbackWindow(second.frame, on: second, routingKeysTo: parent)
        }
        XCTAssertNil(left)
        window?.makeKeyAndOrderFront(nil)
        window.map { press(space, in: $0) }
    }
}
#endif
