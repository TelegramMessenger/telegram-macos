import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthPhoneNumberFlowTests: XCTestCase {
    private var calls: [String] = []
    private var focus: [String] = []
    private var update: ((Value) -> Void)?
    private var menu: Value?
    private var pick: ((Value) -> Void)?

    private func country(_ id: String, _ name: String, _ code: String, prefixes: [String] = [], patterns: [String] = ["XXX XXX XXXX"], sortName: String? = nil, flag: String = "", hidden: Bool = false) -> Value {
        ["id": .string(id), "name": .string(name), "sortName": .string(sortName ?? name), "englishName": .string(name), "flag": .string(flag), "hidden": .bool(hidden),
         "codes": [["code": .string(code), "prefixes": .list(prefixes.map(Value.string)), "patterns": .list(patterns.map(Value.string))]]]
    }

    private lazy var us = country("US", "United States", "1", flag: "🇺🇸")
    private lazy var gb = country("GB", "United Kingdom", "44", patterns: ["XXXX XXXXXX"], flag: "🇬🇧")
    private lazy var ca = country("CA", "Canada", "1", prefixes: ["204"])

    private func state(locked: Bool = false, error: String? = nil, qr: Bool = false, passkey: Bool = false, countries: [Value] = [], region: String = "US", entry: Value = .null, external: String = "") -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error ?? ""), "qrEnabled": .bool(qr), "passkeyAvailable": .bool(passkey), "appName": .string("Telegram"), "countries": .list(countries), "region": .string(region), "entry": entry, "external": .string(external)])
    }

    private func type(_ runtime: LoomRuntime, _ id: String, _ text: String) throws {
        focus = []
        runtime.writeBinding(try XCTUnwrap(find(runtime, id)), .string(text))
        _ = runtime.flush()
    }

    private func typed(_ runtime: LoomRuntime) -> String { (runtime.value(of: "code")?.text ?? "") + "|" + (runtime.value(of: "number")?.text ?? "") }
    private func country(_ runtime: LoomRuntime) -> String? { runtime.value(of: "country")?.field("id")?.text }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.phone.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        #if LOOM_PORTABLE
        libraries.implement("text.measure") { args in .list([.double(8 * Double(args[0].text.count)), 17]) }
        #endif
        libraries.implementSource("auth.step") { [unowned self] args, _, update in
            XCTAssertEqual(args.first, .string("phone")); self.update = update; update(initial); return {}
        }
        libraries.implementAction("auth.submitPhone") { [unowned self] args, _ in self.calls.append("submit:" + args[0].text) }
        libraries.implementAction("ui.focus") { [unowned self] args, _ in self.focus.append(args[0].text + (args.count > 1 && args[1].isTruthy ? "|all" : "")) }
        libraries.implementAction("auth.useQr") { [unowned self] _, _ in self.calls.append("qr") }
        libraries.implementAction("auth.passkey") { [unowned self] _, _ in self.calls.append("passkey") }
        libraries.implementAction("ui.menu") { [unowned self] args, call in
            self.menu = args[1]
            self.pick = { call.send(args[0].text, [$0]) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.phone"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        let send = update
        update = { send?($0); _ = runtime.flush() }
        return runtime
    }

    func testPhoneFieldsAreTextFieldsWithTheirLabels() throws {
        let runtime = try makeRuntime(state())
        let code = try XCTUnwrap(find(runtime, "phoneCode"))
        let number = try XCTUnwrap(find(runtime, "phoneNumber"))
        XCTAssertEqual(code.kind, .textField)
        XCTAssertEqual(number.kind, .textField)
        XCTAssertEqual(number.style.contentType, "username")
        XCTAssertEqual(code.style.accessibilityLabel, "VoiceOver.Login.PhoneCountryCode")
        XCTAssertEqual(number.style.accessibilityLabel, "VoiceOver.Login.PhoneNumber")
        XCTAssertFalse(code.style.disabled)
        XCTAssertFalse(number.style.disabled)
    }

    func testTheRegionsCountryIsPickedAfterTheStepWaitedForItsData() throws {
        let runtime = try makeRuntime(.record(["ready": .bool(false)]))
        update?(state(countries: [gb, us], region: "GB"))
        XCTAssertEqual(country(runtime), "GB")
        XCTAssertEqual(typed(runtime), "+44|")
        XCTAssertEqual(runtime.value(of: "edited"), .bool(false))
    }

    func testANumberTypedBeforeTheCountriesArriveFindsItsCountryLater() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, "phoneNumber", "4")
        try type(runtime, "phoneCode", "+447700900123")
        XCTAssertNil(country(runtime))
        update?(state(countries: [gb, us]))
        XCTAssertEqual(country(runtime), "GB")
        XCTAssertEqual(typed(runtime), "+44|7700 900123")
    }

    func testTheNumberFieldStartsAfterTheCode() throws {
        let runtime = try makeRuntime(state(countries: [us]))
        func widths() throws -> (CGFloat, CGFloat) {
            (try XCTUnwrap(find(runtime, "phoneCode")?.style.width).rounded(), try XCTUnwrap(find(runtime, "phoneNumber")?.style.width).rounded())
        }
        let short = try widths()
        try type(runtime, "phoneCode", "+1234")
        let long = try widths()
        XCTAssertGreaterThan(long.0, short.0)
        XCTAssertEqual(long.0 + long.1, 250)
        XCTAssertEqual(short.0 + short.1, 250)
    }

    func testNextAndReturnSubmitTheCodeAndNumber() throws {
        let runtime = try makeRuntime(state(countries: [us]))
        try tap(runtime, "phoneNumber")
        XCTAssertEqual(calls, [])
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
        try type(runtime, "phoneNumber", "5550100")
        XCTAssertFalse(try XCTUnwrap(find(runtime, "next")).style.disabled)
        try tap(runtime, "phoneNumber")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["submit:+1555 010 0", "submit:+1555 010 0"])
        try tap(runtime, "phoneCode")
        XCTAssertEqual(focus, ["phoneNumber|all"])
        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("phoneCode"), .bool(false), .list([])]))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("phoneNumber"), .bool(false), .list([])]))
        XCTAssertEqual(focus, ["phoneNumber|all", "phoneNumber|all", "phoneCode|all"])
    }

    func testFormatsAsYouTypeAndCapsTheNumber() throws {
        let runtime = try makeRuntime(state(countries: [us, gb]))
        for (text, number) in [("5551", "555 1"), ("555", "555 "), ("555", "555"), ("55", "55"), ("5955 123", "595 512 3"), ("555123456789012345678", "555 123 456789012")] {
            try type(runtime, "phoneNumber", text)
            XCTAssertEqual(typed(runtime), "+1|" + number)
        }
        try type(runtime, "phoneNumber", "")
        runtime.perform(action: try XCTUnwrap(find(runtime, "phoneNumber")?.style.onRemove), on: try XCTUnwrap(find(runtime, "phoneNumber")))
        XCTAssertEqual(focus, ["phoneCode"])
    }

    func testTheCodePicksTheCountryAndMovesOnWhenItIsUnique() throws {
        let runtime = try makeRuntime(state(countries: [us, gb], region: "ZZ"))
        XCTAssertEqual(typed(runtime), "+|")
        XCTAssertTrue(texts(runtime).contains("Login.InvalidCountryCode"))
        try type(runtime, "phoneCode", "+1")
        XCTAssertEqual(country(runtime), "US")
        XCTAssertEqual(focus, ["phoneNumber|all"])
        try type(runtime, "phoneCode", "+447700900123")
        XCTAssertEqual(typed(runtime), "+44|7700 900123")
        XCTAssertEqual(country(runtime), "GB")
        XCTAssertEqual(focus, ["phoneNumber"])
        try type(runtime, "phoneCode", "+88888888")
        XCTAssertNil(country(runtime))
        XCTAssertEqual(typed(runtime), "+88888888|7700 900123")
        try type(runtime, "phoneNumber", "1555")
        XCTAssertEqual(typed(runtime), "+1555|")
        XCTAssertEqual(focus, ["phoneCode"])
    }

    func testASharedCodeWaitsForTheNumberToPickTheCountry() throws {
        let runtime = try makeRuntime(state(countries: [us, ca], region: "ZZ"))
        try type(runtime, "phoneCode", "+1")
        XCTAssertEqual(country(runtime), "US")
        XCTAssertEqual(focus, [])
        try type(runtime, "phoneNumber", "2045550142")
        XCTAssertEqual(country(runtime), "CA")
        try type(runtime, "phoneNumber", "2125550142")
        XCTAssertEqual(country(runtime), "US")
    }

    func testDigitsFromOtherKeyboardsBecomeLatin() throws {
        for zero in [0x660, 0x6F0, 0x966, 0x1E950] as [UInt32] {
            let typed = { (text: String) in
                String(String.UnicodeScalarView(text.unicodeScalars.map { ("0"..."9").contains($0) ? Unicode.Scalar(zero + $0.value - 48) ?? $0 : $0 }))
            }
            let runtime = try makeRuntime(state(countries: [us, gb]))
            try type(runtime, "phoneNumber", typed("5955123"))
            XCTAssertEqual(self.typed(runtime), "+1|595 512 3")
            try type(runtime, "phoneNumber", "")
            try type(runtime, "phoneCode", typed("+447700900123"))
            XCTAssertEqual(self.typed(runtime), "+44|7700 900123")
        }
    }

    func testAnEntryIsReplacedByOneExternalNumberAndNeitherOverwritesLaterEdits() throws {
        let entry: Value = ["code": 1, "number": "5550100123"]
        let runtime = try makeRuntime(state(countries: [us, gb], region: "GB", entry: entry))
        XCTAssertEqual(typed(runtime), "+1|555 010 0123")
        update?(state(countries: [us, gb], region: "GB", entry: entry, external: "+447700900123"))
        XCTAssertEqual(typed(runtime), "+44|7700 900123")
        update?(state(countries: [us, gb], region: "GB", entry: ["code": 1, "number": "5"], external: "+15550100123"))
        XCTAssertEqual(typed(runtime), "+44|7700 900123")
    }

    func testAPickedCountryKeepsItsCodeWhenTheCountriesArriveAgain() throws {
        let runtime = try makeRuntime(state(countries: [us, ca, gb], entry: ["code": 44, "number": ""]))
        XCTAssertEqual(typed(runtime), "+44|")
        try choose(runtime, "CA")
        XCTAssertEqual(typed(runtime), "+1|")
        update?(state(countries: [gb, ca, us], entry: ["code": 44, "number": ""]))
        XCTAssertEqual(country(runtime), "CA")
        try type(runtime, "phoneNumber", "2125550142")
        XCTAssertEqual(country(runtime), "CA")
        XCTAssertEqual(typed(runtime), "+1|212 555 0142")
    }

    private func choose(_ runtime: LoomRuntime, _ id: String) throws {
        try tap(runtime, "country")
        try XCTUnwrap(pick)(.string(id))
        let delivered = expectation(description: "country selection delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    func testLockedStepLocksTheFieldsAndIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        for id in ["next", "phoneCode", "phoneNumber"] { XCTAssertTrue(try XCTUnwrap(find(runtime, id)).style.disabled, id) }
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
        func spinner(_ element: Element) -> Element? { element.kind == .infiniteProgress ? element : element.children.lazy.compactMap(spinner).first }
        XCTAssertEqual(spinner(try XCTUnwrap(find(runtime, "next")))?.style.accessibilityLabel, "VoiceOver.Common.Loading")
        update?(state())
        XCTAssertNil(spinner(try XCTUnwrap(find(runtime, "next"))))
    }

    func testQrReplacesNextUntilSomethingIsTyped() throws {
        let runtime = try makeRuntime(state(qr: true))
        XCTAssertNil(find(runtime, "next"))
        XCTAssertNil(find(runtime, "passkey"))
        try tap(runtime, "qr")
        XCTAssertEqual(calls, ["qr"])
        update?(state(qr: true, countries: [us]))
        try type(runtime, "phoneNumber", "5")
        XCTAssertNil(find(runtime, "qr"))
        XCTAssertNotNil(find(runtime, "next"))
        try type(runtime, "phoneNumber", "")
        XCTAssertNotNil(find(runtime, "qr"))
        XCTAssertNil(find(try makeRuntime(state()), "qr"))
    }

    func testPasskeyUnderQr() throws {
        let runtime = try makeRuntime(state(qr: true, passkey: true))
        try tap(runtime, "passkey")
        XCTAssertEqual(calls, ["passkey"])
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = [
            "invalidPhoneNumber": "PHONE_NUMBER_INVALID",
            "limitExceeded": "Login.FloodWait",
            "phoneBanned": "Login.New.PhoneBannedError",
            "generic": "UnknownError",
            "phoneLimitExceeded": "Login.FloodWait",
            "codeExpired": "PHONE_CODE_EXPIRED",
            "timeout": "Email.NetworkError",
            "appOutdated": "Login.Error.AppOutdated",
        ]
        for (kind, text) in expected {
            let runtime = try makeRuntime(state(error: kind))
            XCTAssertTrue(texts(runtime).contains(text), kind)
        }
    }

    func testHeader() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(texts(runtime).contains("Telegram"))
        XCTAssertTrue(texts(runtime).contains("Login.New.PhoneNumber"))
    }

    func testCountryPickerListsTheLatestCountriesAndSelectsOne() throws {
        let runtime = try makeRuntime(state(countries: [gb], region: "GB"))
        XCTAssertTrue(texts(runtime).contains("🇬🇧 United Kingdom"))
        try tap(runtime, "country")
        XCTAssertEqual(menu, [["id": "GB", "title": "🇬🇧 United Kingdom +44"]])
        update?(state(countries: [gb, us, country("CP", "Canada VoIP", "1", hidden: true)], region: "GB"))
        try choose(runtime, "US")
        XCTAssertEqual(menu, [["id": "GB", "title": "🇬🇧 United Kingdom +44"], ["id": "US", "title": "🇺🇸 United States +1"]])
        XCTAssertTrue(texts(runtime).contains("🇺🇸 United States"))
        XCTAssertEqual(typed(runtime), "+1|")
    }

    func testCountryMenuSortsByTheFoldedLocalizedName() throws {
        let runtime = try makeRuntime(state(countries: [
            country("CY", "Zypern", "357", sortName: "zypern"), country("AT", "Österreich", "43", sortName: "osterreich"), country("DE", "Deutschland", "49", sortName: "deutschland"),
        ]))
        try tap(runtime, "country")
        XCTAssertEqual(menu?.asList?.compactMap { $0.field("id")?.text }, ["DE", "AT", "CY"])
    }
}
