import XCTest
@testable import LoomCore
import LoomTelegram
#if !LOOM_PORTABLE
@testable import LoomUI
#endif

final class AuthWordFlowTests: XCTestCase {
    private var calls: [String] = []

    func testResend() throws {
        let file = featureLoomFile("AuthUI/Sources/AuthUI/Loom/auth.word.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { args, _, update in
            XCTAssertEqual(args.first, .string("word"))
            update(["ready": true, "locked": false, "error": "", "errorRevision": 0, "kind": "word", "startsWith": .null, "number": "+1 555 123 4567"])
            return {}
        }
        libraries.implementAction("auth.submitSecret") { [unowned self] args, _ in self.calls.append("submit:\(args.first?.text ?? "")") }
        libraries.implementAction("auth.checkWord") { [unowned self] _, _ in self.calls.append("edited") }
        libraries.implementAction("auth.resendCode") { [unowned self] _, _ in self.calls.append("resend") }
        libraries.implementAction("ui.shakeWhole") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        let doc = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.word"))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
        let defaults = ["data": doc.state[try XCTUnwrap(doc.slot(named: "data"))].initial]
        let runtime = LoomRustSession(document: doc, initialState: defaults, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        let size = CGSize(width: 380, height: 551)
        #if !LOOM_PORTABLE
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = try XCTUnwrap(runtime.libraries)
        let view = LoomPlatformView.openPage(document: runtime.document, context: context, initialState: defaults, frame: CGRect(origin: .zero, size: size), trust: .app)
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
