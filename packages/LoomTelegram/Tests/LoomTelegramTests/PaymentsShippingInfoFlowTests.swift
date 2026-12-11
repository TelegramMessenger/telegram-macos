import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PaymentsShippingInfoFlowTests: XCTestCase {
    private enum Call: Equatable {
        case countries
        case focus(String)
        case pickCountry([Value])
        case validate(Value)
        case cancel(Int)
        case info(String)
        case shake(String)
        case reveal([Value])
        case done(Value)
    }

    private final class Harness {
        let countries: Value = .list([
            .record(["id": .string("CA"), "title": .string("Canada")]),
            .record(["id": .string("US"), "title": .string("United States")]),
        ])
        var calls: [Call] = []
        var pushCountries: ((Value) -> Void)?
        var validation: [Int: (Value) -> Void] = [:]

        func respond(_ id: Int, _ status: String, in runtime: LoomRuntime) throws {
            let update = try XCTUnwrap(validation[id])
            update(.record(["id": .int(id), "status": .string(status)]))
            _ = runtime.flush()
        }
    }

    private let address: [String: Value] = [
        "address1": .string("12 Main Street"), "address2": .string("Unit 3"),
        "city": .string("Seattle"), "region": .string("WA"), "country": .string("US"), "postcode": .string("98101"),
    ]
    private let receiver: [String: Value] = [
        "name": .string("Sample Recipient"), "email": .string("recipient@example.test"), "phone": .string("+1 202 555 0100"),
    ]

    private func makeRuntime(_ state: [String: Value] = [:], initial: Value? = nil) throws -> (LoomRuntime, Harness) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let sourceURL = packages.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.shippinginfo.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let harness = Harness()

        libraries.implementSource("shippingInfo.initial") { _, _, update in
            if let initial { update(initial) }
            return {}
        }
        libraries.implementSource("shippingInfo.countries") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            harness.calls.append(.countries)
            harness.pushCountries = update
            return {}
        }
        libraries.implementSource("shippingInfo.validate") { args, _, update in
            XCTAssertEqual(args.count, 1)
            let request = args.first ?? .null
            harness.calls.append(.validate(request))
            guard case let .record(fields) = request, let id = fields["id"]?.asInt else { return {} }
            harness.validation[id] = update
            return { harness.calls.append(.cancel(id)) }
        }
        libraries.implementAction("shippingInfo.focus") { args, _ in harness.calls.append(.focus(args[0].text)) }
        libraries.implementAction("shippingInfo.pickCountry") { args, _ in harness.calls.append(.pickCountry(args)) }
        libraries.implementAction("ui.info") { args, _ in harness.calls.append(.info(args[0].text)) }
        libraries.implementAction("ui.shake") { args, _ in harness.calls.append(.shake(args[0].text)) }
        libraries.implementAction("ui.reveal") { args, _ in harness.calls.append(.reveal(args)) }
        libraries.implementAction("ui.done") { args, _ in harness.calls.append(.done(args.first ?? .null)) }

        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertNotNil(libraries.violation(compiled, trust: .user))
        let binary = compiled.encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        let document = try Document(data: binary)
        XCTAssertEqual(document.title, "CheckoutInfo.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("payments.shipping_info"))

        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        harness.pushCountries?(harness.countries)
        _ = runtime.flush()
        XCTAssertEqual(harness.calls, [.countries, .validate(.null)])
        return (runtime, harness)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func edit(_ id: String, _ text: String, in runtime: LoomRuntime) throws {
        let field = try XCTUnwrap(element(id, in: runtime.root))
        XCTAssertEqual(field.kind, .textField)
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime.root))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func handle(_ name: String, _ args: [Value] = [], in runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle(name, args))
        _ = runtime.flush()
    }

    private func request(_ id: Int, form: [String: Value] = [:], saveInfo: Bool = true) -> Value {
        var info: [String: Value] = [
            "address1": .null, "address2": .string(""), "city": .string(""),
            "region": .string(""), "country": .string(""), "postcode": .string(""),
            "name": .null, "email": .null, "phone": .null,
        ]
        info.merge(form) { _, new in new }
        return .record(["id": .int(id), "info": .record(info), "saveInfo": .bool(saveInfo)])
    }

    private func picker(_ selected: String, _ countries: Value) -> Call {
        .pickCountry([.string("countryPicked"), .string("CheckoutInfo.ShippingInfoCountry"), .string(selected), countries])
    }

    private func shake(_ id: String) -> [Call] {
        [.shake(id), .reveal([.string(id), .bool(false)])]
    }

    func testSavedInformationInitializesTheFieldsAndResubscribingPreservesEdits() throws {
        let (runtime, harness) = try makeRuntime(initial: [
            "requested": ["address": true, "email": true],
            "address": ["streetLine1": "Main Street", "city": "Seattle", "state": "WA", "countryIso2": "US", "postCode": "98101"],
            "name": "Hidden recipient",
            "field": "address",
        ])
        XCTAssertEqual(runtime.value(of: "address1"), .string("Main Street"))
        XCTAssertEqual(runtime.value(of: "email"), .string(""))
        XCTAssertNil(element("name", in: runtime.root))
        handle("appear", in: runtime)
        XCTAssertEqual(harness.calls.last, .focus("address1"))
        try edit("address1", "New Street", in: runtime)
        runtime.suspendSources()
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "address1"), .string("New Street"))
    }

    func testAddressValidationOrderAndCountryPicker() throws {
        let (runtime, harness) = try makeRuntime(["address1": .string(""), "focus": .string("email")])
        XCTAssertNil(element("email", in: runtime.root))
        handle("appear", in: runtime)
        handle("primary", in: runtime)
        try edit("address1", "12 Main Street", in: runtime)
        try edit("city", "🙂", in: runtime)
        try tap("city", in: runtime)
        try edit("city", "Seattle", in: runtime)
        handle("primary", in: runtime)
        try tap("country", in: runtime)
        handle("countryPicked", [.string("ZZ")], in: runtime)
        XCTAssertEqual(runtime.value(of: "country"), .string(""))
        handle("countryPicked", [.string("US")], in: runtime)
        handle("primary", in: runtime)
        try edit("region", "WA", in: runtime)
        handle("primary", in: runtime)

        XCTAssertEqual(harness.calls, [.countries, .validate(.null), .focus("address1")]
            + shake("address1") + shake("city")
            + [.shake("countryValue"), .reveal([.string("country"), .bool(false)]), picker("", harness.countries)]
            + shake("region") + shake("postcode"))
        XCTAssertEqual(runtime.value(of: "country"), .string("US"))
        XCTAssertEqual(runtime.value(of: "request"), .null)
    }

    func testReceiverFieldsAndUTF16LimitsOnBothSubmissionPaths() throws {
        let (runtime, harness) = try makeRuntime(["name": .string(""), "email": .string(""), "phone": .string(""), "focus": .string("phone")])
        XCTAssertNil(element("country", in: runtime.root))
        handle("appear", in: runtime)
        handle("primary", in: runtime)
        try edit("name", "Recipient", in: runtime)
        try tap("name", in: runtime)
        try edit("email", "recipient@example.test", in: runtime)
        handle("primary", in: runtime)
        try edit("phone", "+1 202 555 0100", in: runtime)
        let atLimit = String(repeating: "🙂", count: 127) + "!"
        try edit("name", atLimit + "!", in: runtime)
        handle("primary", in: runtime)
        try tap("name", in: runtime)
        try edit("name", atLimit, in: runtime)
        try tap("name", in: runtime)

        let form: [String: Value] = ["name": .string(atLimit), "email": .string("recipient@example.test"), "phone": .string("+1 202 555 0100")]
        XCTAssertEqual(harness.calls, [.countries, .validate(.null), .focus("phone")]
            + shake("name") + shake("email") + shake("phone")
            + [.shake("name"), .shake("name"), .validate(request(1, form: form))])
        XCTAssertEqual(runtime.value(of: "request"), request(1, form: form))
    }

    func testAllOverLimitFieldsShakeAndUnrequestedFieldsStayAbsent() throws {
        let (runtime, harness) = try makeRuntime(address.merging(receiver) { current, _ in current })
        let fields = ["address1", "address2", "city", "region", "postcode", "name", "email", "phone"]
        for field in fields {
            try edit(field, String(repeating: "x", count: 256), in: runtime)
        }
        try tap("phone", in: runtime)
        XCTAssertEqual(harness.calls, [.countries, .validate(.null)] + fields.map { .shake($0) })
        XCTAssertEqual(runtime.value(of: "submission"), .int(0))

        let (emptyRuntime, emptyHarness) = try makeRuntime()
        XCTAssertNil(element("name", in: emptyRuntime.root))
        XCTAssertNil(element("address1", in: emptyRuntime.root))
        handle("primary", in: emptyRuntime)
        XCTAssertEqual(emptyHarness.calls, [.countries, .validate(.null), .validate(request(1))])
    }

    func testEngineErrorsAlertAndShakeAndEachAllowsRetry() throws {
        let form = address.merging(receiver) { current, _ in current }
        let (runtime, harness) = try makeRuntime(form)
        let errors: [(String, String, String?)] = [
            ("shippingNotAvailable", "CheckoutInfo.ErrorShippingNotAvailable", nil),
            ("stateInvalid", "CheckoutInfo.ErrorStateInvalid", "region"),
            ("postcodeInvalid", "CheckoutInfo.ErrorPostcodeInvalid", "postcode"),
            ("cityInvalid", "CheckoutInfo.ErrorCityInvalid", "city"),
            ("nameInvalid", "CheckoutInfo.ErrorNameInvalid", "name"),
            ("emailInvalid", "CheckoutInfo.ErrorEmailInvalid", "email"),
            ("phoneInvalid", "CheckoutInfo.ErrorPhoneInvalid", "phone"),
            ("generic", "UnknownError", nil),
        ]
        var expected: [Call] = [.countries, .validate(.null)]
        for (index, error) in errors.enumerated() {
            let id = index + 1
            handle("primary", in: runtime)
            try harness.respond(id, error.0, in: runtime)
            expected += [.validate(request(id, form: form)), .info(error.1)]
            if let field = error.2 { expected += shake(field) }
            expected += [.cancel(id), .validate(.null)]
            XCTAssertEqual(runtime.value(of: "request"), .null)
        }
        XCTAssertEqual(harness.calls, expected)
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
    }

    func testEditsInvalidateTheRequestAndOnlyLatestSuccessFinishes() throws {
        var form = address.merging(receiver) { current, _ in current }
        let (runtime, harness) = try makeRuntime(form)
        handle("primary", in: runtime)
        try tap("name", in: runtime)
        try edit("name", "Sample Recipient", in: runtime)
        XCTAssertEqual(runtime.value(of: "request"), request(1, form: form))
        try edit("name", "Edited Recipient", in: runtime)
        form["name"] = .string("Edited Recipient")
        handle("primary", in: runtime)
        try harness.respond(1, "success", in: runtime)
        try tap("saveInfo", in: runtime)
        handle("primary", in: runtime)
        try harness.respond(2, "emailInvalid", in: runtime)
        try tap("country", in: runtime)
        handle("countryPicked", [.string("CA")], in: runtime)
        try edit("region", "", in: runtime)
        form["country"] = .string("CA")
        form["region"] = .string("")
        try tap("postcode", in: runtime)
        try harness.respond(3, "success", in: runtime)
        try harness.respond(4, "success", in: runtime)
        try harness.respond(4, "generic", in: runtime)
        handle("close", in: runtime)
        handle("primary", in: runtime)

        let initial = address.merging(receiver) { current, _ in current }
        var edited = form
        edited["country"] = .string("US")
        edited["region"] = .string("WA")
        XCTAssertEqual(harness.calls, [
            .countries, .validate(.null), .validate(request(1, form: initial)), .cancel(1), .validate(.null),
            .validate(request(2, form: edited)), .cancel(2), .validate(.null),
            .validate(request(3, form: edited, saveInfo: false)), picker("US", harness.countries),
            .cancel(3), .validate(.null), .validate(request(4, form: form, saveInfo: false)),
            .done(.int(4)), .cancel(4), .validate(.null),
        ])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertEqual(runtime.value(of: "request"), .null)
        XCTAssertEqual(runtime.value(of: "saveInfo"), .bool(false))
        XCTAssertEqual(runtime.value(of: "country"), .string("CA"))
    }

    func testProgressCancellationCanRetryAndCloseDropsLateReply() throws {
        let (runtime, harness) = try makeRuntime(address)
        handle("primary", in: runtime)
        try harness.respond(1, "cancelled", in: runtime)
        handle("primary", in: runtime)
        handle("close", in: runtime)
        try harness.respond(2, "success", in: runtime)
        handle("close", in: runtime)

        XCTAssertEqual(harness.calls, [
            .countries, .validate(.null), .validate(request(1, form: address)), .cancel(1), .validate(.null),
            .validate(request(2, form: address)), .done(.null), .cancel(2), .validate(.null),
        ])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertEqual(runtime.value(of: "request"), .null)
    }
}
