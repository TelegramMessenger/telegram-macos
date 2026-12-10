import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class EditPostSuggestionFlowTests: XCTestCase {
    private final class Calls {
        var details: ((Value) -> Void)?
        var stopCount = 0
        var dates: [[Value]] = []
        var funding: [[Value]] = []
        var shakes: [[Value]] = []
        var results: [Value] = []
    }

    private func screen(_ calls: Calls, mode: String = "new", opening: Value = .record([:])) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.edit_post_suggestion.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("suggestedPost.details") { _, _, update in
            calls.details = update
            return { calls.stopCount += 1 }
        }
        libraries.implement("tonFunding.amount") { args in
            .string(Value.double((args[0].asDouble ?? 0) / 1_000_000_000).text)
        }
        libraries.implement("suggestedPost.dateLabel") { args in .string("Scheduled " + args[0].text) }
        libraries.implementAction("suggestedPost.pickDate") { args, _ in calls.dates.append(args) }
        libraries.implementAction("suggestedPost.topUp") { args, _ in calls.funding.append(args) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.suggested_post.editor"))
        let localization = DefaultEnvironment(strings: [
            "Edit.PostSuggestion.Action.Offer": "Offer %1$@",
            "Star.List.Item.Count_other": "%d Stars",
        ])
        let runtime = LoomRuntime(document: document, environment: localization, initialState: ["mode": .string(mode), "opening": opening], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func details(stars: Int = 200, nanotons: Int = 2_000_000_000) -> Value {
        .record(["stars": .int(stars), "ton": .int(nanotons), "peer": .string("Lab Channel")])
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func search(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(search).first
        }
        return search(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func enter(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(find(runtime, "price"))
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func result(_ currency: String, _ amount: Int, nanos: Int = 0, date: Value = .null) -> Value {
        .record(["currency": .string(currency), "amount": .int(amount), "nanos": .int(nanos), "date": date])
    }

    func testNewOfferClampsAndRemembersEachCurrency() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(find(runtime, "price"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.results.isEmpty)
        calls.details?(details())

        XCTAssertNotNil(find(runtime, "price"))
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5"))
        try enter(runtime, "0")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5"))
        try enter(runtime, "123456789012345678901")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("10000"))
        try enter(runtime, "25")
        try tap(runtime, "ton")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("1"))
        try enter(runtime, "2")
        try tap(runtime, "stars")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("25"))
        try tap(runtime, "ton")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("2"))

        XCTAssertEqual(find(runtime, "estimate")?.style.text, "~6")
        try tap(runtime, "price")
        XCTAssertEqual(calls.results, [result("TON", 2_000_000_000)])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results.count, 1)
        XCTAssertTrue(calls.funding.isEmpty)
    }

    func testDatePickerSavesAndResetsThePublicationDate() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.details?(details())
        try tap(runtime, "date")
        XCTAssertEqual(calls.dates.first, [.string("datePicked"), .string("Edit.PostSuggestion.Date.Title"), .string("Edit.PostSuggestion.Date.Done"), .string("")])
        XCTAssertTrue(runtime.handle("datePicked", [.int(1_800_000_000)]))
        XCTAssertEqual(runtime.value(of: "date"), .int(1_800_000_000))
        try tap(runtime, "date")
        XCTAssertEqual(calls.dates.last?.last, .string("Edit.PostSuggestion.Date.Reset"))
        XCTAssertTrue(runtime.handle("datePicked", [.null]))
        XCTAssertEqual(runtime.value(of: "date"), .null)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [result("XTR", 5)])
    }

    func testInsufficientFundsShakeAndOpenTheMatchingTopUp() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.details?(details(stars: 4, nanotons: 10))
        XCTAssertEqual(find(runtime, "price")?.effectiveForeground, .token("red"))
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "ton")
        XCTAssertEqual(find(runtime, "price")?.effectiveForeground, .token("red"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.funding, [
            [.string("XTR"), .int(5), .int(1)],
            [.string("TON"), .int(1_000_000_000), .int(999_999_990)],
        ])
        XCTAssertEqual(calls.shakes, [[.string("price")], [.string("price")]])
        XCTAssertTrue(calls.results.isEmpty)

        calls.details?(details())
        XCTAssertEqual(find(runtime, "price")?.effectiveForeground, .token("text"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [result("TON", 1_000_000_000)])
    }

    func testCounterofferKeepsItsCurrencyAndExactExistingTonPrice() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "suggest", opening: result("TON", 1_234_567_890))
        calls.details?(details(nanotons: 0))
        XCTAssertNil(find(runtime, "currency"))
        XCTAssertEqual(find(runtime, "price")?.effectiveForeground, .token("text"))
        XCTAssertTrue(runtime.handle("select", [.string("currency"), .int(0)]))
        XCTAssertEqual(runtime.value(of: "currency"), .string("TON"))
        XCTAssertTrue(runtime.handle("datePicked", [.int(1_800_000_000)]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [result("TON", 1_234_567_890, date: .int(1_800_000_000))])
        XCTAssertTrue(calls.funding.isEmpty)
    }

    func testEditDismissesWithoutApplyingAndReleasesTheSource() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "edit", opening: result("XTR", 10, nanos: 500_000_000))
        calls.details?(details())
        XCTAssertNil(find(runtime, "currency"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Edit.PostSuggestion.Action.Update")]))
        calls.details?(details(stars: 10))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.funding, [[.string("XTR"), .int(10), .int(0)]])
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.results, [.null])
        runtime.stopSources()
        XCTAssertEqual(calls.stopCount, 1)
    }

    func testEstimatesPreserveSignedZeroAndNonfiniteValues() throws {
        let calls = Calls()
        let runtime = try screen(calls, opening: result("XTR", 1))
        calls.details?(details())
        for (rate, text) in [(-0.0, "~-0"), (.infinity, "~inf"), (-.infinity, "~-inf"), (.nan, "~nan")] {
            runtime.set("rates", .record(["stars": .double(rate)]))
            XCTAssertEqual(find(runtime, "estimate")?.style.text, text)
        }
    }
}
