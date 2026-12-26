import Foundation
import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram
import TelegramCore
@testable import InputDataUI
@_spi(LoomDesktop) import LoomUI
@testable import FeatureScreensUI

private final class PasscodeTestInput: LoomSecretInput {
    private(set) var secretText = ""
    let view: LoomPlatformView = LoomHostView()
    var mountHost: LoomHost { view }
    var responder: LoomPlatformResponder? { view }
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?

    init(_ changed: @escaping (Value) -> Void) {
        self.changed = changed
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func shake() {}

    func setSecretText(_ text: String) { secretText = text }
    func submitSecretText() { onSubmit?(secretText) }

    func type(_ text: String) {
        secretText = text
        changed(.string(text))
    }
}

final class ColdStartLockLoomBridgeTests: XCTestCase {
    private final class Fixture {
        let model: ColdStartLockModel
        var ran: [String] = []
        var calls: [String] = []
        var started = 0
        private(set) var runtime: LoomRuntime!
        private(set) var loomView: LoomView!
        private(set) var input: PasscodeTestInput?
        private var window: FeatureTestWindow?

        init(coldStart: Bool = false) {
            self.model = ColdStartLockModel(coldStart: coldStart, clock: { 0 }, schedule: { _, action in action() })
        }

        func load() throws {
            let libraries = LoomTelegramLibraries.registry()
            for name in ["ui.shake", "ui.focus", "ui.done"] {
                libraries.implementAction(name) { [unowned self] args, _ in self.calls.append(name + ":" + (args.first.map { $0 == .bool(true) ? "true" : $0.text } ?? "")) }
            }
            let document = try Document(data: LoomCompiler.compile(try Fixture.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            context.nativeControls = [.textField]
            #if os(macOS)
            context.makeNativeControl = { [unowned self] element, changed in
                guard element.kind == .textField else { return nil }
                let input = PasscodeTestInput(changed)
                self.input = input
                return input
            }
            #endif
            let window = FeatureTestWindow(CGSize(width: 400, height: 400))
            loomView = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 400, height: 400), trust: .app)
            window.contentView?.addSubview(loomView)
            self.window = window
            runtime = loomView.runtime
            loomView.onEmit = { [unowned self] name, args in
                if name == "start" {
                    self.model.bind(to: self.loomView)
                    self.started += 1
                } else if let action = args.first?.asString {
                    self.model.perform(action, in: self.loomView)
                }
            }
            _ = loomView.handle("appear")
            loomView.updateNow()
            #if !os(macOS)
            try attachInput()
            #endif
            _ = loomView.focusField(id: "passcode")
        }

        #if !os(macOS)
        private func attachInput() throws {
            let element = try XCTUnwrap(find("passcode"))
            let input = PasscodeTestInput { [unowned self] value in
                guard let field = self.find("passcode"), let action = field.style.onChange else { return }
                self.runtime.perform(action: action, on: field, arguments: [LoomSecretEdit.report(value)])
            }
            let secret = loomView.secretField(element.style.secretField)
            input.onSubmit = { [unowned self, unowned secret] text in
                secret.onSubmit?(text)
                if let field = self.find("passcode"), let action = field.style.onTap { self.runtime.perform(action: action, on: field) }
            }
            secret.attach(input) { true }
            self.input = input
        }
        #endif

        func close() {
            window?.close()
        }

