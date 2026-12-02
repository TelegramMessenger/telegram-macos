import AppKit
import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI
@testable import PasscodeUI

private final class PasscodeTestInput: LoomSecretInput {
    let field = NSTextField()
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?
    var view: NSView { field }
    var responder: NSResponder? { field }

    init(_ changed: @escaping (Value) -> Void) {
        self.changed = changed
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func shake() {}

    var secretText: String { field.stringValue }

    func setSecretText(_ text: String) {
        field.stringValue = text
    }

    func submitSecretText() {
        onSubmit?(field.stringValue)
    }

    func type(_ text: String) {
        field.stringValue = text
        changed(.string(text))
    }
}

final class ColdStartLockLoomBridgeTests: XCTestCase {
    private final class Fixture {
        let model = ColdStartLockModel(clock: { 0 }, schedule: { _, action in action() })
        var ran: [String] = []
        var calls: [String] = []
        var attached = 0
        var started = 0
        private(set) var runtime: LoomRuntime!
        private(set) var loomView: LoomView!
        private(set) var input: PasscodeTestInput?
        private var window: NSWindow?

        func load() throws {
            let screen = ColdStartLockLoomBridge.make(model: model, attach: { [unowned self] _ in self.attached += 1 }, start: { [unowned self] in self.started += 1 })
            let ui = LoomTelegramLibraries.registry()
            for name in ["ui.shake", "ui.focus", "ui.done"] {
                ui.implementAction(name) { [unowned self] args, _ in self.calls.append(name + ":" + (args.first.map { $0 == .bool(true) ? "true" : $0.text } ?? "")) }
            }
            let libraries = ui.merged(with: screen)
            let document = try Document(data: LoomCompiler.compile(try Fixture.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            context.nativeControls = [.textField]
            context.makeNativeControl = { [unowned self] element, changed in
                guard element.kind == .textField else { return nil }
                let input = PasscodeTestInput(changed)
                self.input = input
                return input
            }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            loomView = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 400), trust: .app)
            window.contentView = loomView
            self.window = window
            runtime = loomView.runtime
            loomView.updateNow()
            _ = loomView.focusField(id: "passcode")
        }

        func close() {
            window?.close()
        }

        static func source() throws -> String {
            let root: URL
            if let path = ProcessInfo.processInfo.environment["PASSCODE_INTEGRATION_ROOT"] {
                root = URL(fileURLWithPath: path)
            } else {
                var url = URL(fileURLWithPath: #filePath)
                for _ in 0..<5 { url.deleteLastPathComponent() }
                root = url
            }
            return try String(contentsOf: root.appendingPathComponent("packages/PasscodeUI/Sources/PasscodeUI/Loom/passcode.coldstart.loom"), encoding: .utf8)
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func type(_ text: String) throws {
            try XCTUnwrap(input).type(text)
            _ = runtime.flush()
        }

        func pressReturn() throws {
            try XCTUnwrap(input).submitSecretText()
            _ = runtime.flush()
        }

        func lock(_ key: String) -> Value? {
            guard case let .record(record)? = runtime.value(of: "lock") else { return nil }
            return record[key]
        }

        func showRecovery(retry: Bool) {
            model.showRecovery(text: "Unavailable", retryTitle: "Try Again", retry: retry ? { [unowned self] in self.ran.append("retry") } : nil, actions: [
                (title: "Log Out and Reset…", action: { [unowned self] in self.ran.append("reset") }),
                (title: "Quit", action: { [unowned self] in self.ran.append("quit") }),
            ])
            _ = runtime.flush()
        }
    }

    private func drainMainQueue() {
        let delivered = expectation(description: "main queue")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
    }

    func testOpeningTheScreenAttachesAndStartsTheLockOnce() throws {
        let fixture = Fixture()
        try fixture.load()
        XCTAssertEqual(fixture.attached, 1)
        XCTAssertEqual(fixture.started, 1)
        XCTAssertEqual(fixture.lock("entry"), .bool(true))
        XCTAssertNotNil(fixture.find("passcode"))
    }

    func testEachLinkButtonRunsTheViewActionAtItsIndex() throws {
        let fixture = Fixture()
        try fixture.load()
        fixture.showRecovery(retry: true)
        XCTAssertEqual(fixture.lock("actions"), .list([.string("Log Out and Reset…"), .string("Quit")]))
        XCTAssertEqual(fixture.lock("retry"), .string("Try Again"))
        XCTAssertNil(fixture.find("passcode"))
        try fixture.tap("action1")
        try fixture.tap("action0")
        try fixture.tap("retry")
        XCTAssertEqual(fixture.ran, ["quit", "reset", "retry"])
    }

    func testARecoveryWithoutAHandlerShowsNoRetryButton() throws {
        let fixture = Fixture()
        try fixture.load()
        fixture.showRecovery(retry: false)
        XCTAssertEqual(fixture.lock("retry"), .string(""))
        XCTAssertNil(fixture.find("retry"))
        try fixture.tap("action0")
        XCTAssertEqual(fixture.ran, ["reset"])
    }

    func testSubmitSendsTheTypedPasscodeUnlessACheckRuns() throws {
        let fixture = Fixture()
        var values: [String] = []
        fixture.model.onValue = { values.append($0) }
        try fixture.load()
        try fixture.type("1234")
        try fixture.pressReturn()
        try fixture.tap("submit")
        XCTAssertEqual(values, ["1234", "1234"])
        fixture.model.setVerifying(true, animated: true)
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.find("submit")?.style.disabled, true)
        try fixture.pressReturn()
        try fixture.tap("submit")
        XCTAssertEqual(values, ["1234", "1234"])
        fixture.close()
    }

