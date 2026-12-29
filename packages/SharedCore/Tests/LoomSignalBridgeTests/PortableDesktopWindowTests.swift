#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import Strings
@testable import LoomSignalBridge
import XCTest

final class TestWindowPresenter: LoomWindowPresenter {
    var presentations = 0, carried: [LoomPresentedWindow] = []
    private var shown: [LoomPresentedWindow] = []
    var hasKeyWindow: Bool { shown.contains { $0.isVisible && $0.isKeyWindow } }
    func present(_ window: LoomPresentedWindow) {
        presentations += 1
        if window.canBecomeKey { for other in shown where other !== window { other.isKeyWindow = false } }
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
    }
    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
    func becameKey(_ window: LoomViewWindow) {
        guard let window = window as? LoomPresentedWindow, window.canBecomeKey else { return }
        for other in shown where other !== window { other.isKeyWindow = false }
        window.isKeyWindow = true
    }
    func drag(_ window: LoomPresentedWindow) { carried.append(window) }
}

final class PortableDesktopWindowTests: XCTestCase {
    private let second = PlatformScreen(displayID: 2, frame: CGRect(x: 1920, y: 100, width: 1280, height: 720), visibleFrame: CGRect(x: 1920, y: 100, width: 1280, height: 680), backingScaleFactor: 1)

    private final class Laid: LoomHostView {
        var count = 0
        override func layout() {
            super.layout()
            count += 1
        }
    }

    private let letter: UInt16 = 8, space: UInt16 = 49, escape: UInt16 = 53, right: UInt16 = 124

    private func press(_ key: UInt16, in window: DesktopWindow) { (window as? PortableWindow).map { $0.sendEvent(event(.keyDown, key: key, in: $0)) } }

    func testAGalleryWindowHasItsSizeAndTitleAndWaitsToBeShown() {
        let window = Hosts.current.galleryWindow(CGRect(x: 0, y: 0, width: 1280, height: 720), title: "Gallery", on: second)
        XCTAssertEqual(window.frame, second.frame)
        XCTAssertEqual((window as? LoomPresentedWindow).map { [$0.title, "\($0.isShownFullScreen)", "\($0.isBorderless)"] }, ["Gallery", "true", "true"])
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

    private final class Desktop: LoomWindowSystem {
        var minimized: [LoomViewWindow] = [] {
            didSet { NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: (minimized + oldValue).last) }
        }
        func isOccluded(_ window: LoomViewWindow) -> Bool? { minimized.contains(window) ? true : nil }
        func visibleScreenFrame(of window: LoomViewWindow) -> CGRect? { nil }
        func setCaptureExclusion(_ rect: CGRect?, of window: LoomViewWindow) -> Bool { false }
        func isFullScreen(_ window: LoomViewWindow) -> Bool? { nil }
        func titleChanged(of window: LoomViewWindow) {}
        func hasSheetOrMenu(_ window: LoomViewWindow) -> Bool { false }
    }

    func testTheAppIsExposedUntilItsLastWindowIsMinimized() {
        let desktop = Desktop(), windows = (0 ..< 2).map { _ in PortableWindow(size: CGSize(width: 400, height: 300)) }
        windows.forEach { $0.system = desktop }
        var exposed: [Bool] = []
        let watching = windowsExposed { windows }.start(next: { exposed.append($0) })
        defer { watching.dispose() }
        desktop.minimized = [windows[0]]
        XCTAssertEqual(windows.map(\.isExposed), [false, true])
        XCTAssertEqual(exposed, [true])
        desktop.minimized = windows
        XCTAssertEqual(exposed, [true, false])
        desktop.minimized = [windows[0]]
        windows[1].orderOut(nil)
        XCTAssertEqual(exposed, [true, false, true, false])
    }

