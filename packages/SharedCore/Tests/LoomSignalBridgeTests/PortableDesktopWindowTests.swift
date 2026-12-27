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

final class PortableDesktopWindowTests: XCTestCase {
    private final class Presenter: LoomWindowPresenter {
        var presented: [LoomPresentedWindow] = []
        func present(_ window: LoomPresentedWindow) { presented.append(window) }
        func withdraw(_ window: LoomPresentedWindow) {}
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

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

    private final class PlainLines: PlatformTextLineRules {
        func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) {}
        func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat { 0 }
    }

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
