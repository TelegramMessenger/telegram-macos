import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ShippingMethodFlowTests: XCTestCase {
    func testShippingMethodHandsThePickedOptionOrNothingToTheCaller() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.shippingmethod.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var results: [Value] = []
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.Cancel"))
        XCTAssertEqual(doc.meta["analytics"], .string("payments.shipping_method"))
        let options: Value = .list([
            .record(["id": .int(0), "title": .string("Standard"), "prices": .list([.int(300), .int(200)])]),
            .record(["id": .int(1), "title": .string("Express"), "prices": .list([.int(1999)])]),
        ])
        let runtime = LoomRuntime(document: doc, initialState: ["currency": .string("USD"), "options": options], libraries: libraries, trust: .app)
        _ = runtime.flush()
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == "1" { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        let row = try XCTUnwrap(found)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        var texts: [String] = []
        func collect(_ e: Element) { if e.kind == .text { texts.append(e.style.text) }; e.children.forEach(collect) }
        collect(runtime.root)
        XCTAssertTrue(texts.contains("$5.00"), "\(texts)")
        XCTAssertTrue(texts.contains("$19.99"), "\(texts)")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.int(1), .null])
    }

    func testCurrencyMatchesTelegramFormatting() {
        let libraries = LoomTelegramLibraries.registry()
        func f(_ amount: Int, _ code: String) -> String { libraries.callPure("format.currency", [.int(amount), .string(code)]).text }
        XCTAssertEqual(f(1999, "USD"), "$19.99")
        XCTAssertEqual(f(0, "USD"), "$0.00")
        XCTAssertEqual(f(-123456789, "USD"), "-$1,234,567.89")
        XCTAssertEqual(f(123456, "EUR"), "1\u{00A0}234,56 €")
        XCTAssertEqual(f(5, "RUB"), "0,05 ₽")
        XCTAssertEqual(f(1500, "JPY"), "¥1,500")
        XCTAssertEqual(f(100000, "BRL"), "R$ 1.000,00")
        XCTAssertEqual(f(250, "XTR"), "250")
        XCTAssertEqual(f(1500, "ZZZ"), "$15.00")
    }
}
