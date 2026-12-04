import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarWithdrawFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a header with the glass close button (closes the sheet), the Fragment.Star.Withdraw title and the Star.Purchase.Balance balance with the star, updated live from the revenue state",
        "Fragment.Star.WithdrawPlaceholder above a star amount field that starts with the whole available balance and accepts digits only",
        "typing more than the balance puts the balance back into the field and shakes it",
        "the amount is red while it is below stars_revenue_withdrawal_min, above stars_revenue_withdrawal_max or above the balance",
        "below min or above max the field is followed by the Fragment.Stars.MinWithdraw / MaxWithdraw limit line instead of the Withdraw ⭐ amount button",
        "the Withdraw button or Return with an amount within min...max and the balance hands the amount to the monetization screen (eligibility check, password, errors) and closes: starWithdraw.withdraw + ui.done; otherwise the field shakes",
        "analytics screen peer_info.stars_balance.withdraw",
        "legacy's initial text was CurrencyAmount.formatted and the limits used the balance from when the sheet opened; the Loom sheet uses the live balance",
    ]

    private final class Calls {
        var push: ((Value) -> Void)?
        var withdrawn: [Value] = []
        var shakes: [String] = []
        var closed = 0
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("MonetizationUI/Sources/MonetizationUI/Loom/monetization.withdraw.loom"), encoding: .utf8)
    }

    private func state(_ balance: Int) -> Value {
        .record(["ready": .bool(true), "openingBalance": .int(balance), "configuredMaximum": .int(10000)])
    }

    private func make(_ calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("starWithdraw.state") { _, _, update in
            calls.push = update
            return {}
        }
        libraries.implementAction("starWithdraw.withdraw") { args, _ in calls.withdrawn.append(args[0]) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.closed += 1 }

        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["analytics"], .string("peer_info.stars_balance.withdraw"))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func push(_ calls: Calls, _ runtime: LoomRuntime, _ balance: Int) throws {
        try XCTUnwrap(calls.push)(state(balance))
        _ = runtime.flush()
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    private func type(_ runtime: LoomRuntime, _ text: String) {
        XCTAssertTrue(runtime.handle("input", [.string(text)]))
        _ = runtime.flush()
    }

    func testStartsWithBalanceAndWithdraws() throws {
        let calls = Calls()
        let runtime = try make(calls)
        XCTAssertNil(element(runtime.root, id: "amount"))
        try push(calls, runtime, 5000)
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5000"))
        XCTAssertNotNil(element(runtime.root, id: "heading"))
        XCTAssertNotNil(element(runtime.root, id: "withdraw"))
        XCTAssertNil(element(runtime.root, id: "limit"))

        try tap(runtime, "withdraw")
        XCTAssertEqual(calls.withdrawn, [.int(5000)])
        XCTAssertEqual(calls.closed, 1)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.withdrawn.count, 1)
    }

    func testDigitsClampAndLimits() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, 5000)

        type(runtime, "2,5a00")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("2500"))
        XCTAssertTrue(calls.shakes.isEmpty)

        type(runtime, "9000")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5000"))
        XCTAssertEqual(calls.shakes, ["amount"])

        type(runtime, "500")
        XCTAssertNil(element(runtime.root, id: "withdraw"))
        XCTAssertNotNil(element(runtime.root, id: "limit"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.shakes, ["amount", "amount"])
        XCTAssertTrue(calls.withdrawn.isEmpty)

        type(runtime, "")
        XCTAssertNotNil(element(runtime.root, id: "limit"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.shakes.count, 3)
        XCTAssertEqual(calls.closed, 0)
    }

    func testAboveMaxAndLiveBalance() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, 20000)
        XCTAssertEqual(runtime.value(of: "amountText"), .string("20000"))
        XCTAssertNotNil(element(runtime.root, id: "limit"))
        XCTAssertNil(element(runtime.root, id: "withdraw"))

        type(runtime, "1500")
        XCTAssertNotNil(element(runtime.root, id: "withdraw"))
        try push(calls, runtime, 1200)
        XCTAssertEqual(runtime.value(of: "amountText"), .string("1500"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.shakes, ["amount"])
        XCTAssertTrue(calls.withdrawn.isEmpty)

        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.closed, 1)
        XCTAssertTrue(calls.withdrawn.isEmpty)
    }
}
