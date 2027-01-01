import CLoomHost
import Colors
import Foundation
import FoundationUtils
import InAppSettings
@testable import InputDataUI
import InputView
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomSpelling
import Localization
import LoomUI
import PlatformServices
import IsolatedServiceChecks
import SharedCore
import TelegramTheme
import UITestSupport
import XCTest
#if os(Windows)
import ucrt
#endif
@testable import InputTextView

final class MessageFieldTests: XCTestCase {
    private static let installed: Void = {
        Hosts.prepare()
        TestTheme.scaledOnce
    }()

    private var window: PortableWindow!
    private var session: InputEditingSession!

    override func setUpWithError() throws {
        Self.installed
        window = PortableWindow(size: CGSize(width: 320, height: 240))
        session = InputEditingSession(size: CGSize(width: 300, height: 200))
        let surface = try XCTUnwrap(session.makeLoomSurface())
        window.root.addSubview(surface)
        session.updateLayout(frame: CGRect(x: 0, y: 0, width: 300, height: 200), textHeight: 200)
        XCTAssertTrue(session.focus())
        XCTAssertIdentical(window.focusTarget, session.responder)
    }

    @discardableResult
    private func press(_ key: String, _ modifiers: PlatformModifierFlags = []) -> Bool {
        let characters = key == "enter" ? "\r" : key.count == 1 ? key : nil
        return StandInInputEvent(.keyDown, window: window, characters: characters, keyPress: LoomKeyNames.code(of: key), modifiers: modifiers).loomEvent.map(window.send) == true
    }

    private func point(_ kind: PlatformEventKind, before index: Int, clicks: Int = 1) {
        let length = session.layout.text.length, last = index == length
        let rect = session.textRect(forCharacterRange: NSRange(location: last ? index - 1 : index, length: 1))
        window.sendEvent(StandInInputEvent(kind, window: window, clickCount: clicks, at: session.windowPoint(fromEditor: CGPoint(x: last ? rect.maxX : rect.minX, y: rect.midY))))
    }

    func testAnObserverHearsTheEditsOfItsOwnFieldOnly() {
        var changes = 0
        let observation = session.observeTextChanges { changes += 1 }
        InputEditingSession(size: CGSize(width: 300, height: 200)).typeText("other")
        XCTAssertEqual(changes, 0)
        session.typeText("x")
        XCTAssertEqual(changes, 1)
        observation.cancel()
        session.typeText("y")
        XCTAssertEqual(changes, 1)
    }

    func testTypingSelectingAndDeletingKeepTheDraftInStep() {
        session.typeText("Hello world")
        XCTAssertEqual(session.interactions.presentation.string, "Hello world")
        XCTAssertEqual(session.interactions.presentation.selectionRange, 11 ..< 11)
        XCTAssertTrue(press("backspace"))
        XCTAssertEqual(session.interactions.presentation.string, "Hello worl")
        XCTAssertTrue(press("a", .command))
        XCTAssertEqual(session.selectedRange, NSRange(location: 0, length: 10))
        XCTAssertTrue(press("backspace"))
        XCTAssertEqual(session.interactions.presentation.string, "")
        XCTAssertTrue(session.isEmpty)
    }

    func testAPressPlacesTheCaretAndADragSelects() {
        session.typeText("one two three")
        point(.mouseDown, before: 4)
        point(.mouseUp, before: 4)
        XCTAssertEqual(session.selectedRange, NSRange(location: 4, length: 0))
        point(.mouseDown, before: 4)
        point(.mouseDragged, before: 7)
        point(.mouseUp, before: 7)
        XCTAssertEqual(session.selectedRange, NSRange(location: 4, length: 3))
        session.typeText("2")
        XCTAssertEqual(session.string(), "one 2 three")
        point(.mouseDown, before: 8, clicks: 2)
        point(.mouseUp, before: 8, clicks: 2)
        XCTAssertEqual(session.selectedRange, NSRange(location: 6, length: 5))
    }

    func testCharacterFilterLeavesEditingCommandsToTheEditor() {
        session.interactions.filterCharacters = digitsOnlyFilterAllows
        session.typeText("123")
        press("left")
        press("backspace")
        XCTAssertEqual(session.string(), "13")
        press("z", .command)
        XCTAssertEqual(session.string(), "123")
        press("z", [.command, .shift])
        XCTAssertEqual(session.string(), "13")
        press("a", .command)
        XCTAssertEqual(session.selectedRange, NSRange(location: 0, length: 2))
        session.interactions.filterEvent = { _ in false }
        press("backspace")
        XCTAssertEqual(session.string(), "13")
    }

