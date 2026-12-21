import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthPhoneNumberFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "Next (and Return in the number field) calls takeNext(country code + number as typed): authPhone.submit; nothing while locked",
        "with QR enabled and nothing typed, Log in by QR Code replaces Next and calls takeToken: authPhone.qr(); typing brings Next back",
        "Log in with Passkey shows under the QR button when a passkey is available and calls loginWithPasskey: authPhone.passkey()",
        "locked: the phone field is locked and Next is grey and inactive",
        "invalid, flood, banned, generic, timeout and outdated errors retain their legacy labels",
        "the country code and the phone number are two native text fields (ids phoneCode, phoneNumber) that format as you type; the number field starts after the code text",
        "the country list and a phone entry state (country code, number) fill the phone fields; set(number:) from later steps refills them",
        "header: the app name and Login.New.PhoneNumber under the login_airplane animation",
        "server calls (the confirmation alert, sendCode, the passkey login) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?
    private var menu: Value?
    private var pick: ((Value) -> Void)?

    private func state(locked: Bool = false, error: String? = nil, qr: Bool = false, passkey: Bool = false, typed: Bool = false, codeWidth: Double = 24, country: Value? = nil, countries: [Value] = []) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error ?? ""), "qrEnabled": .bool(qr), "passkeyAvailable": .bool(passkey), "appName": .string("Telegram"), "typed": .bool(typed), "codeWidth": .double(codeWidth), "country": country ?? .null, "countryResolved": .bool(country != nil), "countries": .list(countries)])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.phone.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { [unowned self] args, _, update in
            XCTAssertEqual(args.first, .string("phone")); self.update = update; update(initial); return {}
        }
        libraries.implementAction("auth.submitPhone") { [unowned self] _, _ in self.calls.append("submit") }
        libraries.implementAction("auth.useQr") { [unowned self] _, _ in self.calls.append("qr") }
        libraries.implementAction("auth.passkey") { [unowned self] _, _ in self.calls.append("passkey") }
        libraries.implementAction("auth.selectCountry") { [unowned self] args, _ in self.calls.append("country:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.menu") { [unowned self] args, call in
            self.menu = args[1]
            self.pick = { call.send(args[0].text, [$0]) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.phone"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    func testPhoneFieldsAreNativeTextFieldsWithTheLegacyLabels() throws {
        let runtime = try makeRuntime(state())
        let code = try XCTUnwrap(find(runtime, "phoneCode"))
        let number = try XCTUnwrap(find(runtime, "phoneNumber"))
        XCTAssertEqual(code.kind, .textField)
        XCTAssertEqual(number.kind, .textField)
        XCTAssertEqual(code.style.placeholder, "Login.codePlaceholder")
        XCTAssertEqual(number.style.placeholder, "Login.phoneFieldPlaceholder")
        XCTAssertEqual(code.style.accessibilityLabel, "VoiceOver.Login.PhoneCountryCode")
        XCTAssertEqual(number.style.accessibilityLabel, "VoiceOver.Login.PhoneNumber")
        XCTAssertFalse(code.style.disabled)
        XCTAssertFalse(number.style.disabled)
    }

    func testNumberFieldFollowsTheMeasuredCodeWidth() throws {
        let runtime = try makeRuntime(state(codeWidth: 24))
        let code = try XCTUnwrap(find(runtime, "phoneCode"))
        let number = try XCTUnwrap(find(runtime, "phoneNumber"))
        XCTAssertEqual(code.style.width, 24)
        XCTAssertEqual(number.style.width, 226)
        update?(state(codeWidth: 40))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "phoneCode")).style.width, 40)
        XCTAssertEqual(try XCTUnwrap(find(runtime, "phoneNumber")).style.width, 210)
    }

    func testNextSubmitsTheFields() throws {
        let runtime = try makeRuntime(state())
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["submit"])
    }

    func testLockedStepLocksTheFieldsAndIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        XCTAssertTrue(try XCTUnwrap(find(runtime, "next")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "phoneCode")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "phoneNumber")).style.disabled)
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
        XCTAssertFalse(try XCTUnwrap(find(try makeRuntime(state()), "next")).style.disabled)
    }

    func testQrReplacesNextUntilSomethingIsTyped() throws {
        let runtime = try makeRuntime(state(qr: true))
        XCTAssertNil(find(runtime, "next"))
        XCTAssertNil(find(runtime, "passkey"))
        try tap(runtime, "qr")
        XCTAssertEqual(calls, ["qr"])
        update?(state(qr: true, typed: true))
        _ = runtime.flush()
        XCTAssertNil(find(runtime, "qr"))
        XCTAssertNotNil(find(runtime, "next"))
        update?(state(qr: true, typed: false))
        _ = runtime.flush()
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
            "generic": "Login.Error.Undefined",
            "phoneLimitExceeded": "Login.Error.Undefined",
            "timeout": "Login.Error.Timeout",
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

    func testCountryPickerUsesTheLatestChoicesAndReportsTheSelection() throws {
        let gb: Value = ["id": "GB", "name": "United Kingdom", "flag": "🇬🇧", "dialingCodes": ["44"], "hidden": false]
        let us: Value = ["id": "US", "name": "United States", "flag": "🇺🇸", "dialingCodes": ["1"], "hidden": false]
        let runtime = try makeRuntime(state(country: gb, countries: [gb]))
        XCTAssertTrue(texts(runtime).contains("🇬🇧 United Kingdom"))
        try tap(runtime, "country")
        XCTAssertEqual(menu, [["id": "GB", "title": "🇬🇧 United Kingdom +44"]])

        update?(state(country: us, countries: [us]))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("🇺🇸 United States"))
        try tap(runtime, "country")
        XCTAssertEqual(menu, [["id": "US", "title": "🇺🇸 United States +1"]])
        try XCTUnwrap(pick)(.string("US"))
        let delivered = expectation(description: "country selection delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["country:US"])
    }

    func testCountryMenuSortsByTheFoldedLocalizedName() throws {
        let zypern: Value = ["id": "CY", "name": "Zypern", "sortName": "zypern", "flag": "🇨🇾", "dialingCodes": ["357"], "hidden": false]
        let osterreich: Value = ["id": "AT", "name": "Österreich", "sortName": "osterreich", "flag": "🇦🇹", "dialingCodes": ["43"], "hidden": false]
        let deutschland: Value = ["id": "DE", "name": "Deutschland", "sortName": "deutschland", "flag": "🇩🇪", "dialingCodes": ["49"], "hidden": false]
        let runtime = try makeRuntime(state(country: deutschland, countries: [zypern, osterreich, deutschland]))
        try tap(runtime, "country")
        XCTAssertEqual(menu, [
            ["id": "DE", "title": "🇩🇪 Deutschland +49"],
            ["id": "AT", "title": "🇦🇹 Österreich +43"],
            ["id": "CY", "title": "🇨🇾 Zypern +357"],
        ])
    }
}
