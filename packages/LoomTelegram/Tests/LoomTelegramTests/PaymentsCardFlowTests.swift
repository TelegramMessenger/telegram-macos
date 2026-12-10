import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class PaymentsCardFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Calls {
        var values: [Call] = []
        var pushForm: ((Value) -> Void)?
    }

    private let countries: Value = .list([
        .record(["id": .string("CA"), "title": .string("Canada")]),
        .record(["id": .string("US"), "title": .string("USA")]),
    ])
    private let token: Value = .record([
        "details": .record(["brand": .string("Visa"), "last4": .string("4242")]),
        "data": .string("fixture-token"),
    ])

    private func form(month: Int = 5, year: Int = 2030) -> Value {
        .record(["countries": countries, "month": .int(month), "year": .int(year)])
    }

    private func runtime(_ calls: Calls, state: [String: Value] = [:]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.card.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let initialForm = form()
        libraries.implementSource("paymentCard.formData") { [weak calls] args, _, update in
            calls?.values.append(Call("paymentCard.formData", args))
            calls?.pushForm = update
            update(initialForm)
            return { [weak calls] in
                calls?.pushForm = nil
                calls?.values.append(Call("cancel formData"))
            }
        }
        for action in ["paymentCard.pickCountry", "paymentCard.tokenize", "paymentCard.cancel", "ui.focus", "ui.shake", "ui.reveal", "ui.info", "ui.done"] {
            libraries.implementAction(action) { [weak calls] args, _ in calls?.values.append(Call(action, args)) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Checkout.NewCard.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["sensitive"], .bool(true))
        XCTAssertEqual(doc.meta["analytics"], .string("payments.card"))
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "form"), initialForm)
        return runtime
    }

    private func element(in runtime: LoomRuntime, where matches: (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if matches(element) { return element }
            for child in element.children {
                if let result = find(child) { return result }
            }
            return nil
        }
        return find(runtime.root)
    }

    private func type(_ text: String, into id: String, in runtime: LoomRuntime) throws {
        let input = try XCTUnwrap(element(in: runtime) { $0.style.id == id && $0.kind == .textField })
        runtime.writeBinding(input, .string(text))
        _ = runtime.flush()
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(in: runtime) { $0.style.id == id })
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func send(_ event: String, _ args: [Value] = [], to runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle(event, args))
        _ = runtime.flush()
    }

    private func request(_ id: Int, cvc: String = "123", name: Value = .null, country: Value = .null, zip: Value = .null) -> Call {
        Call("paymentCard.tokenize", [.string("tokenized"), .int(id), .record([
            "number": .string("4242424242424242"), "month": .string("05"), "year": .string("30"),
            "cvc": .string(cvc), "name": name, "country": country, "zip": zip,
        ])])
    }

    private func assertSettled(_ runtime: LoomRuntime, finished: Bool) {
        XCTAssertEqual(runtime.value(of: "pending"), .bool(false))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(finished))
    }

    func testRequiredFieldsFormattingPickerToggleAndReturn() throws {
        let calls = Calls()
        let runtime = try runtime(calls, state: ["hasHolder": .bool(true), "hasCountry": .bool(true), "hasZip": .bool(true)])
        send("primary", to: runtime)
        try type("4242-4242 4242 4242!!999", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "number"), .string("4242 4242 4242 4242"))
        try tap("expiry", in: runtime)
        try type("05 / 30", into: "expiry", in: runtime)
        send("primary", to: runtime)
        try type("12x345", into: "cvc", in: runtime)
        send("primary", to: runtime)
        try type("Jane Doe", into: "holder", in: runtime)
        send("primary", to: runtime)
        try tap("country", in: runtime)
        send("countryPicked", [.string("XX")], to: runtime)
        XCTAssertEqual(runtime.value(of: "country"), .string(""))
        send("countryPicked", [.string("US")], to: runtime)
        send("primary", to: runtime)
        XCTAssertNil(element(in: runtime) { $0.style.text == "Your_cards_zip_code_is_invalid" })
        try type("98a765-432100000", into: "zip", in: runtime)
        XCTAssertEqual(runtime.value(of: "zip"), .string("987654321000"))
        try tap("saveInfo", in: runtime)
        XCTAssertEqual(runtime.value(of: "saveInfo"), .bool(true))
        try tap("zip", in: runtime)
        send("primary", to: runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .bool(true))
        send("tokenized", [.int(1), token, .null, .bool(false)], to: runtime)
        send("tokenized", [.int(1), token, .null, .bool(false)], to: runtime)
        send("primary", to: runtime)
        send("close", to: runtime)
        assertSettled(runtime, finished: true)
        XCTAssertEqual(runtime.value(of: "number"), .string("4242 4242 4242 4242"))
        XCTAssertEqual(runtime.value(of: "request"), .int(1))
        runtime.stopSources()
        XCTAssertEqual(calls.values, [
            Call("paymentCard.formData"),
            Call("ui.shake", [.string("number")]), Call("ui.focus", [.string("expiry")]),
            Call("ui.shake", [.string("expiry")]), Call("ui.focus", [.string("cvc")]),
            Call("ui.shake", [.string("cvc")]), Call("ui.focus", [.string("holder")]),
            Call("ui.shake", [.string("holder")]), Call("ui.reveal", [.string("country")]),
            Call("paymentCard.pickCountry", [.string("countryPicked"), .string("CheckoutInfo.ShippingInfoCountryPlaceholder"), .string(""), countries]),
            Call("ui.shake", [.string("zip")]),
            request(1, name: .string("JANE DOE"), country: .string("US"), zip: .string("987654321000")),
            Call("ui.done", [.record(["title": .string("Visa*4242"), "data": .string("fixture-token"), "saveOnServer": .bool(true)])]),
            Call("ui.done"),
            Call("cancel formData"),
        ])
    }

    func testLiveValidationUsesBrandAndCurrentExpiryMonth() throws {
        let calls = Calls()
        let runtime = try runtime(calls)
        try type("4242424242424243", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Your_cards_number_is_invalid" })
        try type("378282246310005", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "number"), .string("3782 822463 10005"))
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.amex" })
        try type("13/30", into: "expiry", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Your_cards_expiration_month_is_invalid" })
        try type("4", into: "expiry", in: runtime)
        XCTAssertEqual(runtime.value(of: "expiry"), .string("04"))
        try type("0430", into: "expiry", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Your_cards_expiration_year_is_invalid" })
        send("primary", to: runtime)
        let april = form(month: 4)
        calls.pushForm?(april)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "form"), april)
        XCTAssertNil(element(in: runtime) { $0.style.text == "Your_cards_expiration_year_is_invalid" })
        try type("12x3", into: "cvc", in: runtime)
        XCTAssertEqual(runtime.value(of: "cvc"), .string("123"))
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Your_cards_security_code_is_invalid" })
        send("primary", to: runtime)
        try type("123456", into: "cvc", in: runtime)
        XCTAssertEqual(runtime.value(of: "cvc"), .string("1234"))
        try type("4242424242424242", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "cvc"), .string("123"))
        try type("4136000000000", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "number"), .string("4136 0000 0000 0"))
        try type("4136000000008", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "number"), .string("4136 0000 0000 8"))
        XCTAssertEqual(calls.values, [
            Call("paymentCard.formData"), Call("ui.focus", [.string("expiry")]),
            Call("ui.shake", [.string("expiry")]), Call("ui.shake", [.string("cvc")]),
            Call("ui.focus", [.string("expiry")]), Call("ui.focus", [.string("expiry")]),
        ])
    }

    func testBrandFollowsStripeBinRangesAndUnknownBrandsAreCheckedByLuhn() throws {
        let calls = Calls()
        let runtime = try runtime(calls, state: ["expiry": .string("05/30"), "cvc": .string("123")])
        try type("3", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.diners" })
        try type("37", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.amex" })
        try type("2221", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.mastercard" })
        try type("6", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.unknown" })
        try type("1234567890123456", into: "number", in: runtime)
        XCTAssertEqual(runtime.value(of: "number"), .string("1234 5678 9012 3456"))
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Your_cards_number_is_invalid" })
        send("primary", to: runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .bool(false))
        XCTAssertEqual(calls.values, [Call("paymentCard.formData"), Call("ui.shake", [.string("number")])])
        try type("2200000000000004", into: "number", in: runtime)
        XCTAssertNotNil(element(in: runtime) { $0.style.image == "icon.paymentCard.unknown" })
        XCTAssertNil(element(in: runtime) { $0.style.text == "Your_cards_number_is_invalid" })
        XCTAssertNil(element(in: runtime) { $0.style.text == "Your_cards_security_code_is_invalid" })
        try type("1234", into: "cvc", in: runtime)
        XCTAssertEqual(runtime.value(of: "cvc"), .string("1234"))
        XCTAssertNil(element(in: runtime) { $0.style.text == "Your_cards_security_code_is_invalid" })
    }

    func testPostalCodeFollowsTheSelectedCountry() throws {
        let calls = Calls()
        let runtime = try runtime(calls, state: ["hasCountry": .bool(true), "hasZip": .bool(true)])
        send("countryPicked", [.string("CA")], to: runtime)
        try type("  .m5v 2t6! ", into: "zip", in: runtime)
        XCTAssertEqual(runtime.value(of: "zip"), .string("m5v 2t6"))
        send("countryPicked", [.string("US")], to: runtime)
        XCTAssertEqual(runtime.value(of: "country"), .string("US"))
        XCTAssertEqual(runtime.value(of: "zip"), .string("526"))
        XCTAssertEqual(calls.values, [Call("paymentCard.formData")])
    }

    func testPendingRequestsCanFailCancelRetryAndCloseWithoutReturningStaleTokens() throws {
        let calls = Calls()
        let runtime = try runtime(calls, state: ["number": .string("4242 4242 4242 4242"), "expiry": .string("05/30"), "cvc": .string("123")])
        send("primary", to: runtime)
        send("primary", to: runtime)
        send("tokenized", [.int(1), .null, .string("Provider declined"), .bool(false)], to: runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .bool(false))
        XCTAssertEqual(runtime.value(of: "cvc"), .string("123"))

        send("primary", to: runtime)
        try type("555", into: "cvc", in: runtime)
        send("primary", to: runtime)
        send("tokenized", [.int(2), token, .null, .bool(false)], to: runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .bool(true))
        send("tokenized", [.int(3), .null, .null, .bool(true)], to: runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .bool(false))

        send("primary", to: runtime)
        send("tokenized", [.int(4), .null, .null, .bool(false)], to: runtime)
        send("primary", to: runtime)
        send("close", to: runtime)
        send("tokenized", [.int(5), token, .null, .bool(false)], to: runtime)
        send("close", to: runtime)
        assertSettled(runtime, finished: false)
        XCTAssertEqual(calls.values, [
            Call("paymentCard.formData"), request(1), Call("ui.info", [.string("Provider declined")]),
            request(2), Call("paymentCard.cancel"), request(3, cvc: "555"),
            request(4, cvc: "555"), Call("ui.info", [.string("Checkout.ErrorGeneric")]),
            request(5, cvc: "555"), Call("paymentCard.cancel"), Call("ui.done"), Call("ui.done"),
        ])
    }

    func testOptionalFieldsAndDisabledSaving() throws {
        let calls = Calls()
        let runtime = try runtime(calls, state: ["hasHolder": .bool(true), "passwordMissing": .bool(true)])
        XCTAssertNotNil(element(in: runtime) { $0.style.id == "holder" })
        XCTAssertNil(element(in: runtime) { $0.style.id == "country" || $0.style.id == "zip" })
        XCTAssertNotNil(element(in: runtime) { $0.style.text == "Checkout.2FA.Text" })
        try tap("saveInfo", in: runtime)
        send("toggle", [.string("saveInfo")], to: runtime)
        XCTAssertEqual(runtime.value(of: "saveInfo"), .bool(false))
        try type("ß" + String(repeating: "😀", count: 130), into: "holder", in: runtime)
        let name = runtime.value(of: "holder")?.asString
        XCTAssertEqual(name?.utf16.count, 254)
        XCTAssertTrue(name?.hasPrefix("SS") == true)
        try type("4242424242424242", into: "number", in: runtime)
        try type("0530", into: "expiry", in: runtime)
        try type("123", into: "cvc", in: runtime)
        send("primary", to: runtime)
        send("tokenized", [.int(1), token, .null, .bool(false)], to: runtime)
        assertSettled(runtime, finished: true)
        XCTAssertEqual(calls.values, [
            Call("paymentCard.formData"), Call("ui.focus", [.string("expiry")]),
            Call("ui.focus", [.string("cvc")]), Call("ui.focus", [.string("holder")]),
            request(1, name: .string(try XCTUnwrap(name))),
            Call("ui.done", [.record(["title": .string("Visa*4242"), "data": .string("fixture-token"), "saveOnServer": .bool(false)])]),
        ])
    }
}
