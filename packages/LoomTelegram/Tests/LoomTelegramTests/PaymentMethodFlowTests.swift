import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PaymentMethodFlowTests: XCTestCase {
    private final class CallLog {
        var entries: [String] = []
    }

    private func makeRuntime(methods: [Value]) throws -> (LoomRuntime, CallLog) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.selectmethod.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = CallLog()
        libraries.implementSource("payments.methods") { _, _, update in
            update(.list(methods))
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.entries.append("dismiss")
        }
        libraries.implementAction("payments.selectSavedCard") { args, _ in calls.entries.append("select \(args[0].text)") }
        libraries.implementAction("payments.openProvider") { args, _ in calls.entries.append("provider \(args[0].text)") }
        libraries.implementAction("payments.addCard") { _, _ in calls.entries.append("add card") }

        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertNotNil(libraries.violation(document, trust: .user))
        let binary = document.encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.title, "Checkout.PaymentMethod.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Cancel"))
        XCTAssertEqual(document.meta["analytics"], .string("payments.method"))
        let runtime = try LoomRuntime(document: Document(data: binary), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func method(_ id: Int, _ title: String, _ kind: String) -> Value {
        .record(["id": .int(id), "title": .string(title), "kind": .string(kind)])
    }

    private func row(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        for child in element.children {
            if let row = row(id, in: child) { return row }
        }
        return nil
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(row(id, in: runtime.root))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    }

    func testSavedCardDismissesBeforeSelectingItsCredentials() throws {
        let (runtime, calls) = try makeRuntime(methods: [method(0, "Visa *4242", "savedCard"), method(1, "Visa *4242", "savedCard")])
        try tap("1", in: runtime)
        XCTAssertEqual(calls.entries, ["dismiss", "select 1"])
    }

    func testProviderOpensWithoutDismissalAndWebTokenHasNoAction() throws {
        let (runtime, calls) = try makeRuntime(methods: [method(0, "Apple Pay", "provider"), method(1, "Web token", "webToken")])
        let providerRow = try XCTUnwrap(row("0", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(providerRow.style.onMenu), on: providerRow)
        try tap("1", in: runtime)
        XCTAssertTrue(runtime.handle("open", [.int(99)]))
        XCTAssertTrue(calls.entries.isEmpty)
        try tap("0", in: runtime)
        XCTAssertEqual(calls.entries, ["provider 0"])
    }

    func testEmptyCheckoutCanAddCardOrCancel() throws {
        let (runtime, calls) = try makeRuntime(methods: [])
        XCTAssertEqual(runtime.value(of: "methods"), .list([]))
        XCTAssertNil(row("0", in: runtime.root))
        try tap("addNew", in: runtime)
        XCTAssertEqual(calls.entries, ["dismiss", "add card"])

        let (cancelRuntime, cancelCalls) = try makeRuntime(methods: [])
        XCTAssertTrue(cancelRuntime.handle("primary"))
        XCTAssertEqual(cancelCalls.entries, ["dismiss"])
    }

    func testLegacyEntriesOrderForPopulatedAndEmptyMethods() throws {
        func ids(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if !$0.style.id.isEmpty { result.append($0.style.id) } }
            return result
        }
        func texts(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
            return result
        }
        func dividers(_ root: Element) -> Int {
            var count = 0
            root.forEachDescendant { if $0.kind == .divider { count += 1 } }
            return count
        }

        let (populated, _) = try makeRuntime(methods: [
            method(0, "Visa *4242", "savedCard"),
            method(1, "Mastercard *5555", "savedCard"),
            method(2, "Apple Pay", "provider"),
        ])
        XCTAssertEqual(ids(populated.root), ["0", "1", "2", "addNew"])
        XCTAssertEqual(texts(populated.root), [
            "Visa *4242",
            "Mastercard *5555",
            "Apple Pay",
            "Checkout.PaymentMethod.New",
        ])
        XCTAssertEqual(dividers(populated.root), 2)

        let (empty, _) = try makeRuntime(methods: [])
        XCTAssertEqual(ids(empty.root), ["addNew"])
        XCTAssertEqual(texts(empty.root), ["Checkout.PaymentMethod.New"])
        XCTAssertEqual(dividers(empty.root), 0)
    }
}
