import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-091):
// - limits come from app config ton_stargift_resale_amount_min/max, invalid or swapped values fall back to 0.01 / 1,000,000 TON
// - title is the caller's title or FragmentGift.Price.ListOnFragment; close button in the header; width 340
// - the price field is prefilled from initialAmount (nanotons to TON text), limited to 30 characters, accepts only digits, '.' and ','
// - typing is corrected: ',' becomes '.', leading zeros drop, two decimals at most; text with another separator or character keeps the last accepted text
// - a value above the maximum is replaced by the maximum and the field shakes
// - the footer shows the allowed range (FragmentGift.Price.AllowedPrice with min and max)
// - the button reads Star.Nft.Sell.Button.Sell, or FragmentGift.Price.SavePrice when changing the price; it is enabled only for a valid amount, also on appear
// - accept (button, Return) with an invalid or below-minimum amount shakes the field and does not complete
// - accept with a valid amount closes the modal and calls completed(nanotons); the host only accepts a result carrying its token

final class FragmentGiftPriceFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var result: Value?
    }

    private func screen(_ calls: Calls, state: [String: Value] = [:], initialAmount: Value = .null) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.fragment_price.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("fragmentPrice.model") { _, _, update in
            update(.record(["min": .null, "max": .null, "initialAmount": initialAmount]))
            return {}
        }
        libraries.implement("fragmentPrice.displayAmount") { args in
            args.first == .int(10_000_000) ? .string("0.01") : .string("1,000,000")
        }
        libraries.implement("fragmentPrice.result") { args in
            .record(["amount": args[0], "token": .string("t")])
        }
        libraries.implementAction("ui.shake") { args, _ in
            calls.events.append(args.count > 1 && args[1].isTruthy ? "shake \(args[0].text) silent" : "shake \(args[0].text)")
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.events.append("done")
            calls.result = args.first
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "FragmentGift.Price.ListOnFragment")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["titleState"], .string("titleKey"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func visit(_ e: Element) -> Element? {
            if e.style.id == id { return e }
            return e.children.lazy.compactMap(visit).first
        }
        return visit(runtime.root)
    }

    private func button(_ title: String, _ enabled: Bool) -> Value {
        .record(["title": .string(title), "enabled": .bool(enabled), "destructive": .bool(false)])
    }

    func testFreshListingCorrectsClampsAndSubmits() throws {
        let calls = Calls()
        let runtime = try screen(calls, state: ["titleKey": .string("List on Blockchain")])
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("List on Blockchain"))
        let field = try XCTUnwrap(find(runtime, "price"))
        XCTAssertEqual(field.kind, .textField)
        XCTAssertEqual(field.style.limit, 30)
        XCTAssertEqual(field.style.allow, "[0-9.,]")
        XCTAssertEqual(try XCTUnwrap(find(runtime, "range")).style.text, "FragmentGift.Price.AllowedPrice")
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Nft.Sell.Button.Sell", false))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events, ["shake price"])

        runtime.writeBinding(field, .string("007,456"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("7.45"))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Nft.Sell.Button.Sell", true))

        runtime.writeBinding(field, .string("7.4.5"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("7.45"))

        runtime.writeBinding(field, .string("7a"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("7.45"))
        XCTAssertEqual(calls.events, ["shake price"])

        runtime.writeBinding(field, .string("99999999999"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("1000000"))
        XCTAssertEqual(calls.events.last, "shake price silent")
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Nft.Sell.Button.Sell", true))

        runtime.writeBinding(field, .string("12.5"))
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "done")
        XCTAssertEqual(calls.result, .record(["amount": .int(12_500_000_000), "token": .string("t")]))
    }

    func testPrefilledSaveAndBelowMinimum() throws {
        let calls = Calls()
        let runtime = try screen(calls, state: ["changing": .bool(true)], initialAmount: .int(1_234_560_000_000))
        XCTAssertEqual(runtime.value(of: "amountText"), .string("1234.56"))
        XCTAssertEqual(runtime.value(of: "button"), button("FragmentGift.Price.SavePrice", true))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.result, .record(["amount": .int(1_234_560_000_000), "token": .string("t")]))

        let fresh = try screen(Calls())
        XCTAssertEqual(fresh.value(of: "titleKey"), .string("FragmentGift.Price.ListOnFragment"))

        let below = Calls()
        let low = try screen(below, initialAmount: .int(5_000_000))
        XCTAssertEqual(low.value(of: "button"), button("Star.Nft.Sell.Button.Sell", false))
        XCTAssertTrue(low.handle("primary"))
        XCTAssertEqual(below.events, ["shake price"])
        XCTAssertNil(below.result)
    }
}
