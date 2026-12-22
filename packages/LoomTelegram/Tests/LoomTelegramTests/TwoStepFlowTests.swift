import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class TwoStepFlowTests: XCTestCase {
    private var calls: [String] = []
    private var replies: [String: (Value) -> Void] = [:]
    private var replies2: [String: (Value, Value) -> Void] = [:]

    private func libraries() -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let record: (String) -> ([Value], LoomCall) -> Void = { [unowned self] name in
            return { args, call in
                self.calls.append(([name] + args.dropFirst().map { $0.text }).joined(separator: " "))
                let event = args.first?.text ?? ""
                self.replies[name] = { call.send(event, [$0]) }
                self.replies2[name] = { call.send(event, [$0, $1]) }
            }
        }
        for name in ["configuration", "check", "confirmEmail", "disable", "abort", "recoveryCode", "recover", "reset", "declineReset", "forgetNew", "holdPassword", "matchPassword", "setPassword", "setEmail"] {
            libraries.implementAction("account.twoStep" + name.prefix(1).uppercased() + name.dropFirst(), record(name))
        }
        libraries.implementAction("ui.publish") { [unowned self] values, _ in
            guard case let .list(args) = values.first else { return XCTFail("Expected a navigation request") }
            var line = "show " + args[0].text + " root=\(args[2].isTruthy) animated=\(args[3].isTruthy)"
            if args.count > 4, args[4] != .null { line += " title=" + args[4].text }
            if args.count > 5, args[5] != .null { line += " analytics=" + args[5].text }
            self.calls.append(line)
            self.shown.append(args[1])
        }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.beep") { [unowned self] _, _ in self.calls.append("beep") }
        libraries.implementAction("ui.success") { [unowned self] _, _ in self.calls.append("success") }
        libraries.implementAction("ui.info") { [unowned self] args, _ in self.calls.append("info " + args[0].text) }
        libraries.implementAction("ui.toast") { [unowned self] args, _ in self.calls.append("toast " + args[0].text) }
        libraries.implementAction("ui.confirm") { [unowned self] args, call in
            let title = args.count > 1 && args[1] != .null ? args[1].text : "<app>"
            let cancel = args.count > 5 ? " cancel=" + args[5].text : ""
            self.calls.append("confirm " + title + cancel)
            let event = args[0].text
            self.confirm = { call.send(event, []) }
        }
        return libraries
    }

    private var shown: [Value] = []

    private func field(_ value: Value?, _ name: String) -> Value? {
        guard case let .record(r)? = value else { return nil }
        return r[name]
    }

    private func fields(_ value: Value?) -> [String: Value] {
        guard case let .record(r)? = value else { return [:] }
        return r.dictionary
    }
    private var confirm: (() -> Void)?

    private func runtime(_ file: String, _ state: [String: Value], _ libraries: LoomLibraries) throws -> LoomRuntime {
        let url = featureLoomFile("SettingsUI/Sources/SettingsUI/Loom/\(file).loom")
        XCTAssertThrowsError(try compileFeatureLoom(url, libraries: libraries, trust: .user), "twoStep needs app trust")
        let doc = try Document(data: compileFeatureLoom(url, libraries: libraries).encoded())
        XCTAssertEqual(doc.meta["doneState"]?.asString, "bar")
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        if file == "settings.twostep" {
            XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.privacy.two_step")
        }
        return LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
    }

    private func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    private func bar(_ runtime: LoomRuntime) -> String {
        guard case let .record(r)? = runtime.value(of: "bar") else { return "-" }
        if r["hidden"]?.isTruthy == true { return "hidden" }
        if r["loading"]?.isTruthy == true { return "loading" }
        return (r["title"]?.text ?? "") + (r["enabled"]?.isTruthy == true ? " on" : " off")
    }

    private func config(set: Bool, hint: String = "", email: Bool = false, secure: Bool = false, resetAt: Int = 0, pending: Bool = false, pattern: String = "", length: Int = 0) -> Value {
        if set {
            return .record(["set": true, "hint": .string(hint), "hasRecoveryEmail": .bool(email), "hasSecureValues": .bool(secure), "resetAt": .int(resetAt)])
        }
        return .record(["set": false, "pendingEmail": pending ? .record(["pattern": .string(pattern), "codeLength": .int(length)]) : .null])
    }

    func testCharacterCountersFollowEachInputsLimit() throws {
        let longValue = Value.string(String(repeating: "1", count: 170))
        let longLength = Value.int(170)
        func check(_ screen: String, _ state: [String: Value], limit: Int, counter: Bool) throws {
            let runtime = try runtime(screen, state, libraries())
            _ = runtime.flush()
            var field: Element?
            var hasCounter = false
            runtime.root.forEachDescendant { element in
                if element.kind == .textField { field = element }
                if element.kind == .text && element.style.text == "85" { hasCounter = true }
            }
            XCTAssertEqual(field?.style.limit, limit, screen)
            XCTAssertEqual(hasCounter, counter, screen)
        }

        try check("settings.twostep", ["config": config(set: true), "pwdLength": longLength], limit: 0, counter: true)
        try check("settings.twostep", ["config": config(set: false, pending: true), "code": longValue], limit: 0, counter: true)
        try check("settings.twostep", ["config": config(set: false, pending: true, length: 6), "code": longValue], limit: 6, counter: false)
        for stage in ["entry", "reentry"] {
            try check("settings.twostep.entry", ["stage": .string(stage), "valueLength": longLength], limit: 0, counter: true)
        }
        for stage in ["hint", "email", "code"] {
            try check("settings.twostep.entry", ["stage": .string(stage), "value": longValue], limit: 0, counter: true)
        }
        try check("settings.twostep.entry", ["stage": .string("code"), "codeLength": .int(6), "value": longValue], limit: 6, counter: false)
        try check("settings.twostep.reset", ["code": longValue], limit: 0, counter: true)
    }

    func testUnlockLoadsChecksThePasswordAndOpensManage() throws {
        let runtime = try runtime("settings.twostep", [:], libraries())
        XCTAssertEqual(runtime.value(of: "analytics"), nil)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(calls, ["configuration"])
        XCTAssertEqual(bar(runtime), "hidden")
        replies["configuration"]?(config(set: true, hint: "cat", email: true))
        drain()
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "shake password")
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(6)]))
        XCTAssertEqual(runtime.value(of: "pwdLength"), .int(6))
        XCTAssertNil(runtime.value(of: "pwd"))
        XCTAssertNil(runtime.value(of: "password"))
        XCTAssertEqual(bar(runtime), "Navigation.Done on")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "check")
        XCTAssertEqual(bar(runtime), "loading")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "beep")
        replies["check"]?(.record(["error": .string("invalidPassword")]))
        drain()
        XCTAssertEqual(calls.last, "shake password")
        XCTAssertEqual(runtime.value(of: "error"), .string("TwoStepAuth.InvalidPasswordError"))
        XCTAssertTrue(runtime.handle("input", [.string("password"), .int(6)]))
        XCTAssertEqual(runtime.value(of: "error"), .string(""))
        XCTAssertTrue(runtime.handle("done"))
        replies["check"]?(.record(["error": .string(""), "email": .string("a@b.c"), "hasSecureValues": .bool(true), "pendingEmail": .null]))
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep root=true animated=true")
        XCTAssertEqual(shown.last, .record(["mode": .string("manage"), "emailSet": .bool(true), "pending": .bool(false), "pendingPattern": .string(""), "pendingCodeLength": .int(0), "hasSecureValues": .bool(true)]))
    }

    func testForgotWithoutEmailResetsAndOffersANewPassword() throws {
        let runtime = try runtime("settings.twostep", ["config": config(set: true)], libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        XCTAssertTrue(runtime.handle("link", [.string("forgot")]))
        XCTAssertEqual(calls.last, "confirm TwoStepAuth.Error.HaventEmail.ResetHeader")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "reset")
        XCTAssertEqual(bar(runtime), "loading")
        XCTAssertTrue(runtime.handle("link", [.string("forgot")]))
        XCTAssertTrue(runtime.handle("forgotConfirmed"))
        XCTAssertTrue(runtime.handle("link", [.string("reset")]))
        drain()
        XCTAssertEqual(calls.filter { $0 == "reset" || $0.hasPrefix("confirm") }, ["confirm TwoStepAuth.Error.HaventEmail.ResetHeader", "reset"])
        replies["reset"]?(.record(["result": .string("waiting"), "at": .int(Int(Date().timeIntervalSince1970) + 3 * 86400 + 30)]))
        drain()
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        guard case let .record(c)? = runtime.value(of: "config") else { return XCTFail() }
        XCTAssertGreaterThan(c["resetAt"]?.asInt ?? 0, 0)
        XCTAssertTrue(runtime.handle("link", [.string("reset")]))
        XCTAssertEqual(calls.last, "confirm TwoStepAuth.CancelReset.Confirm cancel=Alert.NO")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "declineReset")
        XCTAssertEqual(bar(runtime), "loading")
        XCTAssertTrue(runtime.handle("link", [.string("reset")]))
        XCTAssertTrue(runtime.handle("cancelResetConfirmed"))
        drain()
        XCTAssertEqual(calls.last, "declineReset")
        XCTAssertEqual(calls.filter { $0 == "declineReset" }.count, 1)
        replies["declineReset"]?(config(set: true))
        drain()
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        guard case let .record(declined)? = runtime.value(of: "config") else { return XCTFail() }
        XCTAssertEqual(declined["resetAt"], .int(0))
        XCTAssertTrue(runtime.handle("link", [.string("forgot")]))
        confirm?()
        drain()
        XCTAssertEqual(bar(runtime), "loading")
        replies["reset"]?(.record(["result": .string("limit"), "at": .int(100)]))
        drain()
        XCTAssertEqual(calls.last, "info TwoStepAuth.UnableToReset")
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        replies["reset"]?(.record(["result": .string("done"), "at": .int(0)]))
        drain()
        XCTAssertEqual(calls.last, "confirm TwoStepAuth.ResetSuccess.Header cancel=Alert.NO")
        guard case let .record(n)? = runtime.value(of: "config") else { return XCTFail() }
        XCTAssertEqual(n["set"], .bool(false))
        XCTAssertEqual(bar(runtime), "hidden")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=true animated=true title=TwoStepAuth.SetupPasswordTitle")
    }

    func testForgotWithEmailSendsACodeAndOpensRecovery() throws {
        let runtime = try runtime("settings.twostep", ["config": config(set: true, email: true)], libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertTrue(runtime.handle("link", [.string("forgot")]))
        XCTAssertEqual(calls.last, "recoveryCode")
        XCTAssertEqual(bar(runtime), "loading")
        replies2["recoveryCode"]?(.string(""), .string("a***@b.c"))
        drain()
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        XCTAssertEqual(calls.last, "show settings.twostep.reset root=false animated=true")
        XCTAssertEqual(shown.last, .record(["pattern": .string("a***@b.c")]))
        XCTAssertTrue(runtime.handle("link", [.string("forgot")]))
        replies2["recoveryCode"]?(.string("generic"), .string(""))
        drain()
        XCTAssertEqual(calls.last, "info TwoStepAuth.AnError")
    }

    func testPendingEmailCodeConfirmsOrAborts() throws {
        let runtime = try runtime("settings.twostep", ["config": config(set: false, pending: true, pattern: "a**b**@c.d", length: 6)], libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        XCTAssertTrue(runtime.handle("input", [.string("code"), .string("12a3")]))
        XCTAssertEqual(runtime.value(of: "code"), .string("123"))
        XCTAssertEqual(bar(runtime), "Navigation.Done on")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "confirmEmail 123")
        replies["confirmEmail"]?(.string("flood"))
        drain()
        XCTAssertEqual(runtime.value(of: "error"), .string("TwoStepAuth.FloodError"))
        XCTAssertEqual(calls.last, "shake code")
        XCTAssertTrue(runtime.handle("done"))
        replies["confirmEmail"]?(.string(""))
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep root=true animated=true analytics=settings.privacy.two_step.password")
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(calls.last, "abort")
        XCTAssertEqual(bar(runtime), "loading")
        replies["abort"]?(.string("generic"))
        drain()
        XCTAssertEqual(calls.last, "info UnknownError")
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
    }

    func testManageRowsOpenTheEntryStagesAndDisable() throws {
        let state: [String: Value] = ["mode": .string("manage"), "emailSet": .bool(true), "pending": .bool(true), "pendingPattern": .string("x@y.z"), "pendingCodeLength": .int(5), "hasSecureValues": .bool(true)]
        let runtime = try runtime("settings.twostep", state, libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(calls, ["forgetNew"])
        XCTAssertEqual(bar(runtime), "hidden")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls, ["forgetNew"])
        XCTAssertTrue(runtime.handle("open", [.string("change")]))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.ChangePassword")
        XCTAssertEqual(field(shown.last, "mode"), .string("change"))
        XCTAssertNil(field(shown.last, "current"))
        XCTAssertNil(field(shown.last, "password"))
        XCTAssertTrue(runtime.handle("open", [.string("email")]))
        XCTAssertEqual(field(shown.last, "stage"), .string("email"))
        XCTAssertEqual(field(shown.last, "change"), .bool(true))
        XCTAssertTrue(runtime.handle("open", [.string("enterCode")]))
        XCTAssertEqual(field(shown.last, "codeLength"), .int(5))
        XCTAssertEqual(field(shown.last, "pattern"), .string("x@y.z"))
        XCTAssertTrue(runtime.handle("open", [.string("remove")]))
        XCTAssertEqual(calls.last, "confirm <app>")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "disable")
        XCTAssertEqual(bar(runtime), "loading")
        XCTAssertTrue(runtime.handle("open", [.string("change")]))
        XCTAssertEqual(calls.last, "beep")
        replies["disable"]?(.string(""))
        drain()
        XCTAssertEqual(Array(calls.suffix(2)), ["show settings.twostep root=true animated=true", "success"])
        XCTAssertEqual(bar(runtime), "hidden")
    }

    func testNotSetOpensSetup() throws {
        let runtime = try runtime("settings.twostep", ["config": config(set: false)], libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(bar(runtime), "hidden")
        XCTAssertTrue(runtime.handle("open", [.string("setPassword")]))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupPasswordTitle")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupPasswordTitle")
        XCTAssertEqual(shown.last, .record(["mode": .string("setup"), "stage": .string("entry")]))
    }

    func testSetupStagesPushAndSave() throws {
        let libraries = libraries()
        let entry = try runtime("settings.twostep.entry", ["mode": .string("setup"), "stage": .string("entry")], libraries)
        XCTAssertTrue(entry.handle("appear"))
        XCTAssertEqual(bar(entry), "Navigation.Next off")
        XCTAssertTrue(entry.handle("done"))
        XCTAssertEqual(calls, ["forgetNew"])
        XCTAssertTrue(entry.handle("input", [.string("value"), .int(4)]))
        XCTAssertEqual(entry.value(of: "valueLength"), .int(4))
        XCTAssertEqual(entry.value(of: "value"), .string(""))
        XCTAssertEqual(bar(entry), "Navigation.Next on")
        XCTAssertTrue(entry.handle("done"))
        XCTAssertEqual(Array(calls.suffix(2)), ["holdPassword", "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupPasswordTitle"])
        XCTAssertNil(field(shown.last, "first"))
        XCTAssertNil(field(shown.last, "password"))
        XCTAssertNil(field(shown.last, "current"))

        let reentry = try runtime("settings.twostep.entry", fields(shown.last), libraries)
        XCTAssertTrue(reentry.handle("appear"))
        XCTAssertEqual(bar(reentry), "Navigation.Next off")
        XCTAssertTrue(reentry.handle("done"))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupPasswordTitle")
        XCTAssertTrue(reentry.handle("input", [.string("value"), .int(4)]))
        XCTAssertTrue(reentry.handle("done"))
        XCTAssertEqual(calls.last, "matchPassword")
        replies["matchPassword"]?(.bool(false))
        drain()
        XCTAssertEqual(calls.last, "shake value")
        XCTAssertEqual(reentry.value(of: "error"), .string("TwoStepAuth.SetupPasswordConfirmFailed"))
        XCTAssertTrue(reentry.handle("input", [.string("value"), .int(4)]))
        XCTAssertEqual(reentry.value(of: "error"), .string(""))
        XCTAssertTrue(reentry.handle("done"))
        replies["matchPassword"]?(.bool(true))
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupHintTitle")
        XCTAssertNil(field(shown.last, "password"))

        let hint = try runtime("settings.twostep.entry", fields(shown.last), libraries)
        XCTAssertTrue(hint.handle("appear"))
        XCTAssertEqual(bar(hint), "TwoStep.AuthEmailSkip on")
        hint.set("value", .string("h"))
        XCTAssertTrue(hint.handle("input", [.string("value"), .string("h")]))
        XCTAssertEqual(bar(hint), "Navigation.Next on")
        XCTAssertTrue(hint.handle("done"))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupEmailTitle")
        XCTAssertEqual(field(shown.last, "hint"), .string("h"))

        let email = try runtime("settings.twostep.entry", fields(shown.last), libraries)
        XCTAssertTrue(email.handle("appear"))
        XCTAssertEqual(bar(email), "TwoStep.AuthEmailSkip on")
        XCTAssertTrue(email.handle("done"))
        XCTAssertEqual(calls.last, "confirm <app>")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "setPassword false h ")
        XCTAssertEqual(bar(email), "loading")
        replies["setPassword"]?(.record(["error": .string("invalidEmail")]))
        drain()
        XCTAssertEqual(calls.last, "shake value")
        email.set("value", .string("me@x.y"))
        XCTAssertTrue(email.handle("input", [.string("value"), .string("me@x.y")]))
        XCTAssertTrue(email.handle("done"))
        XCTAssertEqual(calls.last, "setPassword false h me@x.y")
        replies["setPassword"]?(.record(["error": .string(""), "result": .string("password"), "pendingEmail": .record(["pattern": "", "codeLength": 6])]))
        drain()
        XCTAssertEqual(Array(calls.suffix(2)), ["show settings.twostep root=true animated=false", "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupEmailTitle"])
        XCTAssertEqual(field(shown[shown.count - 2], "pendingPattern"), .string("me@x.y"))
        XCTAssertEqual(field(shown.last, "codeLength"), .int(6))
        XCTAssertNil(field(shown.last, "current"))

        let code = try runtime("settings.twostep.entry", fields(shown.last), libraries)
        XCTAssertTrue(code.handle("appear"))
        XCTAssertEqual(bar(code), "Navigation.Next off")
        XCTAssertTrue(code.handle("input", [.string("value"), .string("12345")]))
        XCTAssertEqual(calls.last, "show settings.twostep.entry root=false animated=true title=TwoStepAuth.SetupEmailTitle")
        XCTAssertTrue(code.handle("input", [.string("value"), .string("12345x6")]))
        XCTAssertEqual(code.value(of: "value"), .string("123456"))
        XCTAssertEqual(calls.last, "confirmEmail 123456")
        XCTAssertTrue(code.handle("input", [.string("value"), .string("123456x")]))
        XCTAssertEqual(calls.last, "confirmEmail 123456")
        replies["confirmEmail"]?(.string("expired"))
        drain()
        XCTAssertEqual(code.value(of: "error"), .string("TwoStepAuth.RecoveryCodeExpired"))
        XCTAssertTrue(code.handle("done"))
        replies["confirmEmail"]?(.string(""))
        drain()
        XCTAssertEqual(Array(calls.suffix(2)), ["show settings.twostep root=true animated=true", "success"])
        XCTAssertEqual(field(shown.last, "emailSet"), .bool(true))
        XCTAssertNil(field(shown.last, "password"))
    }

    func testChangeSavesAtTheHintAndSetupEmailNeedsAnAddress() throws {
        let libraries = libraries()
        let hint = try runtime("settings.twostep.entry", ["mode": .string("change"), "stage": .string("hint"), "hasSecureValues": .bool(true)], libraries)
        XCTAssertTrue(hint.handle("appear"))
        XCTAssertTrue(hint.handle("done"))
        XCTAssertEqual(calls.last, "setPassword true  ")
        replies["setPassword"]?(.record(["error": .string("generic")]))
        drain()
        XCTAssertEqual(calls.last, "info TwoStepAuth.Error.Generic")
        XCTAssertTrue(hint.handle("done"))
        replies["setPassword"]?(.record(["error": .string(""), "result": .string("password"), "pendingEmail": .null]))
        drain()
        XCTAssertEqual(Array(calls.suffix(2)), ["show settings.twostep root=true animated=true", "success"])
        XCTAssertEqual(field(shown.last, "hasSecureValues"), .bool(true))
        XCTAssertEqual(field(shown.last, "emailSet"), .bool(false))
        let withEmail = try runtime("settings.twostep.entry", ["mode": .string("change"), "stage": .string("hint"), "change": .bool(true)], libraries)
        XCTAssertTrue(withEmail.handle("done"))
        replies["setPassword"]?(.record(["error": .string(""), "result": .string("password"), "pendingEmail": .null]))
        drain()
        XCTAssertEqual(field(shown.last, "emailSet"), .bool(true))

        let email = try runtime("settings.twostep.entry", ["mode": .string("setupEmail"), "stage": .string("email"), "change": .bool(true)], libraries)
        XCTAssertTrue(email.handle("appear"))
        XCTAssertEqual(bar(email), "Navigation.Next off")
        XCTAssertTrue(email.handle("done"))
        XCTAssertEqual(calls.last, "shake value")
        email.set("value", .string("a@b.c"))
        XCTAssertTrue(email.handle("input", [.string("value"), .string("a@b.c")]))
        XCTAssertTrue(email.handle("done"))
        XCTAssertEqual(calls.last, "setEmail a@b.c")
        replies["setEmail"]?(.record(["error": .string("generic")]))
        drain()
        XCTAssertEqual(email.value(of: "error"), .string("TwoStepAuth.Error.Generic"))
        XCTAssertTrue(email.handle("done"))
        replies["setEmail"]?(.record(["error": .string(""), "result": .string("password"), "pendingEmail": .null]))
        drain()
        XCTAssertEqual(field(shown.last, "emailSet"), .bool(true))
    }

    func testRecoveryCodeScreen() throws {
        let runtime = try runtime("settings.twostep.reset", ["pattern": .string("a***@b.c")], libraries())
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(bar(runtime), "Navigation.Done off")
        XCTAssertTrue(runtime.handle("input", [.string("code"), .string("1x2")]))
        XCTAssertEqual(runtime.value(of: "code"), .string("12"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.last, "recover 12")
        XCTAssertEqual(bar(runtime), "loading")
        replies["recover"]?(.string("expired"))
        drain()
        XCTAssertEqual(runtime.value(of: "error"), .string("TwoStepAuth.RecoveryCodeExpired"))
        XCTAssertEqual(calls.last, "shake code")
        XCTAssertTrue(runtime.handle("done"))
        replies["recover"]?(.string(""))
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep root=true animated=true")
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(calls.last, "confirm TwoStepAuth.ResetSuccess.Header")
        confirm?()
        drain()
        XCTAssertEqual(calls.last, "reset")
        replies["reset"]?(.record(["result": .string("limit"), "at": .int(1765803600)]))
        drain()
        XCTAssertEqual(calls.last, "toast TwoStepAuth.FloodError (Time.PreciseDate_m12)")
        replies["reset"]?(.record(["result": .string("waiting"), "at": .int(5)]))
        drain()
        XCTAssertEqual(calls.last, "show settings.twostep root=true animated=true")
    }
}