    func testAWindowDoesNotRestoreOverAnotherWindowThatBecameKeyWhileTheProgramWasInactive() {
        let presenter = TestWindowPresenter(), main = PortableWindow(size: CGSize(width: 400, height: 300)), detached = PortableWindow(size: CGSize(width: 300, height: 200))
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = nil }
        main.makeKeyAndOrderFront(nil)
        detached.makeKeyAndOrderFront(nil)
        let application = Platform.current.application
        NotificationCenter.default.post(name: application.notification(.didResignActive), object: nil)
        presenter.becameKey(main)
        NotificationCenter.default.post(name: application.notification(.didBecomeActive), object: nil)
        XCTAssertTrue(main.isKeyWindow)
        XCTAssertFalse(detached.isKeyWindow)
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
        for screen in [nil, second] { XCTAssertEqual((Hosts.current.galleryWindow(frame, title: "", on: screen) as? PortableWindow)?.isShownFullScreen, false) }
        XCTAssertEqual(Hosts.current.galleryWindow(frame, title: "", on: nil).frame, frame)
    }

    func testAWindowTakesTheColorOfANewThemeAndShowsItInItsPicture() throws {
        let window = PortableWindow(size: CGSize(width: 40, height: 30)), color = PlatformColor(0x112233)
        window.backingScaleFactor = 2
        window.apply(appearance: .dark, background: color, titlebar: PlatformColor(0xffffff))
        XCTAssertEqual(window.root.background, color.cgColor)
        let picture = try XCTUnwrap(Hosts.current.windowImage(of: window))
        XCTAssertEqual([picture.width, picture.height], [40, 30])
        XCTAssertEqual(Array(picture.pixels.prefix(4)), [0x33, 0x22, 0x11, 0xff])
        window.drawsToFile = true
        XCTAssertNil(Hosts.current.windowImage(of: window))
    }

    func testAWindowLaysItsContentOutAfterANewTheme() {
        let window = PortableWindow(size: CGSize(width: 40, height: 30)), laid = Laid(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        window.root.addSubview(laid)
        window.layoutAfterAppearanceChange()
        laid.count = 0
        laid.needsLayout = true
        window.layoutAfterAppearanceChange()
        XCTAssertEqual(laid.count, 1)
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
        let window = PortableWindow(size: CGSize(width: 400, height: 300)), child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        var closed = 0
        (child as? PortableWindow)?.closeInterceptor = { closed += 1; return false }
        window.attach(child)
        window.willClose()
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(child.isVisible)
    }

    func testAWindowThatRefusesToCloseKeepsItsChild() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300)), child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        window.attach(child)
        window.closeInterceptor = { true }
        window.close()
        XCTAssertTrue(window.isVisible && child.isVisible)
    }

    func testAttachingAChildAgainDoesNotAddASecondOne() {
        let presenter = TestWindowPresenter(), window = PortableWindow(size: CGSize(width: 400, height: 300))
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = nil }
        let child = window.makeOverlay(nil, size: CGSize(width: 100, height: 50))
        window.attach(child)
        window.attach(child)
        XCTAssertEqual(presenter.presentations, 1)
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

    private final class PlainLines: PlatformTextEditorHost {}

    private func focusedEditor(in window: PortableWindow) -> PortableTextEditor {
        let editor = PortableTextEditor(size: CGSize(width: 200, height: 60), attributes: [:], rules: PlainLines())
        window.root.addSubview(editor.view)
        XCTAssertFalse(window.isEditingText || window.hasTextResponder || window.hasEditableTextResponder)
        XCTAssertTrue(window.makeFirstResponder(editor.view))
        return editor
    }

    @discardableResult
    private func press(_ key: KeyboardKey, _ characters: String, _ modifiers: DesktopKeyModifiers = [], in window: PortableWindow) -> Bool {
        let event = DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: characters,
                                      charactersIgnoringModifiers: characters, keyPress: key.rawValue, modifiers: modifiers, location: .zero)
        return event.loomEvent.map(window.send) == true
    }

    func testAFocusedTextEditorIsTheEditedTextOfItsWindow() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100))
        defer { window.close() }
        let editor = focusedEditor(in: window), unmarked = NSRange(location: NSNotFound, length: 0)
        XCTAssertTrue(window.isEditingText && window.hasTextResponder && window.hasEditableTextResponder)
        XCTAssertFalse(window.hasTypedText)
        editor.insertText("Hello", replacementRange: unmarked)
        XCTAssertTrue(window.hasTypedText)
        XCTAssertFalse(window.isComposingText)
        editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: unmarked)
        XCTAssertTrue(window.isComposingText)
        editor.unmarkText()
        XCTAssertFalse(window.isComposingText)
        editor.isEditable = false
        XCTAssertFalse(window.isEditingText || window.hasTextResponder || window.hasEditableTextResponder)
        editor.isEditable = true
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(window.isEditingText || window.hasTypedText)
    }

    func testATextEditorTakesTheChoicesMadeWhileItWasLeft() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), editor = focusedEditor(in: window)
        let quotes = "AutomaticQuoteSubstitutionEnabledTGGrowingTextView", saved = UserDefaults.settings.object(forKey: quotes)
        defer {
            UserDefaults.settings.set(saved, forKey: quotes)
            window.close()
        }
        for isOn in [true, false] {
            window.makeFirstResponder(nil)
            UserDefaults.settings.set(isOn, forKey: quotes)
            window.makeFirstResponder(editor.view)
            editor.insertText("\"", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(editor.string.last != "\"", isOn, editor.string)
            XCTAssertEqual(editor.view.documentTextInput?.performCommand("toggleContinuousSpellChecking:"), true)
            XCTAssertEqual(UserDefaults.settings.bool(forKey: quotes), isOn)
        }
    }

    func testAKeyOfTheScreenLeavesTheSpaceToAFocusedTextEditor() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100))
        defer { window.close() }
        let editor = focusedEditor(in: window)
        var plays = 0
        window.set(.Space, nil, with: self, priority: .modal) { [weak window] _ in
            if window?.hasEditableTextResponder == true { return .invokeNext }
            plays += 1
            return .invoked
        }
        XCTAssertFalse(press(.Space, " ", in: window))
        XCTAssertEqual(plays, 0)
        editor.isEditable = false
        XCTAssertTrue(press(.Space, " ", in: window))
        XCTAssertEqual(plays, 1)
    }

    func testCommandZInAFocusedTextEditorTakesBackItsTextAndNotTheHistoryOfTheWindow() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), history = UndoManager()
        defer { window.close() }
        let editor = focusedEditor(in: window)
        window.undoHistory = history
        history.registerUndo(withTarget: window) { _ in XCTFail("the history of the window was replayed") }
        editor.insertText("Hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(.Z, "z", .meta, in: window)
        XCTAssertEqual(editor.string, "")
        XCTAssertTrue(history.canUndo)
    }

    func testAFilmGrowsInTheWindowOfItsViewer() throws {
        let viewer = PortableWindow(size: CGSize(width: 400, height: 300))
        defer { viewer.close() }
        for _ in 0 ..< 2 {
            XCTAssertTrue(Hosts.current.playbackWindow(second.frame, on: second, routingKeysTo: viewer) === viewer)
            XCTAssertTrue(viewer.isShownFullScreen)
        }
    }

    func testAPlaybackWindowOpensInFullScreenAndStretchesItsFilm() throws {
        for frame in [CGRect(x: 320, y: 180, width: 640, height: 360), CGRect(origin: .zero, size: second.frame.size)] {
            let window = try XCTUnwrap(Hosts.current.playbackWindow(frame, on: second, routingKeysTo: nil) as? PortableWindow)
            XCTAssertTrue(window.isShownFullScreen && window.isBorderless)
            XCTAssertFalse(window.isVisible || window.isKeyWindow)
            let film = LoomHostView(frame: window.root.bounds)
            film.autoresizingMask = [.width, .height]
            window.contentHost?.attachSlot(film, below: nil)
            window.setFrame(second.frame, display: true, animate: true)
            XCTAssertEqual(film.frame.size, second.frame.size)
        }
    }

    func testVisibleScreenFrameUsesTheWindowsMonitorInDownwardCoordinates() {
        let primary = PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 48, width: 1920, height: 1032), backingScaleFactor: 1)
        let above = PlatformScreen(displayID: 2, frame: CGRect(x: 0, y: 1080, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 1128, width: 1920, height: 992), backingScaleFactor: 1)
        let below = PlatformScreen(displayID: 3, frame: CGRect(x: 0, y: -1440, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: -1392, width: 2560, height: 1392), backingScaleFactor: 1)
        let displays = [primary, above, below], previous = Platform.current, window = PortableWindow(size: .zero)
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: displays, readLayout: { displays }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        defer { Platform.install(previous) }
        for (frame, expected) in [
            (CGRect(x: 100, y: 140, width: 900, height: 600), CGRect(x: 0, y: 0, width: 1920, height: 1032)),
            (CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1920, height: 1032)),
            (CGRect(x: 200, y: -800, width: 900, height: 600), CGRect(x: 0, y: -1040, width: 1920, height: 992)),
            (CGRect(x: 100, y: 1200, width: 1200, height: 800), CGRect(x: 0, y: 1080, width: 2560, height: 1392)),
            (CGRect(x: 0, y: 0, width: 2000, height: 900), nil),
            (CGRect(x: 0, y: 0, width: 1200, height: 1200), nil),
        ] as [(CGRect, CGRect?)] {
            window.frame = frame
            XCTAssertEqual(window.visibleScreenFrame, expected)
        }
    }
}
#endif