    func testReturnIsOfferedToTheOwnerAndOtherwiseBreaksTheLine() {
        var offered = 0
        session.interactions.processEnter = { _ in offered += 1; return offered == 1 }
        session.typeText("one")
        XCTAssertTrue(press("enter"))
        XCTAssertEqual((offered, session.string()).1, "one")
        XCTAssertTrue(press("enter"))
        XCTAssertEqual(offered, 2)
        XCTAssertEqual(session.string(), "one\n")
        XCTAssertEqual(session.interactions.presentation.selectionRange, 4 ..< 4)
    }

    func testUndoAndRedoPublishTheDraft() {
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        session.set(draft, startsHistory: true)
        session.inputApplyTransform(.clear)
        let plain = session.inputTextState
        XCTAssertTrue(plain.attributes.isEmpty)
        XCTAssertTrue(press("z", .command))
        XCTAssertEqual(session.inputTextState, draft.textInputState())
        XCTAssertEqual(session.interactions.presentation, draft.textInputState())
        XCTAssertTrue(press("z", [.command, .shift]))
        XCTAssertEqual(session.interactions.presentation, plain)
        press("right")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(session.interactions.presentation.selectionRange, 3 ..< 3)
    }

    func testFormattingGivesTheTextItsAttributes() {
        session.typeText("one two")
        session.selectAll()
        session.interactions.update { var state = $0; state.selectionRange = 0 ..< 3; return state }
        XCTAssertEqual(session.selectedRange, NSRange(location: 0, length: 3))
        for (style, attribute) in [(ChatTextInputStyle.bold, ChatTextInputAttribute.bold(0 ..< 3)), (.italic, .italic(0 ..< 3))] {
            session.inputApplyTransform(.attribute(style))
            XCTAssertTrue(session.interactions.presentation.attributes.contains(attribute), "\(style)")
        }
        XCTAssertNotEqual(session.textFont(at: 0).face.weight, session.textFont(at: 4).face.weight)
    }

    func testFormattingRightAfterSelectingFormatsTheSelection() {
        session.typeText("one two")
        XCTAssertTrue(press("a", .command))
        session.inputApplyTransform(.attribute(.bold))
        XCTAssertEqual(session.interactions.presentation.attributes, [.bold(0 ..< 7)])
        XCTAssertEqual(session.interactions.presentation.selectionRange, 0 ..< 7)
        XCTAssertEqual(session.string(), "one two")
    }

    func testAFormattingKeyChangesOnlyTheFieldWithTheKeyboardAndOnlyAsItsMenuDoes() throws {
        let shortcuts = Shortcuts.shared, known = shortcuts.catalog
        defer { shortcuts.setCatalog(known) }
        shortcuts.setCatalog(ShortcutCatalog(actions: [("markdown_bold", KeyboardShortcut(.J, .command)), ("markdown_spoiler", KeyboardShortcut(.P, [.shift, .command]))].map {
            ShortcutAction(id: $0, section: "markdown", title: "", scope: "input", editable: true, defaults: [$1])
        }))
        session.typeText("draft")
        XCTAssertTrue(press("a", .command))
        let note = InputEditingSession(size: CGSize(width: 300, height: 40))
        window.root.addSubview(try XCTUnwrap(note.makeLoomSurface()))
        note.interactions.simpleTransform = true
        XCTAssertTrue(note.focus())
        note.typeText("note")
        XCTAssertTrue(press("j", .command))
        XCTAssertEqual(note.interactions.presentation.attributes, [])
        XCTAssertTrue(press("a", .command))
        XCTAssertTrue(press("j", .command))
        XCTAssertTrue(press("p", [.command, .shift]))
        XCTAssertEqual(note.interactions.presentation.attributes, [.bold(0 ..< 4)])
        XCTAssertEqual(session.interactions.presentation.attributes, [])
    }

