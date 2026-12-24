import Cocoa
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import SettingsUI

final class BirthdayFocusTests: XCTestCase {
    private var window: Window?
    private var screen: LoomScreenController?
    private var picker: LoomCall?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        screen?.viewWillDisappear(false)
        window?.close()
        window = nil
        screen = nil
        picker = nil
        super.tearDown()
    }

    private func spin(_ timeout: TimeInterval = 3, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func open() throws -> (Window, LoomView) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("account.profile") { _, _, update in
            update(["firstName": "Ada", "lastName": "Lovelace", "cachedProfile": ["about": "Writer"], "defaultAboutLimit": 70, "premiumAboutLimit": 140, "premium": false,
                    "birthdayPrivacy": .null, "username": "ada", "usernames": [], "phone": "15550100", "formattedPhone": "+1 555 0100", "nameColors": [], "channel": .null,
                    "avatar": "", "uploadProgress": .null, "uploadImage": .null])
            return {}
        }
        libraries.implementSource("account.canAdd") { _, _, update in
            update(false)
            return {}
        }
        libraries.implementAction("account.setAvatarActive") { _, _ in }
        libraries.implementAction("account.disposeAvatar") { _, _ in }
        libraries.implementAction("account.pickBirthday") { [weak self] _, call in self?.picker = call }
        libraries.implementAction("ui.focus") { args, call in _ = (call.origin as? LoomView)?.focusField(id: args[0].text) }
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField])
            context.makeNativeControl = { element, changed in element.kind == .textField ? LoomInputControl(element, changed: changed) : nil }
            context.measureNativeControl = { element, width in element.kind == .textField ? LoomInputControl.measure(element, maxWidth: width) : nil }
            return context
        }
        let screen = try XCTUnwrap(LoomScreens.make(settingsLoomScreen("settings.editAccountInfo"), environment: environment, account: nil, libraries: libraries) as? LoomScreenController)
        let frame = NSRect(x: 0, y: 0, width: 480, height: 700)
        let window = Window(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = View(frame: frame)
        screen.view.frame = frame
        window.contentView?.addSubview(screen.view)
        window.orderFront(nil)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        self.window = window
        self.screen = screen
        let view = try XCTUnwrap(screen.loomView)
        spin { view.element(id: "birthday") != nil && view.element(id: "last_name") != nil }
        view.updateNow()
        return (window, view)
    }

    private func click(_ type: NSEvent.EventType, _ id: String, in view: LoomView, _ window: Window) throws {
        let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
        let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try XCTUnwrap(SettingsTestEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) as? SettingsTestEvent)
        event.target = window
        window.sendEvent(event)
    }

    private func missed(_ view: LoomView, _ window: Window) -> String {
        guard let row = view.element(id: "birthday") else { return "no birthday row" }
        let rect = view.rect(of: row)
        let hit = view.deepestElement(at: NSPoint(x: rect.midX, y: rect.midY), where: { !$0.style.id.isEmpty })?.style.id ?? "nothing"
        return "the click opens the calendar; row \(rect), tappable \(row.style.onTap != nil), hit \(hit), view \(view.frame), window \(window.frame), visible \(window.isVisible)"
    }

    private func focus(_ id: String, in view: LoomView, _ window: Window) throws {
        XCTAssertTrue(view.focusField(id: id))
        spin { view.runtime.value(of: "focused") == .string(id) }
        XCTAssertEqual(view.runtime.value(of: "focused"), .string(id))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextInputClient)
        for command in ["moveToBeginningOfDocument:", "moveRight:", "moveRight:"] + Array(repeating: "moveRightAndModifySelection:", count: 3) { editor.doCommand(by: Selector((command))) }
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 3))
        XCTAssertTrue(window.isEditingText && window.hasTypedText)
    }

    func testTheFieldGetsTheKeyboardAndItsSelectionBackAfterTheCalendar() throws {
        for losesKeyboardOnPress in [false, true] {
            let (window, view) = try open()
            try focus("last_name", in: view, window)
            try click(.leftMouseDown, "birthday", in: view, window)
            if losesKeyboardOnPress {
                _ = window.makeFirstResponder(nil)
                spin { view.runtime.value(of: "focused") == .string("") }
            }
            try click(.leftMouseUp, "birthday", in: view, window)
            spin { picker != nil }
            let call = try XCTUnwrap(picker, missed(view, window))
            _ = window.makeFirstResponder(nil)
            spin { view.runtime.value(of: "focused") == .string("") }
            XCTAssertNil(view.focusedFieldId)
            call.send("birthdayClosed", [.bool(false)])
            spin { view.focusedFieldId == "last_name" }
            XCTAssertEqual(view.focusedFieldId, "last_name", "loses the keyboard on press: \(losesKeyboardOnPress)")
            XCTAssertEqual((window.firstResponder as? NSTextInputClient)?.selectedRange(), NSRange(location: 2, length: 3))
            tearDown()
            setUp()
        }
    }

    func testTheKeyboardStaysAwayWhenASheetCoversThePageOrNoFieldHadIt() throws {
        let (window, view) = try open()
        for (field, covered) in [("last_name", true), ("", false)] {
            picker = nil
            if !field.isEmpty { try focus(field, in: view, window) }
            try click(.leftMouseDown, "birthday", in: view, window)
            try click(.leftMouseUp, "birthday", in: view, window)
            spin { picker != nil }
            let call = try XCTUnwrap(picker, missed(view, window))
            _ = window.makeFirstResponder(nil)
            spin { view.runtime.value(of: "focused") == .string("") && view.runtime.value(of: "pressed") == .string("") }
            call.send("birthdayClosed", [.bool(covered)])
            spin(0.1) { view.focusedFieldId != nil }
            XCTAssertNil(view.focusedFieldId)
        }
    }
}
