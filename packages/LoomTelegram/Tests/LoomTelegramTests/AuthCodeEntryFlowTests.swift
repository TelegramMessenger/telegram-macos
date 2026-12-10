import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram
@testable import LoomUI

final class AuthCodeEntryFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a complete code (CodeEntryControl takeNext) calls takeNext(code) straight from the secret CodeField (AuthSecretFieldTests): authCode.submit() only asks the field to submit, so the code never enters a state slot, a binding or an action argument",
        "typing or pasting a digit (CodeEntryControl takeError) calls takeError: authCode.edit(); Delete doesn't",
        "Next runs control.invoke() for every kind but fragment: a full code submits, a short one shakes the first empty cell (ui.shake(code, true)); fragment opens the Fragment url (Login.Next.Fragment)",
        "the step's view re-entering the window clears the code (restartsOnAppear moveToStart)",
        "locked: the code field is locked and Next is grey and inactive",
        "the code field has the code type's length",
        "header Login.New.Code.EnterCode for a code sent to the app, Login.New.Code.EnterSms otherwise",
        "explanation per kind: SmsInfo / CallInfo / CodeInfo / FragmentInfo with the formatted number, Email with the pattern (no bold)",
        "the explanation's empty link ([Edit]()) calls takeEdit: authCode.changeNumber(); any other link opens externally",
        "error limitExceeded / invalidCode / generic or codeExpired / invalidEmailToken / invalidEmailAddress: Login.FloodWait / PHONE_CODE_INVALID / PHONE_CODE_EXPIRED / PHONE_CODE_INVALID / AuthEmailSetup.ErrorEmailNotAllowed; the field shakes and clears",
        "the line under the step counts down Login.willCall / Login.willSendSms (m:ss) for the next type, then Login.PhoneDialed for a call",
        "a code sent to the app shows Login.SendSmsIfNotReceivedAppCode, grey while counting and link-coloured after, and a click calls takeResend: authCode.resend()",
        "a next type without a timeout shows Login.SendSmsIfNotReceivedAppCode",
        "applyExternalLoginCode fills in a code delivered from outside straight into the secret CodeField, focuses it and submits unless locked (AuthSecretFieldTests): the code is never in the state record",
        "pirate_flag animation for fragment, code_note otherwise",
        "server calls (authorizeWithCode, verifyLoginEmailSetup, resendAuthorizationCode, the state reset on Edit) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(kind: String = "sms", length: Int = 5, locked: Bool = false, error: String? = nil, errorRevision: Int? = nil, nextType: String? = nil, timeout: Int? = nil, countdownStart: Double = 100.75) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": error.map(Value.string) ?? .null, "errorRevision": .int(errorRevision ?? (error == nil ? 0 : 1)), "kind": .string(kind), "length": .int(length), "number": .string("+1 555 123 4567"), "emailPattern": .string("a***@example.com"), "fragmentUrl": .string("https://fragment.com/number"), "nextType": nextType.map(Value.string) ?? .null, "countdownStart": .double(countdownStart), "timeout": timeout.map(Value.int) ?? .null])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.code.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("authCode.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementAction("authCode.submit") { [unowned self] args, _ in self.calls.append("submit:\(args.count)") }
        libraries.implementAction("authCode.clear") { [unowned self] _, _ in self.calls.append("clear") }
        libraries.implementAction("authCode.edit") { [unowned self] _, _ in self.calls.append("edit") }
        libraries.implementAction("authCode.changeNumber") { [unowned self] _, _ in self.calls.append("changeNumber") }
        libraries.implementAction("authCode.resend") { [unowned self] _, _ in self.calls.append("resend") }
        libraries.implementAction("authCode.openLink") { [unowned self] args, _ in self.calls.append("open:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake:" + args[0].text + (args.count > 1 && args[1].isTruthy ? ":silent" : "")) }
        libraries.implementAction("ui.focus") { [unowned self] args, _ in self.calls.append("focus:" + args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.code"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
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

    private func type(_ runtime: LoomRuntime, length: Int, kind: String = "type") throws {
        let field = try XCTUnwrap(find(runtime, "code"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string(kind), "length": .int(length)])])
        _ = runtime.flush()
    }

    func testCodeEventsReachTheFlowWithoutTheCode() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, length: 1)
        try type(runtime, length: 0, kind: "delete")
        try type(runtime, length: 5, kind: "paste")
        XCTAssertEqual(calls, ["edit", "edit"])
    }

    func testTheCodeFieldIsASecretFieldWithoutAnyStateSlotOrBinding() throws {
        let runtime = try makeRuntime(state())
        let field = try XCTUnwrap(find(runtime, "code"))
        XCTAssertEqual(field.style.secretField, "authCode.code")
        XCTAssertNil(field.style.binding)
        XCTAssertNil(field.style.onTap)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "code" })
        XCTAssertNil(runtime.value(of: "code"))
        guard case let .record(record)? = runtime.value(of: "data") else { return XCTFail("data is not a record") }
        XCTAssertNil(record["insert"])
        XCTAssertNil(record["insertTick"])
    }

    func testNextInvokesTheCodeFieldWithItsLength() throws {
        let runtime = try makeRuntime(state(length: 6))
        let field = try XCTUnwrap(find(runtime, "code"))
        XCTAssertEqual(field.kind, .codeField)
        XCTAssertEqual(field.style.columns, 6)
        XCTAssertEqual(field.style.width, 300)
        XCTAssertFalse(field.style.disabled)
        try type(runtime, length: 3)
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["edit", "submit:0"])
        XCTAssertTrue(texts(runtime).contains("Login.Next"))
    }

    func testLockedStepIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        XCTAssertTrue(try XCTUnwrap(find(runtime, "next")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "code")).style.disabled)
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
        XCTAssertFalse(try XCTUnwrap(find(try makeRuntime(state()), "next")).style.disabled)
    }

    func testReappearingClearsTheCode() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(runtime.handle("willAppear", []))
        XCTAssertEqual(calls, [])
        XCTAssertTrue(runtime.handle("willAppear", []))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["clear"])
    }

    func testEachErrorUpdateShakesClearsAndRefocuses() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, length: 5)
        update?(state(error: "invalidCode"))
        _ = runtime.flush()
        XCTAssertEqual(Array(calls.suffix(3)), ["shake:code", "clear", "focus:code"])
        update?(state(locked: true, error: "invalidCode", errorRevision: 2))
        _ = runtime.flush()
        XCTAssertEqual(calls.filter { $0 == "shake:code" }.count, 2)
        update?(state(error: "invalidCode", errorRevision: 3))
        _ = runtime.flush()
        XCTAssertEqual(calls.filter { $0 == "shake:code" }.count, 3)
        XCTAssertEqual(calls.filter { $0 == "clear" }.count, 3)
    }

    func testFragmentNextOpensFragment() throws {
        let runtime = try makeRuntime(state(kind: "fragment"))
        XCTAssertTrue(texts(runtime).contains("Login.Next.Fragment"))
        XCTAssertTrue(images(runtime).contains("lottie:pirate_flag"))
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["open:https://fragment.com/number"])
    }

    func testHeaderInfoAndStickerPerKind() throws {
        let expected: [(String, String, String)] = [("sms", "Login.New.Code.EnterSms", "Login.New.Code.SmsInfo"), ("call", "Login.New.Code.EnterSms", "Login.New.Code.CallInfo"), ("otherSession", "Login.New.Code.EnterCode", "Login.New.Code.CodeInfo"), ("fragment", "Login.New.Code.EnterSms", "Login.New.Code.FragmentInfo"), ("email", "Login.New.Code.EnterSms", "Login.New.Code.Email")]
        for (kind, header, info) in expected {
            let runtime = try makeRuntime(state(kind: kind))
            XCTAssertTrue(texts(runtime).contains(header), kind)
            let explanation = try XCTUnwrap(find(runtime, "info"))
            XCTAssertEqual(LoomSpans.plainText(explanation.style.spans), info, kind)
            XCTAssertEqual(explanation.style.markdown, "links", kind)
            if kind != "fragment" { XCTAssertTrue(images(runtime).contains("lottie:code_note:once"), kind) }
        }
    }

    func testExplanationLinks() throws {
        let runtime = try makeRuntime(state())
        let info = try XCTUnwrap(find(runtime, "info"))
        runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("")])
        runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("https://fragment.com")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["changeNumber", "open:https://fragment.com"])
    }

    func testExplanationUsesLegacyEmphasisAndKeepsEditLink() throws {
        let runtime = try makeRuntime(state(kind: "fragment"))
        var context = LoomUIContext(theme: .light, localize: { key in
            key == "Login.New.Code.FragmentInfo" ? "Get the code for **%1$@** on **Fragment** · [Edit]()" : key
        })
        context.libraries = try XCTUnwrap(runtime.libraries)
        let view = LoomView(document: runtime.document, context: context, frame: CGRect(x: 0, y: 0, width: 380, height: 600), trust: .app)
        view.updateNow()
        let info = try XCTUnwrap(view.element(id: "info"))
        let spans = TextSystem.spanText(info.style.spans, markdown: info.style.markdown, boldInk: nil)
        let text = spans.string as NSString
        let emphasized = spans.runs.filter { $0.size == 15 && $0.weight == "medium" }
        XCTAssertEqual(emphasized.map { text.substring(with: $0.range) }, ["+1 555 123 4567", "Fragment"])
        let edit = try XCTUnwrap(spans.links.first)
        XCTAssertEqual(text.substring(with: edit.range), "Edit")
        XCTAssertEqual(edit.target, "")
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = ["limitExceeded": "Login.FloodWait", "invalidCode": "PHONE_CODE_INVALID", "invalidEmailToken": "PHONE_CODE_INVALID", "generic": "PHONE_CODE_EXPIRED", "codeExpired": "PHONE_CODE_EXPIRED", "invalidEmailAddress": "AuthEmailSetup.ErrorEmailNotAllowed"]
        for (kind, text) in expected {
            let runtime = try makeRuntime(state(error: kind))
            XCTAssertTrue(texts(runtime).contains(text), kind)
        }
    }

    func testCountdownForTheNextType() throws {
        let call = try makeRuntime(state(nextType: "call", timeout: 2))
        XCTAssertEqual(try XCTUnwrap(find(call, "resend")).style.text, "Login.willCall")
        call.set("elapsed", .int(1))
        _ = call.flush()
        XCTAssertEqual(try XCTUnwrap(find(call, "resend")).style.text, "Login.willCall")
        call.set("elapsed", .int(2))
        _ = call.flush()
        let dialed = try XCTUnwrap(find(call, "resend"))
        XCTAssertEqual(dialed.style.text, "Login.PhoneDialed")
        XCTAssertNil(dialed.style.onLink)
        update?(state(nextType: "call", timeout: 2, countdownStart: 101.25))
        _ = call.flush()
        XCTAssertEqual(try XCTUnwrap(find(call, "resend")).style.text, "Login.willCall")

        let sms = try makeRuntime(state(nextType: "sms", timeout: 1))
        XCTAssertEqual(try XCTUnwrap(find(sms, "resend")).style.text, "Login.willSendSms")
        sms.set("elapsed", .int(1))
        _ = sms.flush()
        XCTAssertNil(find(sms, "resend"))
        let noTimeout = try makeRuntime(state(nextType: "call"))
        XCTAssertEqual(try XCTUnwrap(find(noTimeout, "resend")).style.text, "Login.SendSmsIfNotReceivedAppCode")
        XCTAssertNil(find(try makeRuntime(state()), "resend"))
        XCTAssertEqual(calls, [])
    }

    func testResendFromTheAppCode() throws {
        let runtime = try makeRuntime(state(kind: "otherSession", nextType: "sms", timeout: 60))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = try XCTUnwrap(runtime.libraries)
        let view = LoomView(document: runtime.document, context: context, frame: CGRect(x: 0, y: 0, width: 380, height: 551), trust: .app)
        view.updateNow()
        let nextFrame = view.rect(of: try XCTUnwrap(view.element(id: "next")))
        var sticker: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .media { sticker = $0 } }
        let top = view.rect(of: try XCTUnwrap(sticker)).minY
        XCTAssertEqual(top, ((view.bounds.height - (nextFrame.maxY - top)) / 2).rounded())

        for (text, color) in [("Login.willSendSms", "secondary"), ("Login.SendSmsIfNotReceivedAppCode", "link")] {
            let resend = try XCTUnwrap(view.element(id: "resend"))
            guard case let .record(span)? = resend.style.spans.asList?.first else {
                return XCTFail("Expected a resend link span")
            }
            XCTAssertEqual(span["text"], .string(text))
            XCTAssertEqual(span["color"], .string(color))
            let frame = view.rect(of: resend)
            XCTAssertEqual(frame.minY - nextFrame.maxY, 20)
            let point = CGPoint(x: frame.midX, y: frame.midY)
            let hit = try XCTUnwrap(view.link(at: point))
            XCTAssertTrue(hit.0 === resend)
            view.openLink(hit.0, hit.1)
            view.runtime.set("elapsed", .int(60))
            view.updateNow()
        }
        XCTAssertEqual(calls, ["resend", "resend"])
        XCTAssertNotNil(find(try makeRuntime(state(kind: "otherSession")), "resend"))
    }

    func testDeliveryKindReplacesTheStickerElement() throws {
        let runtime = try makeRuntime(state())
        var sticker: Element?
        runtime.root.forEachDescendant { if $0.kind == .media { sticker = $0 } }
        let codeNote = try XCTUnwrap(sticker)
        XCTAssertEqual(codeNote.style.image, "lottie:code_note:once")
        update?(state(kind: "fragment"))
        _ = runtime.flush()
        sticker = nil
        runtime.root.forEachDescendant { if $0.kind == .media { sticker = $0 } }
        let pirateFlag = try XCTUnwrap(sticker)
        XCTAssertEqual(pirateFlag.style.image, "lottie:pirate_flag")
        XCTAssertFalse(codeNote === pirateFlag)
    }
}
