import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class PasscodeLockFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a full-window opaque lock over every window (isFullScreen, containerBackground the theme background, shown with isOverlay: true): the host passes meta fullScreen = true",
        "its responder, Escape, Return and all-events handlers run at .supreme (responderPriority), so no other controller or modal takes its keys: the host passes meta priority = \"supreme\" and LoomModalController maps it",
        "handleAllEvents and handleEvents are true and shouldCloseAllTheSameModals is false (LoomModalController defaults, the host sets no meta single)",
        "Escape and a click outside never close it (closable false, escapeKeyAction .invoked): meta closable false",
        "the passcode field is secure; Return in it sends the typed passcode straight from the secret field to the lock and the submit button asks the field to submit (checkPasscode, returnKeyAction updateAndSetValue): coldStartLock.submit() carries no passcode",
        "while a check runs the submit button spins, is disabled and reads Checking Passcode; submits are ignored while verifying (ColdStartLockModel.submit)",
        "a wrong passcode shakes the field once per reject after the spinner showed for at least a second (rejectPasscode): on lockRejected",
        "a device key check that clears focuses the field again (makeFirstResponder(firstResponder())): on lockFocus",
        "closing the recovery panel empties the field (hideRecovery clears input.stringValue): the bridge clears the secret field on lockCleared",
        "the log out link (Passcode.Lost.Description) stays at the bottom in the passcode state and over the recovery panel (isLogoutVisible is never cleared); it opens the destructive Log Out and Erase confirmation, stops every check, logs out under a progress indicator and closes the lock 0.2 s later, or shows Erase Failed: coldStartLock.logOut()",
        "with Touch ID enabled the \"or\" divider and the Unlock with Touch ID button show under the field (TouchIdContainerView) and are hidden while the recovery panel shows; the button asks for Touch ID: coldStartLock.touchId()",
        "the \"or\" row is two horizontal one-point lines at the text's middle, 10 pt from the text and filling the 240 pt row (TouchIdContainerView.draw): VStack-wrapped dividers, never a bare Divider in the HStack, which the engine draws as a vertical bar as tall as the row",
        "Touch ID is asked once by itself when the window becomes key while Telegram is active (windowDidBecomeKey, touchIdCalled); a biometric failure falls back to the Mac password (deviceOwnerAuthentication) once",
        "an accepted passcode or Touch ID closes the lock with doneValue true (unlock): on lockUnlocked runs ui.done(true), and the host's onResult tells the caller only for true",
        "a missing, mismatched or damaged device key shows its explanation with no retry, a damaged encryption key and the waiting state add Try Again: the recovery panel with coldStartLock.retry()",
        "the device key check, the legacy challenge migration, PasscodeCredentialHooks.passcodeUnlocked and the generation guard are the legacy controller's code moved unchanged into PasscodeLock (ActualPasscodeControllerTests in tools/tests/passcode-integration)",
        "closing the lock cancels the device key retry and both checks (viewWillDisappear): the host's onClose runs PasscodeLock.disappear",
        "the lock fails closed: legacy always built the controller, so a window whose Loom lock can't be built still appends a signal that never reports unlocked (the window stays locked with its content hidden, APP-B2's Locked with no UI) instead of counting as unlocked",
        "the background is TGUIKit BackgroundView with theme.controllerBackgroundMode, re-read on every theme change: the theme's chat wallpaper while the theme is bubbled (its gradient at its own phase 0, useSharedAnimationPhase = false), otherwise the flat chatBackground colour: coldStartLock.appearance() bubbled shows Wallpaper(phase: 0), not bubbled a Rect filled with emptyChatBackground (presentation.chatBackground)",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?
    private var send: ((String, [Value]) -> Void)?
    private var appearance: ((Value) -> Void)?

    private static var root: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root
    }

    private func state(logout: Bool = true, touchId: Bool = false, verifying: Bool = false, recovery: String? = nil, canRetry: Bool = false) -> Value {
        .record([
            "coldStart": .bool(false),
            "logout": .bool(logout),
            "touchId": .bool(touchId),
            "verifying": .bool(verifying),
            "recovery": recovery.map(Value.string) ?? .null,
            "canRetry": .bool(canRetry),
            "actions": .list([]),
        ])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        let source = try String(contentsOf: PasscodeLockFlowTests.root.appendingPathComponent("packages/PasscodeUI/Sources/PasscodeUI/Loom/passcode.coldstart.loom"), encoding: .utf8)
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
        libraries.implementAction("coldStartLock.touchId") { [unowned self] _, _ in self.calls.append("touchId") }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.focus") { [unowned self] args, _ in self.calls.append("focus:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.done") { [unowned self] args, _ in self.calls.append("done:" + (args.first.map { "\($0)" } ?? "")) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closable"], .bool(false))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["analytics"], .string("passcode.lock"))
        XCTAssertNil(doc.meta["single"])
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

    private func source(_ path: String) throws -> String {
        try String(contentsOf: PasscodeLockFlowTests.root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheHostShowsAFullScreenLockWithTheSupremeKeyPriority() throws {
        let host = try source("packages/PasscodeUI/Sources/PasscodeUI/PasscodeLockLoomLibrary.swift")
        XCTAssertTrue(host.contains("[\"fullScreen\": .bool(true), \"priority\": .string(\"supreme\")]"))
        XCTAssertTrue(host.contains("LoomScreens.modal(\n            \"passcode.coldstart\""))
        XCTAssertTrue(host.contains("if result == .bool(true) {\n                    onUnlock()"))
        let screens = try source("packages/PasscodeUI/Sources/PasscodeUI/PasscodeLoomScreens.swift")
        XCTAssertTrue(screens.contains("registerScreen(\"passcode.coldstart\""))
        XCTAssertTrue(screens.contains("meta: PasscodeLockLoomLibrary.meta"))
        XCTAssertTrue(screens.contains("lock?.disappear()"))
        XCTAssertFalse(host.contains("\"single\""))
        let modal = try source("packages/InputDataUI/Sources/InputDataUI/LoomModalController.swift")
        XCTAssertTrue(modal.contains("open override var responderPriority: HandlerPriority { meta[\"priority\"]?.asString == \"supreme\" ? .supreme : super.responderPriority }"))
        let caller = try source("Telegram-Mac/account/SharedNotificationManager.swift")
        XCTAssertTrue(caller.contains("onUnlock: {\n                        unlocked.set(true)"))
        XCTAssertTrue(caller.contains("showModal(with: controller, for: context.window, isOverlay: true)"))
        XCTAssertTrue(caller.contains("signals.append(unlocked.get())"))
    }

    func testAWindowWhoseLockCantBeBuiltStaysLocked() throws {
        let caller = try source("Telegram-Mac/account/SharedNotificationManager.swift")
        XCTAssertTrue(caller.contains("}) else {\n                        Logger.shared.log(\"PasscodeLock\", \"the lock screen could not be loaded\")\n                        signals.append(.single(false))\n                        return\n                    }"))
        let trigger = try source("packages/PasscodeUI/Sources/PasscodeUI/PasscodeLockTrigger.swift")
        XCTAssertTrue(trigger.contains("return !unlockedByWindow.contains(true)"))
    }

    func testTouchIdIsAskedOnceWhenTheWindowBecomesKeyAndFallsBackToThePassword() throws {
        let lock = try source("packages/PasscodeUI/Sources/PasscodeUI/PasscodeLock.swift")
        XCTAssertTrue(lock.contains("addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main, using: { [weak self] notification in\n            guard let self, let window = self.window, notification.object as? NSWindow === window else { return }\n            self.windowDidBecomeKey()"))
        XCTAssertTrue(lock.contains("if NSApp.isActive, useTouchId, !touchIdCalled {\n            callTouchId()\n            touchIdCalled = true"))
        XCTAssertTrue(lock.contains("laContext.evaluatePolicy(tryAnotherWay ? .deviceOwnerAuthentication : .applicationPolicy, localizedReason: L.passcode.unlockTouchIdReason)"))
        XCTAssertTrue(lock.contains("} else if evaluateError != nil, !tryAnotherWay {\n                self?.callTouchId(tryAnotherWay: true)"))
        XCTAssertTrue(lock.contains("self?.legacyCheckDisposable.set(nil)\n                    self?.unlock()"))
        XCTAssertTrue(lock.contains("lockModel.touchIdImpl = { [weak self] in\n            self?.callTouchId()"))
        XCTAssertTrue(lock.contains("lockModel.isTouchIdVisible = useTouchId"))
    }

    func testClosingCancelsEveryCheckAndLogOutClosesWithoutUnlocking() throws {
        let lock = try source("packages/PasscodeUI/Sources/PasscodeUI/PasscodeLock.swift")
        XCTAssertTrue(lock.contains("func disappear() {\n        deviceKeyRecovery.cancel()\n        deviceKeyCheckDisposable.set(nil)\n        passcodeCheckGeneration &+= 1\n        legacyCheckDisposable.set(nil)\n        stopTouchIdObserver()\n    }"))
        XCTAssertTrue(lock.contains("verifyAlert(for: window, information: L.passcode.lockControllerEraseConfirmation, ok: L.passcode.lockControllerLogOutAndErase, isDestructive: true"))
        XCTAssertTrue(lock.contains("_ = showModalProgress(signal: self.logoutImpl(), for: window).start(next: { [weak self] loggedOut in\n                    if loggedOut {\n                        delay(0.2, closure: { [weak self] in\n                            self?.close()"))
        XCTAssertTrue(lock.contains("alert(for: window, info: L.passcode.lockControllerEraseFailed)"))
        XCTAssertTrue(lock.contains("private func close() {\n        closeImpl()\n    }"))
        XCTAssertTrue(lock.contains("PasscodeCredentialHooks.shared.passcodeUnlocked(passcode, encryption)\n        self.unlock()"))
        let library = try source("packages/PasscodeUI/Sources/PasscodeUI/ColdStartLockLoomLibrary.swift")
        XCTAssertTrue(library.contains("?.finish(.null)"))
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
        XCTAssertTrue(field.style.secure)
        XCTAssertEqual(field.style.secretField, "coldStartLock.passcode")
        XCTAssertNil(field.style.binding)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "code" })
        try tap(runtime, "submit")
        XCTAssertEqual(calls, ["submit:0"])
    }

    func testVerifyingSpinsAndDisablesTheSubmitButton() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(find(runtime, "submit")?.style.disabled, false)
        push(runtime, state(verifying: true))
        XCTAssertEqual(find(runtime, "submit")?.style.disabled, true)
        XCTAssertFalse(images(runtime).contains("icon.passcodeLogin"))
        push(runtime, state())
        XCTAssertEqual(find(runtime, "submit")?.style.disabled, false)
        XCTAssertTrue(images(runtime).contains("icon.passcodeLogin"))
    }

    func testRejectFocusAndClearReachTheField() throws {
        let runtime = try makeRuntime(state(verifying: true))
        try emit(runtime, "lockRejected")
        XCTAssertEqual(calls, ["shake:passcode"])
        try emit(runtime, "lockFocus")
        XCTAssertEqual(calls, ["shake:passcode", "focus:passcode"])
        try emit(runtime, "lockCleared")
        XCTAssertNil(runtime.value(of: "code"))
    }

    func testTouchIdShowsOnlyWhenEnabledAndOnlyWithTheField() throws {
        let runtime = try makeRuntime(state())
        XCTAssertNil(find(runtime, "touchId"))
        XCTAssertFalse(texts(runtime).contains("Passcode.Or"))
        push(runtime, state(touchId: true))
        XCTAssertTrue(texts(runtime).contains("Passcode.Or"))
        XCTAssertTrue(texts(runtime).contains("Passcode.UseTouchId"))
        XCTAssertTrue(images(runtime).contains("icon.passcodeTouchId"))
        XCTAssertNotNil(find(runtime, "passcode"))
        try tap(runtime, "touchId")
        XCTAssertEqual(calls, ["touchId"])
        push(runtime, state(touchId: true, recovery: "deviceKeyMissing"))
        XCTAssertNil(find(runtime, "touchId"))
        XCTAssertNil(find(runtime, "passcode"))
    }

    func testTheOrDividerIsTwoHorizontalHairlinesBesideTheText() throws {
        let runtime = try makeRuntime(state(touchId: true))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 900, height: 560))
        let leading = try XCTUnwrap(find(runtime, "orLeading")).frameInRoot
        let trailing = try XCTUnwrap(find(runtime, "orTrailing")).frameInRoot
        var orText: Element?
        func visit(_ e: Element) { if orText == nil { if e.style.text == "Passcode.Or" { orText = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        let text = try XCTUnwrap(orText).frameInRoot
        XCTAssertEqual(leading.height, 1)
        XCTAssertEqual(trailing.height, 1)
        XCTAssertEqual(leading.width, trailing.width, accuracy: 1)
        XCTAssertEqual(leading.width + trailing.width + text.width + 20, 240, accuracy: 1)
        XCTAssertEqual(leading.maxX + 10, text.minX, accuracy: 0.5)
        XCTAssertEqual(trailing.minX - 10, text.maxX, accuracy: 0.5)
        XCTAssertEqual(leading.midY, text.midY, accuracy: 1)
        XCTAssertEqual(trailing.minY, leading.minY)
    }

    func testAnUnlockClosesTheLockWithTrue() throws {
        let runtime = try makeRuntime(state(verifying: true))
        XCTAssertEqual(calls, [])
        try emit(runtime, "lockUnlocked")
        XCTAssertEqual(calls, ["done:\(Value.bool(true))"])
    }

    func testTheLogOutLinkStaysOverTheRecoveryPanel() throws {
        let runtime = try makeRuntime(state())
        let link = try XCTUnwrap(find(runtime, "logout"))
        XCTAssertEqual(link.style.text, "Passcode.Lost.Description")
        runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["logOut"])

        calls = []
        push(runtime, state(recovery: "deviceKeyMissing"))
        XCTAssertNil(find(runtime, "passcode"))
        XCTAssertNil(find(runtime, "retry"))
        XCTAssertEqual(find(runtime, "recovery")?.style.text, "Passcode.LockController.KeyMissing")
        let recoveryLink = try XCTUnwrap(find(runtime, "logout"))
        runtime.perform(action: try XCTUnwrap(recoveryLink.style.onLink), on: recoveryLink, arguments: [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["logOut"])
    }

    func testTheRecoveryPanelRetries() throws {
        let runtime = try makeRuntime(state(recovery: "damaged", canRetry: true))
        XCTAssertTrue(texts(runtime).contains("Passcode.LockController.TryAgain"))
        try tap(runtime, "retry")
        XCTAssertEqual(calls, ["retry"])
        push(runtime, state())
        XCTAssertNil(find(runtime, "recovery"))
        XCTAssertNotNil(find(runtime, "passcode"))
    }
}
