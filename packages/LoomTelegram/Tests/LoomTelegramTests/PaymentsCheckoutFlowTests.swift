import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PaymentsCheckoutFlowTests: XCTestCase {
    private final class Checkout {
        let runtime: LoomRuntime
        var publish: ((Value) -> Void)?
        var calls: [[Value]] = []
        var send: ((String, [Value]) -> Void)?

        init() throws {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let url = packages.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.checkout.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            XCTAssertEqual(document.title, "Checkout.Title")
            XCTAssertEqual(document.meta["sensitive"], .bool(true))
            XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
            let environment = DefaultEnvironment(strings: [
                "Checkout.PayNone": "Pay",
                "Checkout.PayPrice": "Pay %@",
                "Payments.Paid": "You paid %1$@ for %2$@"
            ])
            runtime = LoomRuntime(document: document, environment: environment, initialState: ["invoiceTitle": "Sample"], libraries: libraries, trust: .app)
            libraries.implementSource("checkout.form") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.publish = nil }
            }
            libraries.implement("contacts.formatPhone") { $0[0] }
            libraries.implement("checkout.linkRuns") { [["text": $0[0]]] }
            libraries.implement("checkout.markdownRuns") { [["text": $0[0]]] }
            libraries.implement("checkout.tipLabelWidths") { args in .list((args[0].asList ?? []).map { _ in 50 }) }
            for name in [
                "checkout.editInfo", "checkout.pickShipping", "checkout.pickMethod", "checkout.saveMethod",
                "checkout.prepare", "checkout.password", "checkout.submit", "checkout.verify",
                "ui.confirm", "ui.info", "ui.shake", "ui.toast", "ui.done", "navigate.link"
            ] {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.calls.append([.string(name)] + args)
                    self?.send = call.send
                }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.handle("appear")
            _ = runtime.flush()
        }

        func show(_ form: Value) {
            publish?(form)
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "form"), form)
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func reply(_ name: String, _ arguments: [Value]) throws {
            try XCTUnwrap(send)(name, arguments)
            let delivery = XCTestExpectation(description: "Checkout handled its reply")
            DispatchQueue.main.async { delivery.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivery], timeout: 1), .completed)
            _ = runtime.flush()
        }

        func row(_ id: String, in element: Element) -> Element? {
            if element.style.id == id { return element }
            for child in element.children {
                if let row = row(id, in: child) { return row }
            }
            return nil
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(row(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }
    }

    private func form(required: [String] = [], info: Value = [:], shipping: Bool = false, selected: Bool = false, method: Bool = true, terms: Bool = true) -> Value {
        [
            "status": "ready", "currency": "USD", "merchant": "Shop",
            "prices": [["label": "Item", "amount": 1000]],
            "tip": ["max": 350, "suggested": [100, 200]],
            "requestedFields": .record(Dictionary(uniqueKeysWithValues: required.map { ($0, .bool(true)) })),
            "info": info, "shippingOptionIds": shipping ? ["express"] : .null,
            "shipping": selected ? ["title": "Express", "prices": [["label": "Delivery", "amount": 300]]] : .null,
            "method": method ? ["title": "Visa", "version": 0] : .null,
            "terms": terms ? ["url": "https://example.org/terms", "recurring": true] : .null
        ]
    }

    func testValidatesInOrderAndOpensEachCheckoutPicker() throws {
        let checkout = try Checkout()
        checkout.event("primary")
        XCTAssertTrue(checkout.calls.isEmpty)
        XCTAssertEqual(checkout.runtime.value(of: "payButton"), ["enabled": false, "title": "Pay"])

        checkout.show(form(required: ["email", "phone"], shipping: true, method: false))
        checkout.event("primary")
        try checkout.tap("email")
        checkout.show(form(required: ["email"], info: ["email": "buyer@example.org"], shipping: true, method: false))
        checkout.event("primary")
        try checkout.tap("shipping")
        checkout.show(form(shipping: true, selected: true, method: false))
        checkout.event("primary")
        try checkout.tap("method")
        checkout.show(form(shipping: true, selected: true))
        checkout.event("primary")
        try checkout.tap("acceptTerms")
        checkout.event("primary")
        XCTAssertEqual(checkout.calls, [
            ["checkout.editInfo", "phone"], ["checkout.editInfo", "email"], ["checkout.pickShipping"], ["checkout.pickShipping"],
            ["checkout.pickMethod", "offerSave"], ["checkout.pickMethod", "offerSave"], ["ui.shake", "terms"], ["checkout.prepare", "prepared"]
        ])
        XCTAssertEqual(checkout.runtime.value(of: "accepted"), .bool(true))
        XCTAssertEqual(checkout.runtime.value(of: "phase"), .string("preparing"))
    }

    func testTipsClampAndReachTheSubmittedTotal() throws {
        let checkout = try Checkout()
        checkout.show(form(shipping: true, selected: true, terms: false))
        try checkout.tap("tip-1")
        XCTAssertEqual(checkout.runtime.value(of: "tip"), .int(200))
        XCTAssertEqual(checkout.runtime.value(of: "tipText"), .string("$2.00"))
        try checkout.tap("tip-1")
        XCTAssertEqual(checkout.runtime.value(of: "tip"), .null)

        let field = try XCTUnwrap(checkout.row("tip", in: checkout.runtime.root))
        checkout.runtime.writeBinding(field, .string("9999"), newValue: ["text": "9999"])
        _ = checkout.runtime.flush()
        XCTAssertEqual(checkout.runtime.value(of: "tipText"), .string("$3.50"))
        XCTAssertTrue(checkout.runtime.value(of: "payButton")?.text.contains("$16.50") == true)

        checkout.event("primary")
        try checkout.reply("prepared", ["ready"])
        checkout.event("primary")
        checkout.event("close")
        try checkout.reply("payment", ["paid"])
        XCTAssertEqual(checkout.calls.first, ["checkout.prepare", "prepared"])
        XCTAssertEqual(checkout.calls.dropFirst().first, ["checkout.submit", "payment", 350, false])
        XCTAssertEqual(checkout.calls.map { $0[0].text }, ["checkout.prepare", "checkout.submit", "ui.done", "ui.toast"])
        XCTAssertTrue(checkout.calls.last?.dropFirst().first?.text.contains("$16.50") == true)
        XCTAssertEqual(checkout.calls.dropFirst(2).first, ["ui.done", "paid"])
    }

    func testPasswordLiabilityAndExternalVerificationCanRetry() throws {
        let checkout = try Checkout()
        checkout.show(form(terms: false))
        checkout.event("primary")
        try checkout.reply("prepared", ["password", "Visa"])
        XCTAssertEqual(checkout.calls.last?.first, .string("checkout.password"))
        try checkout.reply("prepared", ["retry"])
        XCTAssertEqual(checkout.runtime.value(of: "phase"), .string(""))

        checkout.event("primary")
        try checkout.reply("prepared", ["liability", "Shop", "Provider"])
        XCTAssertEqual(checkout.calls.last?.first, .string("ui.confirm"))
        try checkout.reply("acceptLiability", [])
        XCTAssertEqual(checkout.calls.last, ["checkout.submit", "payment", .null, true])
        try checkout.reply("payment", ["verify", "https://example.org/verify"])
        XCTAssertEqual(checkout.calls.last, ["checkout.verify", "payment", "https://example.org/verify"])
        try checkout.reply("payment", ["retry"])
        XCTAssertEqual(checkout.runtime.value(of: "phase"), .string(""))
        checkout.event("close")
        XCTAssertEqual(checkout.calls.last, ["ui.done", "cancelled"])
    }

    func testWebCredentialSavingRequiresConfirmationAndPreservesVersion() throws {
        let checkout = try Checkout()
        checkout.show(form(method: false, terms: false))
        checkout.event("primary")
        try checkout.reply("offerSave", [4, true, false])
        XCTAssertEqual(checkout.calls.map { $0[0].text }, ["checkout.pickMethod", "ui.confirm"])
        try checkout.reply("saveMethod", [])
        XCTAssertEqual(checkout.calls.last, ["checkout.saveMethod", 4])
        XCTAssertEqual(checkout.runtime.value(of: "methodToSave"), .null)
    }

    func testLoadAndSubmissionFailuresReturnFailedOnce() throws {
        let loading = try Checkout()
        loading.show(["status": "failed"])
        loading.event("close")
        XCTAssertEqual(loading.calls, [["ui.info", "UnknownError"], ["ui.done", "failed"]])

        let checkout = try Checkout()
        checkout.show(form(terms: false))
        checkout.event("primary")
        try checkout.reply("prepared", ["ready"])
        try checkout.reply("payment", ["failed", .null, "Provider declined"])
        checkout.event("close")
        XCTAssertEqual(Array(checkout.calls.suffix(2)), [["ui.info", "Provider declined"], ["ui.done", "failed"]])
    }
}
