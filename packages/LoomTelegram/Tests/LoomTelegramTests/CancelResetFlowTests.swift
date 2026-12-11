import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class CancelResetFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.cancelreset.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private func code(_ length: Int, _ type: String, next: String, timeout: Int?, start: Double = 100) -> Value {
        let option: Value = next == "" ? .null : .int(next == "sms" ? 0 : next == "call" ? 1 : 2)
        return .record(["length": .int(length), "type": .string(type), "next": option,
                        "timeout": timeout.map(Value.int) ?? .null, "receivedAt": .double(start)])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void, (Int) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var tick: ((Value) -> Void)?
        libraries.implementSource("time.tick") { _, _, update in
            tick = update
            update(.int(0))
            return {}
        }
        libraries.implementAction("accountReset.requestNext") { _, _ in calls("requestNext") }
        libraries.implementSource("accountReset.code") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("accountReset.cancel") { args, _ in calls("cancel:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("ui.done") { _, _ in calls("done") }
        libraries.implementAction("ui.info") { args, _ in calls("info:" + args[0].text) }
        libraries.implementAction("ui.shake") { args, _ in calls("shake:" + args[0].text) }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "accountReset needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["button"]?.asString, "Modal.Send")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.account.reset_cancellation")
        let environment = DefaultEnvironment(strings: [
            "CancelResetAccount.TextSMS": "Someone asked to reset **%@**.",
            "CancelResetAccount.Success": "Cancelled for %@.",
            "Login.willCall": "Telegram will call you in %d:%@",
            "Login.willSendSms": "Sending you an SMS in %d:%@",
            "Login.PhoneDialed": "Telegram dialed your number",
            "Login.SendSmsIfNotReceivedAppCode": "Didn't get the code?",
            "TwoStepAuth.RecoveryCode": "Code",
            "TwoStepAuth.RecoveryCodeInvalid": "Invalid code.",
            "TwoStepAuth.RecoveryCodeExpired": "Code Expired",
            "TwoStepAuth.FloodError": "Too many attempts.",
            "TwoStepAuth.GenericError": "An error occurred.",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["phone": .string("+1 555 0100")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() }, { tick?(.int($0)); _ = runtime.flush() })
    }

    private func handle(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        _ = runtime.handle(name, args)
        _ = runtime.flush()
    }

    func testFooterFollowsTheCountdownAndTheNextOption() throws {
        var calls: [String] = []
        let (runtime, push, tick) = try make { calls.append($0) }
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.")
        push(code(5, "sms", next: "call", timeout: 90, start: 1))
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nTelegram will call you in 1:30")
        tick(25)
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nTelegram will call you in 1:05")
        XCTAssertEqual(calls, [])
        tick(90)
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nTelegram dialed your number")
        XCTAssertEqual(calls, ["requestNext"])
        tick(91)
        XCTAssertEqual(calls, ["requestNext"], "the next option is requested once per countdown")
        push(code(6, "call", next: "sms", timeout: 9, start: 2))
        tick(0)
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nSending you an SMS in 0:09")
        push(code(5, "otherSession", next: "sms", timeout: nil))
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nDidn't get the code?")
        push(code(5, "otherSession", next: "other", timeout: 30, start: 3))
        tick(0)
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.\n\nDidn't get the code?")
        push(code(5, "sms", next: "", timeout: nil))
        XCTAssertEqual(texts(runtime).last, "Someone asked to reset **+1 555 0100**.")
        XCTAssertEqual(calls, ["requestNext"])
    }

    func testAnOptionThatIsDueAtOnceAsksForTheNextOneOnce() throws {
        var calls: [String] = []
        let (_, push, _) = try make { calls.append($0) }
        push(code(5, "sms", next: "call", timeout: 0, start: 7))
        XCTAssertEqual(calls, ["requestNext"])
        push(code(5, "sms", next: "call", timeout: 0, start: 7))
        XCTAssertEqual(calls, ["requestNext"])
        push(code(5, "sms", next: "", timeout: 0, start: 8))
        XCTAssertEqual(calls, ["requestNext"], "no next option, nothing to request")
    }

    func testDigitsOnlyAndTheFullCodeSendsItself() throws {
        var calls: [String] = []
        let (runtime, push, _) = try make { calls.append($0) }
        push(code(5, "sms", next: "call", timeout: 90))
        let field = try XCTUnwrap(find(runtime) { $0.style.secretField == "accountReset.code" }.first)
        XCTAssertEqual(field.style.id, "code")
        XCTAssertNil(runtime.value(of: "code"), "the code never enters a state slot")
        handle(runtime, "input", [.string("code"), .int(3)])
        XCTAssertEqual(runtime.value(of: "codeLength")?.asInt, 3)
        XCTAssertEqual(calls, [])
        handle(runtime, "input", [.string("code"), .int(5)])
        XCTAssertEqual(calls, ["cancel:checked"])
        handle(runtime, "input", [.string("code"), .int(5)])
        XCTAssertEqual(calls, ["cancel:checked"], "no second request while checking")

        calls = []
        handle(runtime, "checked", [.string("invalidCode")])
        XCTAssertEqual(calls, ["shake:code"])
        XCTAssertTrue(texts(runtime).contains("Invalid code."))
        handle(runtime, "input", [.string("code"), .int(4)])
        XCTAssertFalse(texts(runtime).contains("Invalid code."), "typing clears the error")

        calls = []
        handle(runtime, "primary")
        XCTAssertEqual(calls, ["cancel:checked"], "Send checks whatever is in the field")
        calls = []
        handle(runtime, "checked", [.string("")])
        XCTAssertEqual(calls, ["done", "info:Cancelled for +1 555 0100."])
    }

    func testErrorsMapToTheLegacyTexts() throws {
        let (runtime, push, _) = try make { _ in }
        push(code(5, "sms", next: "", timeout: nil))
        for (error, text) in [("expired", "Code Expired"), ("limitExceeded", "Too many attempts."), ("generic", "An error occurred.")] {
            handle(runtime, "primary")
            handle(runtime, "checked", [.string(error)])
            XCTAssertTrue(texts(runtime).contains(text), error)
        }
    }

    func testReturnRespectsTheSendPreferenceAndDoesNotDuplicateRequests() throws {
        var calls: [String] = []
        let (runtime, push, _) = try make { calls.append($0) }
        push(code(5, "sms", next: "", timeout: nil))

        let codeReturn: [Value] = [.string("return"), .string("code")]
        handle(runtime, "input", [.string("code"), .int(3)])
        handle(runtime, "fieldKey", codeReturn + [.bool(false)])
        XCTAssertEqual(runtime.value(of: "codeLength")?.asInt, 3)
        XCTAssertTrue(calls.isEmpty)

        handle(runtime, "fieldKey", codeReturn + [.bool(true)])
        handle(runtime, "fieldKey", codeReturn + [.bool(true)])
        handle(runtime, "primary")
        XCTAssertEqual(calls, ["cancel:checked"])

        handle(runtime, "checked", [.string("invalidCode")])
        calls.removeAll()
        handle(runtime, "input", [.string("code"), .int(5)])
        handle(runtime, "fieldKey", codeReturn + [.bool(true)])
        XCTAssertEqual(calls, ["cancel:checked"])
    }
}
