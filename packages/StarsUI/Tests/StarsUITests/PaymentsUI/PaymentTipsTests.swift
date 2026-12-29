import InputDataUI
import LoomCore
import LoomTelegram
import XCTest
@testable import StarsUI

final class PaymentTipsTests: XCTestCase {
    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String { key }
    }

    private func checkout(tip: Value, text: String) throws -> LoomRustSession {
        let form: Value = [
            "status": "ready", "currency": "USD", "merchant": "Shop", "prices": [["label": "Item", "amount": 1000]],
            "tip": ["max": 100_000, "suggested": [100, 200]], "requestedFields": [:], "info": [:], "method": ["title": "Visa", "version": 0],
        ]
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("text.measure") { args in .list([.double(8 * Double(args[0].text.count)), 17]) }
        let document = try LoomScreenSource.bundled(id: "payments.checkout", bundle: .module).bundledDocument()
        let runtime = LoomRustSession(document: document, environment: Strings(), initialState: ["form": form, "tip": tip, "tipText": .string(text)],
                                  libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRustSession) throws -> Element {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found, id)
    }

    func testTheAmountsStandInTheMiddleOfTheirButtons() throws {
        let runtime = try checkout(tip: 200, text: "$2.00")
        for id in ["tip-0", "tip-1"] {
            XCTAssertEqual(try element(id, in: runtime).style.textAlign, .center, id)
        }
    }

    func testTheFieldOfTheTipGrowsWithTheAmount() throws {
        let width = { (text: String) in try self.element("tip", in: self.checkout(tip: 200, text: text)).style.width }
        let short = try XCTUnwrap(width("$2.00")), long = try XCTUnwrap(width("$200.00"))
        XCTAssertGreaterThan(short, 24)
        XCTAssertGreaterThan(long, short)
        XCTAssertLessThan(long, 113)
        XCTAssertEqual(try width("$2,000,000,000,000.00"), 113)
        XCTAssertEqual(try width(""), 113)
    }
}
