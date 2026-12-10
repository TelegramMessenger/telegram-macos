import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarGiftOnchainOfferFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var menuItems: Value = .null
        var publishBalance: ((Value) -> Void)?
        var rate = 3.0
    }

    private func formatTon(_ nanotons: Int64) -> String {
        let whole = nanotons / 1_000_000_000
        let fraction = nanotons % 1_000_000_000
        guard fraction != 0 else { return "\(whole)" }
        let padded = String(format: "%09lld", fraction)
        let trimmed = String(padded.reversed().drop(while: { $0 == "0" }).reversed())
        return "\(whole).\(trimmed)"
    }

    private func screen(_ calls: Calls, initialAmount: String = "", initialDuration: Int = 86400, initialBalance: Value? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.onchain_offer.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("onchainOffer.formatAmount") { args in
            guard let amount = args.first?.asInt else { return .string("") }
            return .string(self.formatTon(Int64(amount)))
        }
        libraries.implement("onchainOffer.fiatEstimate") { args in
            guard let amount = args.first?.asInt, calls.rate > 0 else { return .string("") }
            return .string("$\(Int((Double(amount) / 1_000_000_000 * calls.rate).rounded()))")
        }
        libraries.implementSource("onchainOffer.balance") { _, _, update in
            calls.publishBalance = update
            if let initialBalance { update(initialBalance) }
            return { calls.publishBalance = nil }
        }
        libraries.implementAction("onchainOffer.syncDraft") { args, _ in
            calls.events.append("syncDraft \(args[0].text) \(args[1].text)")
        }
        libraries.implementAction("onchainOffer.submit") { args, _ in
            calls.events.append("submit \(args[0].text) \(args[1].text) \(args[2].text)")
        }
        libraries.implementAction("onchainOffer.deposit") { _, _ in
            calls.events.append("deposit")
        }
        libraries.implementAction("onchainOffer.markClosed") { _, _ in
            calls.events.append("markClosed")
        }
        libraries.implementAction("ui.shake") { args, _ in
            calls.events.append("shake \(args[0].text)")
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.events.append("menu \(args[0].text)")
            calls.menuItems = args[1]
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.events.append("done")
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "StarGift.Nft.OfferToBuy")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("StarGift.Nft.OfferToBuy"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.offer"))

        let environment = DefaultEnvironment(strings: [
            "StarGift.OnchainOffer.OfferAmount": "Offer %@",
            "TonAmountFormat.Gram": "%@ Gram",
            "TonAmountFormat.Grams": "%@ Grams",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: [
            "giftTitle": .string("Desk Calendar"),
            "giftNumber": .int(234),
            "amountText": .string(initialAmount),
            "duration": .int(initialDuration),
        ], libraries: libraries, trust: .app)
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

    private func spanText(_ element: Element) -> String {
        if let list = element.style.spans.asList {
            return list.compactMap { item -> String? in
                guard case let .record(fields) = item else { return nil }
                return fields["text"]?.asString
            }.joined()
        }
        return element.style.text
    }

    func testInitialStateValidationFilteringAndProceeds() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialBalance: .int(10_000_000_000))
        let field = try XCTUnwrap(find(runtime, "amount"))
        XCTAssertEqual(field.kind, .textField)
        XCTAssertEqual(field.style.limit, 17)
        XCTAssertEqual(runtime.value(of: "button"), button("StarGift.Nft.OfferToBuy", false))
        XCTAssertNil(find(runtime, "fiat"))
        let initialHelp = try XCTUnwrap(find(runtime, "help"))
        XCTAssertTrue(spanText(initialHelp).contains("Desk Calendar #234."))
        XCTAssertFalse(spanText(initialHelp).contains("StarGift.OnchainOffer.FeeIncludedOwnerReceives"))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events, ["shake amount"])

        runtime.writeBinding(field, .string("0.5abc"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("0.5"))
        XCTAssertEqual(runtime.value(of: "button"), button("StarGift.Nft.OfferToBuy", false))
        let limitsHelp = try XCTUnwrap(find(runtime, "help"))
        XCTAssertEqual(limitsHelp.style.text, "StarGift.OnchainOffer.OfferAmountLimits")
        XCTAssertEqual(limitsHelp.style.foreground, .token("red"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events.suffix(2), ["syncDraft 0.5 86400", "shake amount"])

        runtime.writeBinding(field, .string("5"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 5 Grams", true))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "fiat")).style.text, "$15")
        let validHelp = try XCTUnwrap(find(runtime, "help"))
        XCTAssertTrue(spanText(validHelp).contains("StarGift.OnchainOffer.FeeIncludedOwnerReceives"))
    }

    func testInsufficientFundsDepositLinkSubmitGuardAndBalanceUpdates() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialBalance: .int(10_000_000_000))
        let field = try XCTUnwrap(find(runtime, "amount"))

        runtime.writeBinding(field, .string("50"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 50 Grams", false))
        let help = try XCTUnwrap(find(runtime, "help"))
        XCTAssertEqual(help.style.text, "StarGift.OnchainOffer.InsufficientFunds")
        XCTAssertEqual(help.style.foreground, .token("red"))

        XCTAssertTrue(runtime.handle("link", [.string("deposit")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "preparing"), .bool(true))
        XCTAssertEqual(runtime.value(of: "button"), button("StarGift.OnchainOffer.Preparing", false))
        XCTAssertEqual(calls.events, ["syncDraft 50 86400", "submit offerSettled 50 86400"])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("link", [.string("deposit")]))
        XCTAssertEqual(calls.events.count, 2)

        XCTAssertTrue(runtime.handle("offerSettled"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "preparing"), .bool(false))
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 50 Grams", false))

        try XCTUnwrap(calls.publishBalance)(.int(60_000_000_000))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 50 Grams", true))
        XCTAssertTrue(spanText(try XCTUnwrap(find(runtime, "help"))).contains("StarGift.OnchainOffer.FeeIncludedOwnerReceives"))
    }

    func testDurationMenuPrefilledReopenBalanceTapAndClose() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialAmount: "2", initialDuration: 43200, initialBalance: .null)
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 2 Grams", true))

        let durationRow = try XCTUnwrap(find(runtime, "duration"))
        runtime.perform(action: try XCTUnwrap(durationRow.style.onTap), on: durationRow)
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["menu durationPicked"])
        XCTAssertEqual(calls.menuItems.asList?.count, 6)

        XCTAssertTrue(runtime.handle("durationPicked", [.int(172800)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "duration"), .int(172800))
        XCTAssertEqual(calls.events.last, "syncDraft 2 172800")

        XCTAssertTrue(runtime.handle("durationPicked", [.int(999)]))
        XCTAssertEqual(runtime.value(of: "duration"), .int(172800))

        XCTAssertTrue(runtime.handle("balanceTap"))
        XCTAssertEqual(calls.events.last, "deposit")

        try XCTUnwrap(calls.publishBalance)(.int(1_000_000_000))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), button("Offer 2 Grams", false))
        XCTAssertTrue(runtime.handle("balanceTap"))
        XCTAssertEqual(calls.events.last, "submit offerSettled 2 172800")

        XCTAssertTrue(runtime.handle("balanceTap"))
        XCTAssertEqual(calls.events.filter { $0 == "deposit" }.count, 1)

        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(Array(calls.events.suffix(2)), ["markClosed", "done"])
    }

    func testFieldSubmitContextMenuAndUnattachedLibrarySafety() throws {
        let calls = Calls()
        let runtime = try screen(calls, initialBalance: .int(10_000_000_000))
        let field = try XCTUnwrap(find(runtime, "amount"))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["shake amount"])

        runtime.writeBinding(field, .string("3,5"))
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
        XCTAssertEqual(calls.events.suffix(2), ["syncDraft 3,5 86400", "submit offerSettled 3,5 86400"])

        let durationRow = try XCTUnwrap(find(runtime, "duration"))
        runtime.perform(action: try XCTUnwrap(durationRow.style.onMenu), on: durationRow)
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "menu durationPicked")

        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.onchain_offer.loom"), encoding: .utf8)
        let bareLibraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: bareLibraries, trust: .app).encoded())
        let bareRuntime = LoomRuntime(document: document, libraries: bareLibraries, trust: .app)
        bareRuntime.activateSources()
        _ = bareRuntime.flush()
        XCTAssertTrue(bareRuntime.handle("appear"))
        _ = bareRuntime.flush()
        XCTAssertEqual(bareRuntime.value(of: "button"), button("StarGift.Nft.OfferToBuy", false))
        XCTAssertNil(find(bareRuntime, "fiat"))
    }
}
