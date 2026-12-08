import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class SetupEmailFlowTests: XCTestCase {
    private final class Harness {
        var events: [String] = []
        var sendAttempts: [(attempt: Int, email: String, update: (Value) -> Void)] = []
        var verifyAttempts: [(attempt: Int, update: (Value) -> Void)] = []
        var sendCancelled: [Int] = []
        var verifyCancelled: [Int] = []
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PasskeysUI/Sources/PasskeysUI/Loom/passkeys.setup_email.loom"), encoding: .utf8)
    }

    private func makeScreen(_ harness: Harness, hasPattern: Bool = false) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("loginEmail.isValid") { args in
            let email = args.first?.text ?? ""
            return .bool(email.contains("@") && email.contains(".") && !email.contains("://"))
        }
        libraries.implement("loginEmail.hasURLHostOrScheme") { args in
            guard let url = URL(string: args.first?.text ?? "") else { return .bool(false) }
            return .bool(url.host != nil || url.scheme != nil)
        }
        libraries.implementSource("loginEmail.sendCode") { args, _, update in
            let attempt = args[0].asInt ?? 0
            let email = args[1].text
            guard attempt > 0, !email.isEmpty else {
                update(.null)
                return {}
            }
            harness.events.append("send \(attempt) \(email)")
            harness.sendAttempts.append((attempt, email, update))
            return {
                harness.sendCancelled.append(attempt)
            }
        }
        libraries.implementSource("loginEmail.verifyCode") { args, _, update in
            let attempt = args[0].asInt ?? 0
            guard attempt > 0 else {
                update(.null)
                return {}
            }
            harness.events.append("verify \(attempt)")
            harness.verifyAttempts.append((attempt, update))
            return {
                harness.verifyCancelled.append(attempt)
            }
        }
        libraries.implementAction("loginEmail.trackCodeScreen") { _, _ in
            harness.events.append("trackCodeScreen")
        }
        libraries.implementAction("ui.shake") { args, _ in
            harness.events.append("shake \(args[0].text)")
        }
        libraries.implementAction("ui.focus") { args, _ in
            harness.events.append("focus \(args[0].text)")
        }
        libraries.implementAction("ui.toast") { args, _ in
            harness.events.append("toast \(args[0].text)")
        }
        libraries.implementAction("ui.done") { _, _ in
            harness.events.append("done")
        }

        let text = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let document = try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "LoginEmail.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Login.Next"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["titleState"], .string("titleKey"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("settings.privacy.login_email"))

        let runtime = LoomRuntime(document: document, initialState: ["hasPattern": .bool(hasPattern)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        _ = runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> Element? {
        func visit(_ element: Element) -> Element? {
            if match(element) { return element }
            for child in element.children {
                if let found = visit(child) { return found }
            }
            return nil
        }
        return visit(runtime.root)
    }

    private func emailField(_ runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(find(runtime) { $0.style.id == "email" })
    }

    private func codeControl(_ runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(find(runtime) { $0.style.id == "code" })
    }

    private func editEmail(_ runtime: LoomRuntime, _ value: String) throws {
        runtime.writeBinding(try emailField(runtime), .string(value))
        _ = runtime.flush()
    }

    private func submitEmail(_ runtime: LoomRuntime) throws {
        let field = try emailField(runtime)
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
    }

    private func sendCodeInput(_ runtime: LoomRuntime, _ payload: Value) throws {
        let control = try codeControl(runtime)
        guard case let .record(fields) = payload else { return }
        if fields["kind"] == .string("submit") {
            runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        } else {
            runtime.perform(action: try XCTUnwrap(control.style.onChange), on: control, arguments: [.record(["kind": .string("type"), "length": .int(1)])])
        }
        _ = runtime.flush()
    }

    private func button(_ title: String, _ enabled: Bool, _ destructive: Bool) -> Value {
        .record(["title": .string(title), "enabled": .bool(enabled), "destructive": .bool(destructive)])
    }

    private func enterCodeStage(_ runtime: LoomRuntime, _ harness: Harness, email: String = "first@example.test", length: Int = 6) throws {
        try editEmail(runtime, email)
        try submitEmail(runtime)
        let pending = try XCTUnwrap(harness.sendAttempts.last)
        pending.update(.record([
            "attempt": .int(pending.attempt),
            "status": .string("sent"),
            "email": .string(email),
            "length": .int(length),
        ]))
        _ = runtime.flush()
    }

    func testInitialTitleFollowsPatternAndInvalidEmailShakes() throws {
        let fresh = try makeScreen(Harness(), hasPattern: false)
        XCTAssertEqual(fresh.value(of: "titleKey"), .string("LoginEmail.Title"))
        XCTAssertEqual(fresh.value(of: "button"), button("Login.Next", true, false))
        XCTAssertEqual(try emailField(fresh).style.placeholder, "Email.Enter.Placeholder")
        XCTAssertNotNil(find(fresh) { $0.style.text == "LoginEmail.Description" })

        let changeHarness = Harness()
        let change = try makeScreen(changeHarness, hasPattern: true)
        XCTAssertEqual(change.value(of: "titleKey"), .string("Login.EnterNewEmailTitle"))

        try editEmail(change, "not-an-email")
        XCTAssertTrue(change.handle("primary"))
        _ = change.flush()
        XCTAssertEqual(change.value(of: "error"), .string("Email.InvalidEmailError"))
        XCTAssertNotNil(find(change) { $0.style.text == "Email.InvalidEmailError" })
        XCTAssertEqual(changeHarness.events, ["shake email"])
        XCTAssertTrue(changeHarness.sendAttempts.isEmpty)

        try editEmail(change, "valid@example.test")
        XCTAssertEqual(change.value(of: "error"), .string(""))
        XCTAssertNil(find(change) { $0.style.text == "Email.InvalidEmailError" })
    }

    func testRepeatedSubmitStartsOneSendAndDisablesPrimaryButton() throws {
        let harness = Harness()
        let runtime = try makeScreen(harness)
        try editEmail(runtime, "first@example.test")
        try submitEmail(runtime)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()

        XCTAssertEqual(harness.sendAttempts.count, 1)
        XCTAssertEqual(harness.events, ["send 1 first@example.test"])
        XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", false, false))
    }

    func testSendErrorsShowExpectedToastsAndAllowRetry() throws {
        let cases: [(String, String)] = [
            ("limitExceeded", "Login.FloodWait"),
            ("timeout", "Email.NetworkError"),
            ("invalidEmail", "Email.InvalidEmailError"),
            ("emailNotAllowed", "Email.EmailNotAllowedError"),
            ("generic", "UnknownError"),
        ]
        let harness = Harness()
        let runtime = try makeScreen(harness)
        try editEmail(runtime, "first@example.test")

        for (index, (status, expectedToast)) in cases.enumerated() {
            try submitEmail(runtime)
            let pending = try XCTUnwrap(harness.sendAttempts.last)
            XCTAssertEqual(pending.attempt, index + 1)
            XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", false, false))
            pending.update(.record(["attempt": .int(pending.attempt), "status": .string(status)]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", true, false))
            XCTAssertEqual(harness.events.last, "toast \(expectedToast)")
        }

        try submitEmail(runtime)
        let pending = try XCTUnwrap(harness.sendAttempts.last)
        pending.update(.record(["attempt": .int(pending.attempt), "status": .string("cancelled")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", true, false))
        XCTAssertEqual(harness.events.last, "send 6 first@example.test")
    }

    func testCodeStageTracksAnalyticsLocksOnVerifyAndIgnoresEditsWhileLocked() throws {
        let harness = Harness()
        let runtime = try makeScreen(harness, hasPattern: true)
        try enterCodeStage(runtime, harness)

        XCTAssertEqual(runtime.value(of: "stage"), .string("code"))
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("Login.Header.Code"))
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Cancel", true, true))
        XCTAssertEqual(try codeControl(runtime).kind, .codeField)
        XCTAssertEqual(try codeControl(runtime).style.columns, 6)
        XCTAssertFalse(try codeControl(runtime).style.disabled)
        XCTAssertNil(runtime.value(of: "code"))
        XCTAssertNil(try codeControl(runtime).style.binding)
        XCTAssertEqual(try codeControl(runtime).style.secretField, "loginEmail.code")
        XCTAssertEqual(harness.events, ["send 1 first@example.test", "trackCodeScreen", "focus code"])
        XCTAssertNotNil(find(runtime) { $0.style.text == "Login.EnterCodeNewEmailText" })

        try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("123456")]))
        XCTAssertTrue(try codeControl(runtime).style.disabled)

        let control = try codeControl(runtime)
        runtime.perform(action: try XCTUnwrap(control.style.onChange), on: control, arguments: [.record(["kind": .string("delete"), "length": .int(5)])])
        _ = runtime.flush()

        try sendCodeInput(runtime, .record(["kind": .string("edit")]))
        try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("123456")]))
        XCTAssertEqual(harness.verifyAttempts.count, 1)
        XCTAssertTrue(try codeControl(runtime).style.disabled)

        let firstVerify = try XCTUnwrap(harness.verifyAttempts.first)
        firstVerify.update(.record(["attempt": .int(firstVerify.attempt), "status": .string("cancelled")]))
        _ = runtime.flush()
        XCTAssertFalse(try codeControl(runtime).style.disabled)
        XCTAssertEqual(runtime.value(of: "error"), .string(""))

        try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("654321")]))
        XCTAssertEqual(harness.verifyAttempts.count, 2)
    }

    func testVerifyErrorsShakeAndShowInlineErrorAndSuccessClosesWithToast() throws {
        let cases: [(String, String)] = [
            ("limitExceeded", "Email.CodeFloodError"),
            ("invalidCode", "Email.InvalidCodeError"),
            ("codeExpired", "PHONE_CODE_EXPIRED"),
            ("timeout", "Email.NetworkError"),
            ("invalidEmailToken", "Email.InvalidEmailTokenError"),
            ("emailNotAllowed", "Email.EmailNotAllowedError"),
            ("generic", "Email.UnknownError"),
        ]
        let harness = Harness()
        let runtime = try makeScreen(harness)
        try enterCodeStage(runtime, harness)

        for (index, (status, expectedError)) in cases.enumerated() {
            try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("123456")]))
            let pending = try XCTUnwrap(harness.verifyAttempts.last)
            pending.update(.record(["attempt": .int(pending.attempt), "status": .string(status)]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "error"), .string(expectedError))
            XCTAssertNotNil(find(runtime) { $0.style.text == expectedError })
            XCTAssertEqual(harness.events.filter { $0 == "shake code" }.count, index + 1)
            XCTAssertFalse(try codeControl(runtime).style.disabled)
        }

        try sendCodeInput(runtime, .record(["kind": .string("edit")]))
        XCTAssertEqual(runtime.value(of: "error"), .string(""))

        try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("654321")]))
        let finalVerify = try XCTUnwrap(harness.verifyAttempts.last)
        finalVerify.update(.record(["attempt": .int(finalVerify.attempt), "status": .string("verified")]))
        _ = runtime.flush()
        XCTAssertEqual(Array(harness.events.suffix(2)), ["toast Login.EmailChanged", "done"])
    }

    func testReturningToEmailCancelsVerificationAndIgnoresLateSuccess() throws {
        let harness = Harness()
        let runtime = try makeScreen(harness, hasPattern: true)
        try enterCodeStage(runtime, harness)
        try sendCodeInput(runtime, .record(["kind": .string("submit"), "code": .string("123456")]))
        let firstVerify = try XCTUnwrap(harness.verifyAttempts.first)

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "stage"), .string("email"))
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("Login.EnterNewEmailTitle"))
        XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", true, false))
        XCTAssertEqual(runtime.value(of: "email"), .string("first@example.test"))
        XCTAssertTrue(harness.verifyCancelled.contains(firstVerify.attempt))

        try editEmail(runtime, "second@example.test")
        try submitEmail(runtime)
        firstVerify.update(.record(["attempt": .int(firstVerify.attempt), "status": .string("verified")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "stage"), .string("email"))
        XCTAssertEqual(runtime.value(of: "button"), button("Login.Next", false, false))
        XCTAssertFalse(harness.events.contains("done"))
        XCTAssertFalse(harness.events.contains("toast Login.EmailChanged"))
    }

    func testClosingCancelsInFlightSendAndIgnoresLateResponse() throws {
        let harness = Harness()
        let runtime = try makeScreen(harness)
        try editEmail(runtime, "first@example.test")
        try submitEmail(runtime)
        let pending = try XCTUnwrap(harness.sendAttempts.first)

        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertTrue(harness.sendCancelled.contains(pending.attempt))
        XCTAssertEqual(harness.events.last, "done")

        pending.update(.record([
            "attempt": .int(pending.attempt),
            "status": .string("sent"),
            "email": .string("first@example.test"),
            "length": .int(6),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "stage"), .string("email"))
        XCTAssertFalse(harness.events.contains("trackCodeScreen"))
    }
}