        static func source() throws -> String {
            let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            return try String(contentsOf: root.appendingPathComponent("packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/passcode.coldstart.loom"), encoding: .utf8)
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func activateLogoutLink() throws {
            let pill = try XCTUnwrap(find("logout"))
            var link: Element?
            pill.forEachDescendant { if $0.style.onLink != nil { link = $0 } }
            let label = try XCTUnwrap(link)
            runtime.perform(action: try XCTUnwrap(label.style.onLink), on: label, arguments: [.string("")])
            _ = runtime.flush()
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

        func showRecovery(_ reason: ColdStartLockModel.Recovery = .deviceKeyUnavailable, retry: Bool) {
            model.logoutImpl = { [unowned self] in self.ran.append("reset") }
            model.quitImpl = { [unowned self] in self.ran.append("quit") }
            model.showRecovery(reason, retry: retry ? { [unowned self] in self.ran.append("retry") } : nil)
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
        XCTAssertEqual(fixture.started, 1)
        XCTAssertEqual(fixture.lock("recovery"), .null)
        XCTAssertNotNil(fixture.find("passcode"))
    }

    func testEachLinkButtonRunsTheViewActionByKind() throws {
        let fixture = Fixture(coldStart: true)
        try fixture.load()
        fixture.showRecovery(retry: true)
        XCTAssertEqual(fixture.lock("canRetry"), .bool(true))
        XCTAssertNil(fixture.find("passcode"))
        XCTAssertNil(fixture.find("logout"))
        try fixture.tap("action1")
        try fixture.tap("action0")
        try fixture.tap("retry")
        fixture.showRecovery(retry: false)
        XCTAssertEqual(fixture.lock("canRetry"), .bool(false))
        XCTAssertNil(fixture.find("retry"))
        try fixture.tap("action0")
        XCTAssertEqual(fixture.ran, ["quit", "reset", "retry", "reset"])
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
        fixture.model.setVerifying(true)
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
        let fixture = Fixture(coldStart: true)
        fixture.model.logoutImpl = { fixture.ran.append("reset") }
        try fixture.load()
        try fixture.activateLogoutLink()
        XCTAssertEqual(fixture.ran, ["reset"])
        fixture.model.showRecovery(.opening)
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
        XCTAssertEqual(fixture.lock("recovery"), .null)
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

    func testTheLogOutLinkStaysOverTheRecoveryPanelInAppLock() throws {
        let fixture = Fixture()
        try fixture.load()
        fixture.showRecovery(.deviceKeyMissing, retry: false)
        try fixture.activateLogoutLink()
        XCTAssertEqual(fixture.ran, ["reset"])
    }

    func testAnUnlockClosesTheScreenWithTrue() throws {
        let fixture = Fixture()
        try fixture.load()
        fixture.model.unlock()
        drainMainQueue()
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.calls, ["ui.done:true"])
    }

    func testTheQuestionOfTheLockStandsOverItAndOtherAlertsStayUnderIt() throws {
        let window = FeatureTestWindow(CGSize(width: 500, height: 500)), hooks = InputDataUIHooks.current, libraries = LoomTelegramLibraries.registry()
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        defer { if let hooks { InputDataUIHooks.install(hooks) } }
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        Logger.setSharedLogger(Logger(rootPath: logs, basePath: logs))
        let session = ColdStartLock(status: .wrongPasscode, passcode: .set, checkNextValue: { _ in .wrongPasscode }, retry: { .wrongPasscode }, passcodeState: { .set }, logoutImpl: { .single(false) })
        let lock = try XCTUnwrap(LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": session]))
        LoomScreens.present(lock, for: window, style: .overlay)
        showModalAlert(for: window, data: ModalAlertData(info: "other"), completion: { _ in })
        session.lockModel.logoutImpl()
        var places: [Int] = []
        for _ in 0..<100 where places.count < 3 || places.contains(-1) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            let views = window.contentHost?.subhosts ?? []
            places = LoomDocumentModal.presented.filter { $0.isPresented(in: window.native()) }.map { modal in views.firstIndex { $0 === modal.rootView.view } ?? -1 }
        }
        XCTAssertEqual(places, [1, 0, 2])
        XCTAssertEqual(LoomDocumentModal.presented.suffix(3).map { ($0.content as? LoomScreenModal)?.responderPriority }, [.supreme, .modal, .supreme])
        session.dismissQuestion?()
        lock.close()
    }
}
