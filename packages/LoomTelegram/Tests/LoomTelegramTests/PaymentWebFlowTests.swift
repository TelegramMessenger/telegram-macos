import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PaymentWebFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.web.loom"), encoding: .utf8)
    }

    private func find(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func make(_ state: [String: Value], done: @escaping (Value) -> Void = { _ in }) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in done(args.first ?? .null) }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: try EnglishFlowEnvironment(), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testMetaMatchesTheLegacyModal() throws {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(380))
        XCTAssertEqual(doc.meta["height"], .int(440))
        XCTAssertEqual(doc.meta["border"], .bool(true))
        XCTAssertNil(doc.meta["fixedHeight"])
        XCTAssertEqual(doc.meta["titleState"], .string("title"))
        XCTAssertEqual(doc.meta["analytics"], .string("payments.card"))
        XCTAssertNil(doc.meta["button"])
    }

    func testThePageFillsTheModalAndClosesWhenItReportsCompletion() throws {
        var results: [Value] = []
        let runtime = try make(["title": .string("Checkout.WebConfirmation.Title"), "blocked": .bool(false)]) { results.append($0) }
        let title = try XCTUnwrap(runtime.value(of: "title")?.asString)
        XCTAssertEqual(runtime.environment?.localized(title), "Complete Payment")
        let media = find(runtime.root) { $0.kind == .media }
        XCTAssertEqual(media.count, 1)
        XCTAssertEqual(media.first?.style.image, "paymentWeb:page")
        XCTAssertTrue(find(runtime.root) { $0.kind == .text }.isEmpty)
        let page = try XCTUnwrap(media.first)
        runtime.perform(action: try XCTUnwrap(page.style.onChange), on: page, arguments: [.string("done")])
        _ = runtime.flush()
        XCTAssertEqual(results, [.null])
    }

    func testLockdownShowsTheExplanationAndNoPage() throws {
        let runtime = try make(["blocked": .bool(true)])
        XCTAssertTrue(find(runtime.root) { $0.kind == .media }.isEmpty)
        let title = try XCTUnwrap(runtime.value(of: "title")?.asString)
        XCTAssertEqual(runtime.environment?.localized(title), "New Card")
        XCTAssertEqual(renderedFlowTexts(runtime), ["Payment pages are blocked by your Lockdown Mode settings."])
    }
}
