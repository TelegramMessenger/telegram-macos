import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class ColdStartLockFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a full-window, non-closable lock: Escape and a click outside never close it (meta closable false); AppDelegate closes it when the profile opens",
        "the passcode field is secure; Return in it sends the typed passcode straight from the secret field to the lock and the submit button asks the field to submit (PasscodeLockView.checkPasscode): coldStartLock.submit() carries no passcode, which never enters a state slot, a binding or an action argument",
        "while a check runs the submit button spins, is disabled and reads Checking Passcode; the library ignores submits while verifying",
        "a wrong passcode shakes the field once per reject (on lockRejected), after the spinner has shown for at least a second (ColdStartLockModel.rejectPasscode, ColdStartLockModelTests)",
        "the passcode state focuses the field (apply .passcode makes the input first responder): on lockFocus",
        "closing the recovery panel empties the field (hideRecovery clears input.stringValue): the bridge clears the secret field on lockCleared",
        "the log out link (Passcode.Lost.Description) shows only in the passcode state and opens the Log Out and Erase confirmation: coldStartLock.logOut()",
        "opening, waiting, unavailable and unrecoverable states replace the field with the recovery panel: the explanation, the accent retry button only when the state offers a retry (coldStartLock.retry()), then the link buttons in order (Log Out and Reset…, Quit) each running its own action (coldStartLock.action(index))",
        "the background is TGUIKit BackgroundView with theme.controllerBackgroundMode, re-read on every theme change: the theme's chat wallpaper while the theme is bubbled (its gradient at its own phase 0, useSharedAnimationPhase = false), otherwise the flat chatBackground colour: coldStartLock.appearance() bubbled shows Wallpaper(phase: 0), not bubbled a Rect filled with emptyChatBackground (presentation.chatBackground)",
        "the state machine (initial ok shows Opening and retries asynchronously, device key backoff and the quiet deadline, passcodeState re-read after every non-ok result, erase only after a fresh failed recheck, the confirmation dismissed when the data opens, disappear cancelling recovery and verification) is the legacy controller's code moved into ColdStartLock and runs in ActualColdStartControllerTests (tools/tests/passcode-integration)",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?
    private var send: ((String, [Value]) -> Void)?
    private var appearance: ((Value) -> Void)?

    private func state(logout: Bool = true, verifying: Bool = false, recovery: String? = nil, canRetry: Bool = false, actions: [String] = []) -> Value {
        .record([
            "coldStart": .bool(true),
            "logout": .bool(logout),
            "touchId": .bool(false),
            "verifying": .bool(verifying),
            "recovery": recovery.map(Value.string) ?? .null,
            "canRetry": .bool(canRetry),
            "actions": .list(actions.map { .string($0) }),
        ])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PasscodeUI/Sources/PasscodeUI/Loom/passcode.coldstart.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("coldStartLock.state") { [unowned self] _, call, update in
            self.update = update
            self.send = call.send
            update(initial)
            return {}
        }
        libraries.implementSource("coldStartLock.appearance") { [unowned self] _, _, update in
            self.appearance = update
            update(.record(["bubbled": .bool(false)]))
            return {}
        }
        libraries.implementAction("coldStartLock.submit") { [unowned self] args, _ in self.calls.append("submit:\(args.count)") }
        libraries.implementAction("coldStartLock.retry") { [unowned self] _, _ in self.calls.append("retry") }
        libraries.implementAction("coldStartLock.action") { [unowned self] args, _ in self.calls.append("action:\(args.first?.asInt ?? -1)") }
        libraries.implementAction("coldStartLock.logOut") { [unowned self] _, _ in self.calls.append("logOut") }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.focus") { [unowned self] args, _ in self.calls.append("focus:" + (args.first?.text ?? "")) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("passcode.lock"))
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closable"], .bool(false))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["size"], .string("fixed"))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func push(_ runtime: LoomRuntime, _ value: Value) {
        update?(value)
        _ = runtime.flush()
    }

    private func emit(_ runtime: LoomRuntime, _ event: String) throws {
        try XCTUnwrap(send)(event, [])
        let delivered = expectation(description: event)
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        _ = runtime.flush()
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func images(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.image.isEmpty { out.append(e.style.image) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func setBubbled(_ runtime: LoomRuntime, _ bubbled: Bool) {
        appearance?(.record(["bubbled": .bool(bubbled)]))
        _ = runtime.flush()
    }

    func testTheBackgroundIsTheControllerBackgroundModeOfTheTheme() throws {
        let runtime = try makeRuntime(state())
        let flat = try XCTUnwrap(find(runtime, "background"))
        XCTAssertEqual(flat.style.background, .token("emptyChatBackground"))
        XCTAssertEqual(flat.style.gradient, .null)
        XCTAssertNil(find(runtime, "wallpaper"))
        XCTAssertNotNil(find(runtime, "passcode"))

        setBubbled(runtime, true)
        XCTAssertNil(find(runtime, "background"))
        let wallpaper = try XCTUnwrap(find(runtime, "wallpaper"))
        guard case let .record(gradient) = wallpaper.style.gradient else { return XCTFail("the wallpaper has no gradient record") }
        XCTAssertEqual(gradient["type"], .string("wallpaper"))
        XCTAssertEqual(gradient["phase"]?.asInt, 0)
        XCTAssertTrue(gradient["colors"] == nil || gradient["colors"] == .null)
        XCTAssertTrue((gradient["pattern"]?.text ?? "").isEmpty)
        XCTAssertNotNil(find(runtime, "passcode"))

        setBubbled(runtime, false)
        XCTAssertNil(find(runtime, "wallpaper"))
        XCTAssertEqual(find(runtime, "background")?.style.background, .token("emptyChatBackground"))
    }

    func testTheSubmitButtonAsksTheSecretFieldToSubmitWithoutAnyPasscode() throws {
        let runtime = try makeRuntime(state())
        let field = try XCTUnwrap(find(runtime, "passcode"))
        XCTAssertEqual(field.kind, .textField)
        XCTAssertTrue(field.style.secure)
        XCTAssertTrue(texts(runtime).contains("Passcode.EnterPasscodePlaceholder") || field.style.placeholder == "Passcode.EnterPasscodePlaceholder")
        XCTAssertTrue(images(runtime).contains("icon.passcodeLogin"))
        XCTAssertEqual(field.style.secretField, "coldStartLock.passcode")
        XCTAssertNil(field.style.binding)
        XCTAssertNil(field.style.onTap)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "code" })
        try tap(runtime, "submit")
        XCTAssertEqual(calls, ["submit:0"])
    }

    func testVerifyingSpinsAndDisablesTheSubmitButton() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(find(runtime, "submit")?.style.disabled, false)
        push(runtime, state(verifying: true))
        let submit = try XCTUnwrap(find(runtime, "submit"))
        XCTAssertTrue(submit.style.disabled)
        XCTAssertFalse(images(runtime).contains("icon.passcodeLogin"))
        var spinners = 0
        func visit(_ e: Element) { if e.kind == .spinner { spinners += 1 }; e.children.forEach(visit) }
        visit(submit)
        XCTAssertEqual(spinners, 1)
        push(runtime, state())
        XCTAssertEqual(find(runtime, "submit")?.style.disabled, false)
        XCTAssertTrue(images(runtime).contains("icon.passcodeLogin"))
    }

    func testEachRejectShakesTheFieldOnce() throws {
        let runtime = try makeRuntime(state())
        push(runtime, state(verifying: true))
        XCTAssertEqual(calls, [])
        try emit(runtime, "lockRejected")
        XCTAssertEqual(calls, ["shake:passcode"])
        push(runtime, state())
        XCTAssertEqual(calls, ["shake:passcode"])
        try emit(runtime, "lockRejected")
        XCTAssertEqual(calls, ["shake:passcode", "shake:passcode"])
    }

    func testThePasscodeStateFocusesTheField() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(calls, [])
        try emit(runtime, "lockFocus")
        XCTAssertEqual(calls, ["focus:passcode"])
        push(runtime, state())
        XCTAssertEqual(calls, ["focus:passcode"])
    }

    func testClosingTheRecoveryPanelEmptiesTheField() throws {
        let runtime = try makeRuntime(state())
        try emit(runtime, "lockCleared")
        XCTAssertEqual(calls, [])
        XCTAssertNil(runtime.value(of: "code"))
    }

    func testTheLogOutLinkShowsOnlyInThePasscodeState() throws {
        let runtime = try makeRuntime(state())
        let link = try XCTUnwrap(find(runtime, "logout"))
        XCTAssertEqual(link.style.text, "Passcode.Lost.Description")
        runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["logOut"])
        push(runtime, state(logout: false))
        XCTAssertNil(find(runtime, "logout"))
        XCTAssertNotNil(find(runtime, "passcode"))
    }

    func testRecoveryPanelReplacesTheFieldAndRunsItsButtons() throws {
        let runtime = try makeRuntime(state(logout: false, recovery: "opening", actions: ["quit"]))
        XCTAssertNil(find(runtime, "passcode"))
        XCTAssertNil(find(runtime, "logout"))
        XCTAssertNil(find(runtime, "retry"))
        XCTAssertEqual(find(runtime, "recovery")?.style.text, "ColdStart.Recovery.Opening")
        try tap(runtime, "action0")
        XCTAssertEqual(calls, ["action:0"])

        calls = []
        push(runtime, state(logout: false, recovery: "deviceKeyUnavailable", canRetry: true, actions: ["reset", "quit"]))
        XCTAssertEqual(find(runtime, "recovery")?.style.text, "ColdStart.PasslockController.KeyUnavailable")
        XCTAssertTrue(texts(runtime).contains("ColdStart.PasslockController.TryAgain"))
        let labels = texts(runtime)
        let reset = try XCTUnwrap(labels.firstIndex(of: "ColdStart.Recovery.Reset"))
        let quit = try XCTUnwrap(labels.firstIndex(of: "AppDelegate.Quit"))
        XCTAssertLessThan(reset, quit)
        try tap(runtime, "retry")
        try tap(runtime, "action0")
        try tap(runtime, "action1")
        XCTAssertEqual(calls, ["retry", "action:0", "action:1"])

        calls = []
        push(runtime, state(logout: false, recovery: "deviceKeyMissing", actions: ["reset", "quit"]))
        XCTAssertNil(find(runtime, "retry"))
        try tap(runtime, "action0")
        XCTAssertEqual(calls, ["action:0"])

        push(runtime, state())
        try emit(runtime, "lockFocus")
        XCTAssertNotNil(find(runtime, "passcode"))
        XCTAssertNil(find(runtime, "recovery"))
        XCTAssertEqual(Array(calls.suffix(1)), ["focus:passcode"])
    }
}