    func testFormattedTextInsertedRightAfterSelectingReplacesTheSelection() {
        session.typeText("one two")
        XCTAssertTrue(press("a", .command))
        session.insertText(ChatTextInputState(inputText: "three", selectionRange: 5 ..< 5, attributes: [.bold(0 ..< 5)]).textInputState())
        XCTAssertEqual(session.string(), "three")
        XCTAssertEqual(session.interactions.presentation.attributes, [.bold(0 ..< 5)])
    }

    func testAQuoteMakesRoomAndKeepsItsTextInside() {
        session.set(ChatTextInputState(inputText: "before\nquoted\nafter", selectionRange: 0 ..< 0, attributes: []))
        let plain = session.textRect(forCharacterRange: NSRange(location: 7, length: 1))
        session.set(ChatTextInputState(inputText: "before\nquoted\nafter", selectionRange: 0 ..< 0, attributes: [.quote(7 ..< 13, false)]))
        let quoted = session.textRect(forCharacterRange: NSRange(location: 7, length: 1))
        XCTAssertGreaterThan(quoted.minX, plain.minX)
        XCTAssertGreaterThan(session.height(for: 300), 0)
        XCTAssertEqual(session.inputTextState.attributes, [.quote(7 ..< 13, false)])
    }

    func testMarkedTextIsReplacedByTheChosenOne() {
        session.typeText("a")
        session.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(session.hasMarkedText)
        XCTAssertEqual(session.editorString, "aに")
        session.inputView.insertText("二", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(session.hasMarkedText)
        XCTAssertEqual(session.interactions.presentation.string, "a二")
        session.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        session.insertText(Updated_ChatTextInputState(string: "😀"))
        XCTAssertFalse(session.hasMarkedText)
        for text in ["a二に😀", "a二に", "a二", "a", ""] {
            XCTAssertEqual(session.interactions.presentation.string, text)
            press("z", .command)
        }
    }

    func testLongTextGrowsAndWraps() {
        let empty = session.height(for: 300)
        session.typeText(String(repeating: "wrapping words ", count: 30))
        XCTAssertGreaterThan(session.height(for: 300), empty * 3)
        XCTAssertGreaterThan(session.lineTextRects(forCharacterRange: NSRange(location: 0, length: 450)).count, 5)
        XCTAssertGreaterThan(session.height(for: 150), session.height(for: 300))
    }

    func testARightClickOffersWhatTheFieldCanDo() throws {
        let previous = LoomAppMenuHooks.customPresenter
        defer { LoomAppMenuHooks.customPresenter = previous }
        var rows: [ContextMenuItem] = []
        LoomAppMenuHooks.customPresenter = { menu, _ in rows = menu.items; return true }
        session.typeText("one two")
        point(.rightMouseDown, before: 2)
        XCTAssertEqual(session.selectedRange, NSRange(location: 2, length: 0))
        XCTAssertEqual(rows.first?.title, InputDataUI.L.richTextEditor.menuSelectAll)
        rows.first?.handler?()
        XCTAssertEqual(session.selectedRange, NSRange(location: 0, length: 7))
        point(.rightMouseDown, before: 2)
        XCTAssertEqual(session.selectedRange, NSRange(location: 0, length: 7))
        XCTAssertEqual(rows.prefix(2).map(\.title), [InputDataUI.L.richTextEditor.menuCut, InputDataUI.L.richTextEditor.menuCopy])
        let published = expectation(description: "selection")
        DispatchQueue.main.async { published.fulfill() }
        wait(for: [published], timeout: 1)
        let formats = try XCTUnwrap(rows.first { $0.documentSubmenu?.items.contains { $0.title == _NSLocalizedString("TextView.Transform.Bold") } == true })
        formats.documentSubmenu?.items.first { $0.title == _NSLocalizedString("TextView.Transform.Bold") }?.handler?()
        XCTAssertEqual(session.interactions.presentation.attributes, [.bold(0 ..< 7)])
        var copied: [String] = []
        LoomTypesetEditor.copiesText = { copied.append($0); return true }
        defer { LoomTypesetEditor.copiesText = { _ in false } }
        rows.first?.handler?()
        XCTAssertEqual(copied, ["one two"])
        XCTAssertEqual(session.string(), "")
    }

    private func checker() throws -> LoomSpellingChecker {
        #if LOOM_WINDOW_LIBRARY
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), places = ["DICPATH", "XDG_DATA_HOME", "XDG_DATA_DIRS", "LOCALAPPDATA"]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (name, text) in ["en_US.aff": "SET UTF-8\n", "en_US.dic": "3\nhello\nthe\nworld\n"] { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        func set(_ name: String, _ value: String?) {
            #if os(Windows)
            _putenv_s(name, value ?? "")
            #else
            if let value { setenv(name, value, 1) } else { unsetenv(name) }
            #endif
        }
        let earlier = (places + ["LANGUAGE", "LC_ALL"]).map { ($0, ProcessInfo.processInfo.environment[$0]) }
        defer { earlier.forEach(set) }
        for (name, _) in earlier { set(name, places.contains(name) ? folder.path : "en_US") }
        return try XCTUnwrap(LoomSpellingChecker(loom_host_speller(), inBackground: true))
        #else
        throw XCTSkip("only the window library opens a speller")
        #endif
    }

    func testARightClickCorrectsIgnoresAndLearnsAWrongWord() throws {
        let setting = "ContinuousSpellCheckingEnabledTGGrowingTextView", saved = UserDefaults.standard.object(forKey: setting), presenter = LoomAppMenuHooks.customPresenter
        var rows: [ContextMenuItem] = [], menus = 0
        defer {
            UserDefaults.standard.set(saved, forKey: setting)
            LoomAppMenuHooks.customPresenter = presenter
            LoomTypesetEditor.speller = nil
        }
        LoomAppMenuHooks.customPresenter = { menu, _ in (rows, menus) = (menu.items, menus + 1); return true }
        let speller = try checker()
        speller.onChange = LoomTypesetEditor.checkSpellingAgain
        func shown(_ title: String) -> String { ContextMenuItem(title).title }
        func choice(_ title: String) -> ContextMenuItem? { rows.first { $0.title == shown(title) } }
        func checkWhileTyping() -> ContextMenuItem? { choice(InputDataUI.L.generalSettings.spellingCheckWhileTyping) }
        func wait(until isReached: () -> Bool) {
            let end = Date(timeIntervalSinceNow: 10)
            while !isReached(), Date() < end { Thread.sleep(forTimeInterval: 0.001); LoomHostMotion.advance(to: LoomHostMotion.now()) }
        }
        func rightClick(before index: Int) {
            menus = 0
            point(.rightMouseDown, before: index)
            wait { menus > 0 }
        }
        session.typeText("wrold ")
        point(.rightMouseDown, before: 2)
        XCTAssertNil(checkWhileTyping())

        LoomTypesetEditor.speller = speller
        rightClick(before: 2)
        XCTAssertEqual(rows.first?.title, InputDataUI.L.richTextEditor.menuSelectAll)
        XCTAssertEqual(checkWhileTyping()?.state, .off)
        checkWhileTyping()?.handler?()
        wait { rightClick(before: 2); return rows.first?.title == "world" }
        XCTAssertEqual(rows.first?.title, "world")
        XCTAssertEqual(checkWhileTyping()?.state, .on)

        try setUpWithError()
        session.typeText("wrold teh thx ")
        menus = 0
        point(.rightMouseDown, before: 8)
        point(.rightMouseDown, before: 2)
        XCTAssertEqual(menus, 0)
        wait { menus > 0 }
        XCTAssertEqual(menus, 1)
        XCTAssertEqual(rows.prefix(5).map(\.title), ["world", "", shown(InputDataUI.L.richTextEditor.menuIgnoreSpelling), shown(InputDataUI.L.richTextEditor.menuLearnSpelling), ""])
        rows[0].handler?()
        XCTAssertEqual(session.interactions.presentation.string, "world teh thx ")
        rightClick(before: 2)
        XCTAssertEqual(rows.first?.title, InputDataUI.L.richTextEditor.menuSelectAll)
        rightClick(before: 8)
        choice(InputDataUI.L.richTextEditor.menuIgnoreSpelling)?.handler?()
        rightClick(before: 12)
        XCTAssertEqual(rows.first?.title, "the")
        choice(InputDataUI.L.richTextEditor.menuLearnSpelling)?.handler?()
        let editor = LoomTypesetEditor()
        editor.isContinuousSpellCheckingEnabled = true
        editor.setAttributedText(NSAttributedString(string: "thx wrold", attributes: editor.typingAttributes))
        func marks() -> [Int] { (0 ..< 9).filter { editor.spellingMark(at: $0) == .spelling } }
        wait { !marks().isEmpty }
        XCTAssertEqual(marks(), Array(4 ..< 9))
        for index in [8, 12] {
            rightClick(before: index)
            XCTAssertEqual(rows.first?.title, InputDataUI.L.richTextEditor.menuSelectAll)
        }
        session.select(NSRange(location: 14, length: 0))
        session.typeText("wrold ")
        session.isEditable = false
        rightClick(before: 16)
        XCTAssertEqual(rows.first?.title, InputDataUI.L.richTextEditor.menuSelectAll)
        XCTAssertNil(checkWhileTyping())
        session.isEditable = true
        rightClick(before: 16)
        XCTAssertEqual(rows.first?.title, "world")
        checkWhileTyping()?.handler?()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: setting))
    }

    func testAReadOnlyFieldKeepsItsText() {
        session.typeText("one")
        session.isEditable = false
        press("backspace")
        XCTAssertEqual(session.string(), "one")
        session.set(ChatTextInputState(inputText: "two"))
        XCTAssertFalse(session.isEditable)
        session.isEditable = true
        for text in ["two", "one", ""] {
            XCTAssertEqual(session.string(), text)
            press("z", .command)
        }
    }

    func testTextOnlyFieldPastesTheTextOfAMixedCopy() throws {
        let services = Platform.current, board = MemoryPasteboard(), presenter = LoomAppMenuHooks.customPresenter
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(services); LoomAppMenuHooks.customPresenter = presenter }
        var menu: [ContextMenuItem] = []
        LoomAppMenuHooks.customPresenter = { shown, _ in menu = shown.items; return true }
        session.typeText("a")
        let input = try XCTUnwrap(window.focusedTextInput?.documentTextInput)
        board.writeFileURLs([FileManager.default.temporaryDirectory.appendingPathComponent("copy.png")])
        board.setData(Data([1]), forType: .png)
        point(.rightMouseDown, before: 1)
        XCTAssertTrue(menu.contains { $0.title == InputDataUI.L.richTextEditor.menuSelectAll })
        XCTAssertFalse(menu.contains { $0.title == InputDataUI.L.richTextEditor.menuPaste })
        XCTAssertTrue(input.performCommand("paste:"))
        XCTAssertEqual(session.string(), "a")
        board.setString(" caption", forType: .string)
        point(.rightMouseDown, before: 1)
        XCTAssertTrue(menu.contains { $0.title == InputDataUI.L.richTextEditor.menuPaste })
        XCTAssertTrue(input.performCommand("paste:"))
        XCTAssertEqual(session.interactions.presentation.string, "a caption")
    }

    func testReactionFieldImportsTelegramTextWithoutAcceptingPictures() throws {
        let services = Platform.current, board = MemoryPasteboard()
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(services) }
        func field(_ reactions: Bool) throws -> Element {
            let options = Prop(.rich, .constant(.record(["reactions": .bool(reactions)])))
            return try XCTUnwrap(LoomRustSession(document: Document(nodes: [Node(kind: .textField, props: [options])])).root)
        }
        let element = try field(true)
        let control = LoomRichInputControl(element, changed: { _ in })
        control.update(element, theme: .light, animated: false)
        let editor = try XCTUnwrap(ChatInputTextView.owner(of: XCTUnwrap(control.focusTarget)))
        board.setString("🙂a", forType: .string)
        _ = try XCTUnwrap((editor.textView.surface as? any LoomPageView)?.documentTextInput).performCommand("paste:")
        XCTAssertEqual(control.secretText, "")
        copyToClipboard(ChatTextInputState(inputText: "abc", selectionRange: 3 ..< 3, attributes: []))
        editor.pasteSelection { XCTFail("Rejected Telegram text must not fall through") }
        XCTAssertEqual(control.secretText, "")
        copyToClipboard(ChatTextInputState(inputText: "👍", selectionRange: 2 ..< 2, attributes: []))
        board.setString("fallback", forType: .string)
        board.setData(Data([1]), forType: .png)
        XCTAssertFalse(editor.acceptsPastedImages)
        editor.pasteSelection { XCTFail("Expected the Telegram text") }
        XCTAssertEqual(control.secretText, "👍")
        control.update(try field(false), theme: .light, animated: false)
        var native = false
        editor.pasteSelection { native = true }
        XCTAssertTrue(native)
    }
}