    func testThePasscodeNeverEntersTheDocument() throws {
        let fixture = Fixture()
        try fixture.load()
        try fixture.type("s3cret-passcode")
        try fixture.pressReturn()
        _ = fixture.runtime.flush()
        let field = try XCTUnwrap(fixture.find("passcode"))
        XCTAssertEqual(field.style.secretField, "coldStartLock.passcode")
        XCTAssertNil(field.style.binding)
        XCTAssertEqual(field.style.text, "")
        for slot in fixture.runtime.document.state {
            XCTAssertFalse(String(describing: fixture.runtime.value(of: slot.name)).contains("s3cret-passcode"), slot.name)
        }
        fixture.close()
    }

    func testTheLogOutLinkRunsTheViewLogOut() throws {
        let fixture = Fixture()
        var logouts = 0
        fixture.model.logoutImpl = { logouts += 1 }
        try fixture.load()
        let link = try XCTUnwrap(fixture.find("logout"))
        fixture.runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string("")])
        _ = fixture.runtime.flush()
        XCTAssertEqual(logouts, 1)
        fixture.model.isLogoutVisible = false
        _ = fixture.runtime.flush()
        XCTAssertNil(fixture.find("logout"))
    }

    func testViewEventsShakeFocusAndClearTheField() throws {
        let fixture = Fixture()
        try fixture.load()
        try fixture.type("typed")
        fixture.model.rejectPasscode()
        fixture.model.focusInput()
        fixture.showRecovery(retry: false)
        fixture.model.hideRecovery()
        drainMainQueue()
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.calls, ["ui.shake:passcode", "ui.focus:passcode"])
        XCTAssertEqual(fixture.input?.secretText, "")
        XCTAssertEqual(fixture.lock("entry"), .bool(true))
        fixture.close()
    }

    func testTheTouchIdButtonShowsWithTheFieldAndRunsTheViewTouchId() throws {
        let fixture = Fixture()
        var asked = 0
        fixture.model.touchIdImpl = { asked += 1 }
        try fixture.load()
        XCTAssertEqual(fixture.lock("touchId"), .bool(false))
        XCTAssertNil(fixture.find("touchId"))
        fixture.model.isTouchIdVisible = true
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.lock("touchId"), .bool(true))
        try fixture.tap("touchId")
        XCTAssertEqual(asked, 1)
        fixture.showRecovery(retry: false)
        XCTAssertNil(fixture.find("touchId"))
    }

    func testTheLogOutLinkStaysOverTheRecoveryPanelWhileVisible() throws {
        let fixture = Fixture()
        var logouts = 0
        fixture.model.logoutImpl = { logouts += 1 }
        try fixture.load()
        fixture.showRecovery(retry: false)
        let link = try XCTUnwrap(fixture.find("logout"))
        fixture.runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string("")])
        _ = fixture.runtime.flush()
        XCTAssertEqual(logouts, 1)
    }

    func testAnUnlockClosesTheScreenWithTrue() throws {
        let fixture = Fixture()
        try fixture.load()
        fixture.model.unlock()
        drainMainQueue()
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.calls, ["ui.done:true"])
    }
}
