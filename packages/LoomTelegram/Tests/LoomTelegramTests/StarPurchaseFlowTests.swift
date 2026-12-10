import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarPurchaseFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var topUpClosed: (() -> Void)?
        var payment: ((Value) -> Void)?
        var actions: [String] = []
        var results: [Value] = []
        var isOpen = true
    }

    private func checkout(kind: String = "bot", balance: Int = 250, photos: Int = 0, videos: Int = 0,
                          merchant: Value = ["title": "Example Merchant"], localizationRevision: Int = 0) -> Value {
        [
            "kind": .string(kind), "item": "Sample Invoice", "merchant": merchant, "localizationRevision": .int(localizationRevision),
            "count": 250, "balance": .int(balance), "balanceNanos": 0,
            "photos": .int(photos), "videos": .int(videos), "avatar": "peer:42", "invoiceHasPhoto": false,
        ]
    }

    private func screen(_ calls: Calls, initial: Value = .null) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.purchase.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("starPurchase.checkout") { _, _, update in
            calls.update = update
            update(initial)
            return { calls.update = nil }
        }
        libraries.implement("format.number") { args in args[0] }
        libraries.implementAction("starPurchase.topUp") { args, call in
            calls.actions.append("topUp")
            calls.topUpClosed = { call.send(args[0].text, []) }
        }
        libraries.implementAction("starPurchase.pay") { [calls] args, call in
            calls.actions.append("pay")
            calls.payment = { [weak calls] result in
                call.send(args[0].text, [result])
                if let calls, !calls.isOpen, case let .record(fields) = result, fields["status"] == .string("failed") {
                    calls.payment = nil
                    calls.results.append(["status": "failed"])
                }
            }
        }
        libraries.implementAction("starPurchase.dismiss") { _, _ in
            calls.isOpen = false
            calls.actions.append("dismiss")
        }
        libraries.implementAction("starPurchase.celebrate") { _, _ in calls.actions.append("celebrate") }
        libraries.implementAction("navigate.link") { args, _ in calls.actions.append("link \(args[0].text)") }
        libraries.implementAction("ui.alert") { args, _ in calls.actions.append("alert \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.actions.append("toast \(args[0].text)") }
        libraries.implementAction("ui.done") { args, _ in
            if let result = args.first, !result.isNull { calls.results.append(result) }
            calls.actions.append("done")
        }
        let encoded = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded()
        XCTAssertEqual(encoded, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        let document = try Document(data: encoded)
        XCTAssertEqual(document.meta["analytics"], .string("stars.payment"))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        let environment = DefaultEnvironment(strings: [
            "Checkout.ErrorInvoiceAlreadyPaid": "You have already paid for this item.",
            "Peer.DeletedUser": "Deleted Account",
            "Star.Purchase.Success": "You acquired %1$@ in %2$@ %3$@.",
            "Star.Purchase.Text": "Buy %1$@ from %2$@ %3$@?",
            "Star.Purchase.Text.In_other": "for %d Stars",
            "Star.List.Item.Count_other": "%d Stars",
            "Star.Purchase.PaidMedia.Success": "You unlocked media for %3$@.",
            "Star.Purchase.PaidMedia.Text": "Unlock %1$@ in %2$@ %3$@?",
            "Stars.Transfer.Photos_other": "%d photos",
            "Stars.Transfer.MediaAnd": "%1$@ and %2$@",
            "Stars.Transfer.Videos_other": "%d videos",
            "Stars.Purchase.Subscribe.Success": "Subscribed to %1$@.",
            "Star.Transaction.BotTos": "[Terms](https://telegram.org)",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var match: Element?
        func visit(_ element: Element) {
            if element.style.id == id { match = element }
            if match == nil { element.children.forEach(visit) }
        }
        visit(runtime.root)
        return match
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    private func flushReplies() {
        let delivered = expectation(description: "Loom handled queued replies")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testLoadingCanBeDismissedWithoutStartingPayment() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNotNil(element(runtime, "loading"))
        XCTAssertNil(element(runtime, "pay"))
        runtime.handle("primary")
        runtime.handle("close")
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "cancelled"]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testIdleCheckoutReturnsOnlyCancelled() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout())
        try tap(runtime, "close")
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "cancelled"]])
    }

    func testLiveBalanceRoutesToTopUpAndThenPaysOnlyOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout(balance: 100))
        try tap(runtime, "pay")
        try tap(runtime, "pay")
        XCTAssertEqual(calls.actions, ["topUp"])
        XCTAssertEqual(runtime.value(of: "attempt"), .string("topUp"))
        calls.update?(checkout())
        try tap(runtime, "pay")
        XCTAssertEqual(calls.actions, ["topUp"])
        calls.topUpClosed?()
        flushReplies()
        try tap(runtime, "pay")
        try tap(runtime, "pay")
        let paid: Value = ["status": "paid", "receiptPeer": "42", "receiptNamespace": 0, "receiptId": 123]
        calls.payment?(paid)
        calls.payment?(paid)
        flushReplies()
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["topUp", "pay", "toast You acquired Sample Invoice in Example Merchant for 250 Stars.", "dismiss", "done"])
        XCTAssertEqual(calls.results, [paid])
        XCTAssertEqual(runtime.value(of: "paymentDetails"), .null)
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testClosingDuringTopUpReturnsCancelled() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout(balance: 0))
        try tap(runtime, "pay")
        runtime.handle("close")
        calls.topUpClosed?()
        flushReplies()
        XCTAssertEqual(calls.actions, ["topUp", "dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "cancelled"]])
    }

    func testClosingAfterFailedAttemptsReturnsOnlyFailed() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout())
        try tap(runtime, "pay")
        calls.payment?(["status": "failed", "reason": "alreadyPaid"])
        flushReplies()
        XCTAssertEqual(calls.actions, ["pay", "toast You have already paid for this item."])
        XCTAssertEqual(runtime.value(of: "attempt"), .string(""))
        XCTAssertEqual(runtime.value(of: "paymentDetails"), .null)
        XCTAssertEqual(runtime.value(of: "failed"), .bool(true))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
        XCTAssertTrue(calls.results.isEmpty)
        try tap(runtime, "pay")
        calls.payment?(["status": "failed", "reason": "serverProvided", "message": "Server payment error"])
        flushReplies()
        XCTAssertTrue(calls.results.isEmpty)
        try tap(runtime, "close")
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["pay", "toast You have already paid for this item.", "pay", "toast Server payment error", "dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "failed"]])
    }

    func testRetryAfterFailureReturnsPaid() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout())
        try tap(runtime, "pay")
        calls.payment?(["status": "failed", "reason": "serverProvided", "message": "Server payment error"])
        flushReplies()
        XCTAssertTrue(calls.results.isEmpty)

        try tap(runtime, "pay")
        XCTAssertEqual(runtime.value(of: "failed"), .bool(false))
        let paid: Value = ["status": "paid"]
        calls.payment?(paid)
        flushReplies()
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["pay", "toast Server payment error", "pay", "toast You acquired Sample Invoice in Example Merchant for 250 Stars.", "dismiss", "done"])
        XCTAssertEqual(calls.results, [paid])
    }

    func testPaymentKeepsTheMerchantTitleFromTheCheckoutItStartedWith() throws {
        let calls = Calls()
        let merchant: Value = ["kind": "user"]
        let runtime = try screen(calls, initial: checkout(merchant: merchant))
        let environment = try XCTUnwrap(runtime.environment as? DefaultEnvironment)
        XCTAssertEqual(element(runtime, "description")?.style.text, "Buy Sample Invoice from Deleted Account for 250 Stars?")
        try tap(runtime, "pay")

        environment.strings["Peer.DeletedUser"] = "Removed Account"
        runtime.refreshEnvironment()
        XCTAssertEqual(element(runtime, "description")?.style.text, "Buy Sample Invoice from Deleted Account for 250 Stars?")

        calls.update?(checkout(merchant: merchant, localizationRevision: 1))
        XCTAssertEqual(element(runtime, "description")?.style.text, "Buy Sample Invoice from Removed Account for 250 Stars?")

        calls.payment?(["status": "paid"])
        flushReplies()
        XCTAssertEqual(calls.actions, ["pay", "toast You acquired Sample Invoice in Deleted Account for 250 Stars.", "dismiss", "done"])
    }

    func testDetachedChannelPaymentReturnsDestinationAndCelebrates() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout(kind: "subscription"))
        XCTAssertEqual(element(runtime, "title")?.style.text, "Stars.Purchase.Subscribe")
        try tap(runtime, "pay")
        runtime.handle("close")
        runtime.handle("closed")
        XCTAssertEqual(runtime.value(of: "detached"), .bool(true))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(false))
        XCTAssertTrue(calls.results.isEmpty)
        let paid: Value = ["status": "paid", "destination": "9223372036854775807"]
        calls.payment?(paid)
        flushReplies()
        XCTAssertEqual(calls.actions, ["pay", "dismiss", "done", "toast Subscribed to Example Merchant.", "celebrate", "done"])
        XCTAssertEqual(calls.results, [paid])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testForcedCloseDuringPaymentSettlesFailureWithoutFeedbackOrAnotherClose() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout())
        try tap(runtime, "pay")
        runtime.handle("closed")
        XCTAssertTrue(calls.results.isEmpty)
        let failure: Value = ["status": "failed", "reason": "paymentFailed"]
        calls.payment?(failure)
        flushReplies()
        runtime.handle("payment", [failure])
        runtime.handle("closed")
        XCTAssertEqual(calls.actions, ["pay", "dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "failed"]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testLockedMediaUsesPluralCopyAndShowsSuccessEvenIfBalanceReloads() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout(kind: "paidMedia", photos: 2, videos: 3))
        XCTAssertEqual(element(runtime, "description")?.style.text, "Unlock **2 photos** and **3 videos** in Example Merchant for 250 Stars?")
        guard case let .record(particles)? = element(runtime, "paidArtworkParticles")?.style.particles else {
            return XCTFail("Expected the paid artwork particle effect")
        }
        XCTAssertEqual(particles["style"], .string("spoiler"))
        XCTAssertEqual(particles["stationary"], .bool(true))
        XCTAssertEqual(particles["revealed"], .bool(false))
        try tap(runtime, "pay")
        calls.update?(.null)
        let paid: Value = ["status": "paid"]
        calls.payment?(paid)
        flushReplies()
        XCTAssertEqual(calls.actions, ["pay", "toast You unlocked media for 250 Stars.", "celebrate", "dismiss", "done"])
        XCTAssertEqual(calls.results, [paid])
    }

    func testPayButtonUsesLegacySpacing() throws {
        for (kind, gap) in [("bot", 30.0), ("botSubscription", 60.0)] {
            let runtime = try screen(Calls(), initial: checkout(kind: kind))
            let description = try XCTUnwrap(element(runtime, "description"))
            let pay = try XCTUnwrap(element(runtime, "pay"))
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 300))
            XCTAssertTrue(description.layoutParent === pay.layoutParent)
            XCTAssertEqual(pay.frame.minY - description.frame.maxY, gap, accuracy: 0.01, kind)
        }
    }

    func testBotSubscriptionOpensTermsAndMissingFormIsDismissible() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: checkout(kind: "botSubscription"))
        XCTAssertEqual(element(runtime, "title")?.style.text, "Sample Invoice")
        let terms = try XCTUnwrap(element(runtime, "terms"))
        runtime.perform(action: try XCTUnwrap(terms.style.onLink), on: terms, arguments: ["https://telegram.org"])
        calls.update?(["unavailable": true])
        XCTAssertNil(element(runtime, "pay"))
        try tap(runtime, "close")
        XCTAssertEqual(calls.actions, ["link https://telegram.org", "alert Checkout.ErrorPaymentFailed", "dismiss", "done"])
        XCTAssertEqual(calls.results, [["status": "failed"]])
    }
}
