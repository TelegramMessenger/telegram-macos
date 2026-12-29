import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram
#if !LOOM_PORTABLE
@testable import LoomUI
#endif

final class AuthWordFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "Next or Return with non-empty text calls takeNext(text) from the secret field: authWord.submit() carries no text; empty text or locked does nothing",
        "every edit calls takeError or makeError(.invalidCode) (authWord.edited reads the secret field in the host) when the hint's beginning is set and the non-empty text doesn't start with it",
        "locked: the editor is read-only and Next is grey and inactive",
        "title, explanation and placeholder per kind: Login.EnterWord… or Login.EnterPhrase…, with the hinted beginning (…BeginningText) when there is one",
        "error limitExceeded / invalidCode / codeExpired / generic: Login.FloodWait / Login.WrongPhraseError / PHONE_CODE_EXPIRED / UnknownError; the field shakes and its underline turns red",
        "Login.SendSmsIfNotReceivedAppCode under the step (link colour) calls takeResend: authWord.resend()",
        "takeReset and takeNextType are passed but never called by the legacy view",
        "server calls (authorizeWithCode, the resend alert) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(kind: String = "word", startsWith: String? = nil, locked: Bool = false, error: String? = nil, errorRevision: Int = 1) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error ?? ""), "errorRevision": .int(error == nil ? 0 : errorRevision), "kind": .string(kind), "startsWith": startsWith.map(Value.string) ?? .null, "number": .string("+1 555 123 4567")])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRustSession {
        let file = featureLoomFile("AuthUI/Sources/AuthUI/Loom/auth.word.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { [unowned self] args, _, update in
            XCTAssertEqual(args.first, .string("word")); self.update = update; update(initial); return {}
        }
        libraries.implementAction("auth.submitSecret") { [unowned self] args, _ in self.calls.append("submit:\(args.first?.text ?? "")") }
        libraries.implementAction("auth.checkWord") { [unowned self] _, _ in self.calls.append("edited") }
        libraries.implementAction("auth.resendCode") { [unowned self] _, _ in self.calls.append("resend") }
        libraries.implementAction("ui.shakeWhole") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        let doc = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.word"))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func type(_ runtime: LoomRustSession, length: Int) throws {
        let field = try XCTUnwrap(find(runtime, "word"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string("type"), "length": .int(length)])])
        _ = runtime.flush()
    }

    func testNextAndReturnAskTheSecretFieldToSubmitWithoutTheWord() throws {
        let runtime = try makeRuntime(state())
        let field = try XCTUnwrap(find(runtime, "word"))
        XCTAssertEqual(field.style.secretField, "auth.word")
        XCTAssertNil(field.style.binding)
        XCTAssertNil(field.style.onTap)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "word" })
        try tap(runtime, "next")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("word"), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["submit:word", "submit:word"])
    }

    func testLockedStepDisablesTheFieldAndNext() throws {
        let runtime = try makeRuntime(state())
        update?(state(locked: true))
        _ = runtime.flush()
        XCTAssertTrue(try XCTUnwrap(find(runtime, "next")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "word")).style.disabled)
        XCTAssertFalse(try XCTUnwrap(find(try makeRuntime(state()), "next")).style.disabled)
    }

    func testEveryEditAsksTheHostToCheckTheBeginning() throws {
        let runtime = try makeRuntime(state(startsWith: "app"))
        try type(runtime, length: 2)
        try type(runtime, length: 5)
        try type(runtime, length: 0)
        XCTAssertEqual(calls, ["edited", "edited", "edited"])
    }

    func testTextsPerKind() throws {
        let word = try makeRuntime(state())
        XCTAssertTrue(texts(word).contains("Login.EnterWordTitle"))
        XCTAssertEqual(try XCTUnwrap(find(word, "info")).style.text, "Login.EnterWordText")
        let field = try XCTUnwrap(find(word, "word"))
        XCTAssertEqual(field.style.placeholder, "Login.EnterWordPlaceholder")
        XCTAssertEqual(field.style.rich, .record(["plainGrowing": .bool(true)]))
        let layout = FixedMeasurer()
        layout.layout(word, in: CGSize(width: 380, height: 550))
        let box = try XCTUnwrap(find(word, "wordBox"))
        XCTAssertEqual(field.frame, CGRect(origin: .zero, size: box.frame.size).insetBy(dx: 20, dy: 0))
        XCTAssertTrue(try XCTUnwrap(find(word, "underline")).style.aboveNatives)
        XCTAssertEqual(try XCTUnwrap(find(word, "underline")).style.background, .token("separator"))
        let phrase = try makeRuntime(state(kind: "phrase", startsWith: "the"))
        XCTAssertTrue(texts(phrase).contains("Login.EnterPhraseTitle"))
        XCTAssertEqual(try XCTUnwrap(find(phrase, "info")).style.text, "Login.EnterPhraseBeginningText")
        XCTAssertEqual(try XCTUnwrap(find(phrase, "word")).style.placeholder, "Login.EnterPhrasePlaceholder")
    }

    func testEveryErrorKindShakesAndHasItsText() throws {
        let expected = [
            "limitExceeded": "Login.FloodWait",
            "invalidCode": "Login.WrongPhraseError",
            "codeExpired": "PHONE_CODE_EXPIRED",
            "invalidEmailToken": "UnknownError",
            "invalidEmailAddress": "Email.EmailNotAllowedError",
            "generic": "UnknownError",
        ]
        for (kind, text) in expected {
            calls = []
            let runtime = try makeRuntime(state())
            update?(state(error: kind))
            _ = runtime.flush()
            XCTAssertTrue(texts(runtime).contains(text), kind)
            XCTAssertEqual(calls, ["shake:wordBox"], kind)
            XCTAssertEqual(try XCTUnwrap(find(runtime, "underline")).style.background, .token("red"), kind)
        }
    }

    func testRepeatedErrorShakesAgain() throws {
        let runtime = try makeRuntime(state(error: "invalidCode"))
        update?(state(locked: true, error: "invalidCode", errorRevision: 2))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:wordBox", "shake:wordBox"])
    }

    func testResend() throws {
        let runtime = try makeRuntime(state())
        let size = CGSize(width: 380, height: 551)
        #if !LOOM_PORTABLE
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = try XCTUnwrap(runtime.libraries)
        let view = LoomView(document: runtime.document, context: context, frame: CGRect(origin: .zero, size: size), trust: .app)
        view.updateNow()
        let element = { (id: String) -> Element? in
            guard view.rustOnly, view.rustDeferredLayout, id == "resend" else { return view.element(id: id) }
            return view.displayedPart(id: id).flatMap { view.rustPage?.text(identity: $0.identity) }
        }
        let rect: (Element) -> CGRect = view.rect(of:)
        #else
        FixedMeasurer().layout(runtime, in: size)
        let element = { (id: String) in find(runtime, id) }
        let rect = { (element: Element) in element.layoutFrameInRoot }
        #endif

        let resend = try XCTUnwrap(element("resend"))
        guard case let .record(span)? = resend.style.spans.asList?.first else {
            return XCTFail("Expected a resend link span")
        }
        XCTAssertEqual(span["text"], .string("Login.SendSmsIfNotReceivedAppCode"))
        XCTAssertEqual(span["link"], .string("resend"))
        XCTAssertEqual(span["color"], .string("link"))
        let frame = rect(resend)
        XCTAssertEqual(frame.minY - rect(try XCTUnwrap(element("next"))).maxY, 40)
        let fieldBox = rect(try XCTUnwrap(element("wordBox")))
        let underline = rect(try XCTUnwrap(element("underline")))
        XCTAssertEqual(underline.minY - fieldBox.minY, 39)
        #if !LOOM_PORTABLE
        let hit = try XCTUnwrap(view.link(at: CGPoint(x: frame.midX, y: frame.midY)))
        XCTAssertTrue(hit.0 === resend)
        view.openLink(hit.0, hit.1)
        #else
        let target = try XCTUnwrap(span["link"]?.asString)
        runtime.perform(action: try XCTUnwrap(resend.style.onLink), on: resend, arguments: [.string(target)])
        #endif
        XCTAssertEqual(calls, ["resend"])
    }
}
