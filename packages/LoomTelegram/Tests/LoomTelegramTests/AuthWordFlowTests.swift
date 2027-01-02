import XCTest
@testable import LoomCore
import LoomTelegram
#if !LOOM_PORTABLE
@testable import LoomUI
#endif

final class AuthWordFlowTests: XCTestCase {
    private var calls: [String] = []

    private func state(kind: String = "word", startsWith: String? = nil, locked: Bool = false, error: String? = nil, errorRevision: Int = 1) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error ?? ""), "errorRevision": .int(error == nil ? 0 : errorRevision), "kind": .string(kind), "startsWith": startsWith.map(Value.string) ?? .null, "number": .string("+1 555 123 4567")])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRustSession {
        let file = featureLoomFile("AuthUI/Sources/AuthUI/Loom/auth.word.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { args, _, update in
            XCTAssertEqual(args.first, .string("word")); update(initial); return {}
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

    func testResend() throws {
        let runtime = try makeRuntime(state())
        let size = CGSize(width: 380, height: 551)
        #if !LOOM_PORTABLE
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = try XCTUnwrap(runtime.libraries)
        let view = LoomPlatformView.openPage(document: runtime.document, context: context, frame: CGRect(origin: .zero, size: size), trust: .app)
        view.updateNow()
        let element = view.element(withId:)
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
        XCTAssertEqual(hit.target, "resend")
        XCTAssertTrue(view.dispatchLink(hit.target, id: resend.style.id))
        #else
        let target = try XCTUnwrap(span["link"]?.asString)
        runtime.perform(action: try XCTUnwrap(resend.style.onLink), on: resend, arguments: [.string(target)])
        #endif
        XCTAssertEqual(calls, ["resend"])
    }
}
