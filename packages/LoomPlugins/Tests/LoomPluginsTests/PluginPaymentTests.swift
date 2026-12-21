import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginPaymentTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let farmBot: Int64 = 7_001
    private let link = "https://t.me/$xUkWr5u5WEgBAgAA7wSvfqsWQ5Y"
    private let slug = "xUkWr5u5WEgBAgAA7wSvfqsWQ5Y"
    private let bot: JSON = ["username": "terminal_farm_game", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff"]

    private let source = """
    import plugin
    state context = [:]
    state paid = "none"
    on buy(link) {
        paid = await plugin.pay(link)
    }
    Text("Shop")
    """

    private final class Backend: LoomPluginPaymentBackend {
        var invoices: [String: LoomPluginInvoice] = [:], bots: [String: Int64] = [:], answers = true, lookups = 0, cancelledLookups = 0
        var presented: [LoomPluginPaymentRequest] = [], complete: ((LoomPluginPaymentStatus) -> Void)?
        func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void {
            lookups += 1; if answers { complete(invoices[slug]) }; return { self.cancelledLookups += 1 }
        }
        func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void { if answers { complete(bots[username]) }; return {} }
        func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void) { presented.append(request); self.complete = complete }
    }

    private func files(grants: [String] = ["bot.call", "payments"], engine: String = "1.9.0", bot: JSON? = nil,
                       source: String? = nil) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.shop", name: "Farm", source: source ?? self.source, engine: engine,
                               permissions: pluginFixturePermissions(grants, reason: "Buy seeds for Stars"),
                               bot: bot ?? (grants.contains("bot.call") ? self.bot : nil))
    }

    private func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return condition()
    }

    private func open(grants: Set<String> = ["bot.call", "payments"]) throws -> (LoomPluginRuntime, LoomPluginSession, LoomView, Backend) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files())
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-pay-"))
        try registry.install(registry.prepare(package), consent: grants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let backend = Backend()
        backend.invoices[slug] = LoomPluginInvoice(botID: farmBot, currency: "XTR", amount: 50, recurring: false)
        backend.bots["terminal_farm_game"] = farmBot
        runtime.paymentBackend = backend
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 400, height: 300)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return (runtime, session, view, backend)
    }

    private func buy(_ view: LoomView, _ link: String? = nil, directInput: Bool = true) {
        view.runtime.set("paid", .string("pending"))
        view.handle("buy", [.string(link ?? self.link)], directInput: directInput)
    }

    private func outcome(_ view: LoomView) -> String? {
        guard waitFor({ view.runtime.value(of: "paid") != .string("pending") }) else { return "pending" }
        return view.runtime.value(of: "paid")?.asString
    }

    func testPayNeedsThePaymentsGrantABotAndEngineOneNine() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["bot.call"]))) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("Declare a bot and the payments permission to call plugin.pay"))
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["payments"], source: "state context = [:]\nText(\"x\")"))) {
            XCTAssertTrue("\($0)".contains("payments needs a bot"), "\($0)")
        }
        let declared = try LoomPluginPackage(files: files())
        XCTAssertEqual(LoomPluginEngine.payments.description, "1.9.0")
        XCTAssertEqual(LoomPluginEngine.needs(declared).map(\.version).max(), LoomPluginEngine.payments)
        XCTAssertNoThrow(try LoomPluginEngine.check(declared))
        let old = try LoomPluginPackage(files: files(engine: "1.8.0"))
        XCTAssertThrowsError(try LoomPluginEngine.check(old)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("the payments permission (1.9.0)"), text)
            XCTAssertTrue(text.contains("plugin.pay in main (1.9.0)"), text)
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.9.0\""), text)
        }
        let grantOnly = try LoomPluginPackage(files: files(engine: "1.8.0", source: "state context = [:]\nText(\"x\")"))
        XCTAssertEqual(LoomPluginEngine.needs(grantOnly).map(\.version).max(), LoomPluginEngine.payments)
    }

    func testReviewCountsThePaymentsGrantAndNamesTheBot() throws {
        let package = try LoomPluginPackage(files: files())
        let done = expectation(description: "review")
        LoomPluginReview.analyze(package) { review in
            XCTAssertFalse(review.unused.contains("payments"))
            let finding = review.assessment(for: ["payments"]).findings.first { $0.key == "Payments" }
            XCTAssertEqual(finding?.severity, .moderate)
            XCTAssertEqual(finding?.arguments, ["@terminal_farm_game"])
            XCTAssertFalse(review.assessment(for: ["bot.call"]).findings.contains { $0.key == "Payments" })
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testOnlyInvoiceLinksAreAccepted() {
        let valid = [
            "https://t.me/$xUkWr5u5WEgBAgAA7wSvfqsWQ5Y": "xUkWr5u5WEgBAgAA7wSvfqsWQ5Y",
            "t.me/$abc-DEF_123": "abc-DEF_123",
            "https://telegram.me/$abc": "abc",
            "https://T.ME/$abc": "abc",
            "https://t.me/invoice/abc": "abc",
            "telegram.dog/invoice/abc": "abc",
            "tg://invoice?slug=abc": "abc"
        ]
        for (link, slug) in valid {
            XCTAssertEqual(LoomPluginPayments.slug(link), slug, link)
        }
        let invalid = [
            "", "abc", "$abc", "http://t.me/$abc", "https://t.me/abc", "https://t.me/$", "https://t.me/$abc/x",
            "https://t.me/$abc?start=1", "https://t.me/$abc#x", "https://example.com/$abc", "https://t.me.evil.com/$abc",
            "https://user@t.me/$abc", "https://t.me:8443/$abc", "https://t.me/invoice/", "https://t.me/invoice/a/b",
            "https://t.me/$ab%20c", "https://t.me/$ab.c", "tg://invoice?slug=abc&x=1", "tg://invoice", "tg://resolve?domain=abc",
            "tg://invoice?slug=a.b", "ftp://t.me/$abc", "https://t.me/$" + String(repeating: "a", count: LoomPluginPayments.slugBytes + 1),
            "https://t.me/$" + String(repeating: "a", count: LoomPluginPayments.linkBytes)
        ]
        for link in invalid {
            XCTAssertNil(LoomPluginPayments.slug(link), link)
        }
    }

    func testTheInvoiceMustBelongToTheDeclaredBotAndBeInStars() {
        let invoice = LoomPluginInvoice(botID: 7, currency: "XTR", amount: 50, recurring: false)
        XCTAssertNil(LoomPluginPayments.verify(invoice, declaredBotID: 7))
        XCTAssertEqual(LoomPluginPayments.verify(invoice, declaredBotID: 8), .otherBot)
        XCTAssertEqual(LoomPluginPayments.verify(invoice, declaredBotID: nil), .unknownBot)
        XCTAssertEqual(LoomPluginPayments.verify(invoice, declaredBotID: 0), .unknownBot)
        XCTAssertEqual(LoomPluginPayments.verify(nil, declaredBotID: 7), .noInvoice)
        XCTAssertEqual(LoomPluginPayments.verify(.init(botID: 7, currency: "XTR", amount: 0, recurring: false), declaredBotID: 7), .noInvoice)
        XCTAssertEqual(LoomPluginPayments.verify(.init(botID: 7, currency: "USD", amount: 500, recurring: false), declaredBotID: 7), .notStars)
        XCTAssertEqual(LoomPluginPayments.verify(.init(botID: 7, currency: "XTR", amount: 50, recurring: true), declaredBotID: 7), .recurring)
    }

    func testTheCheckTimesOutAndCancelsItsLookups() {
        let backend = Backend()
        backend.answers = false
        var refusal: LoomPluginPaymentRefusal?
        _ = LoomPluginPayments.check(slug: slug, bot: LoomPluginManifest.Bot(username: "terminal_farm_game", origin: "https://app1.tgcloud.ai", key: String(repeating: "ab", count: 16), longPoll: nil),
                                     backend: backend, timeout: 0.1) { refusal = $0 }
        XCTAssertTrue(waitFor { refusal != nil })
        XCTAssertEqual(refusal, .timeout)
        XCTAssertEqual(backend.cancelledLookups, 1)
    }

    func testAnotherBotsInvoiceOrMissingGrantNeverOpensTheSheet() throws {
        let (runtime, session, view, backend) = try open()
        var clock = ProcessInfo.processInfo.systemUptime
        runtime.uptime = { clock }
        for invoice in [LoomPluginInvoice(botID: 9_999, currency: "XTR", amount: 50, recurring: false),
                        LoomPluginInvoice(botID: farmBot, currency: "USD", amount: 500, recurring: false),
                        LoomPluginInvoice(botID: farmBot, currency: "XTR", amount: 50, recurring: true)] {
            clock += 1; backend.invoices[slug] = invoice; buy(view)
            XCTAssertEqual(outcome(view), "failed", "\(invoice)")
        }
        XCTAssertTrue(runtime.registry.journal(session.id).contains { $0.operation == "plugin.pay" && !$0.allowed })
        clock += 1; backend.invoices[slug] = LoomPluginInvoice(botID: farmBot, currency: "XTR", amount: 50, recurring: false); backend.bots = [:]
        buy(view); XCTAssertEqual(outcome(view), "failed")
        clock += 1; backend.bots["terminal_farm_game"] = farmBot
        buy(view, "https://t.me/other_bot?start=pay"); XCTAssertEqual(outcome(view), "failed")
        XCTAssertTrue(backend.presented.isEmpty && backend.lookups == 4)

        let (_, _, deniedView, deniedBackend) = try open(grants: ["bot.call"])
        buy(deniedView)
        XCTAssertEqual(outcome(deniedView), "failed")
        XCTAssertTrue(deniedBackend.lookups == 0 && deniedBackend.presented.isEmpty)
    }

    func testPayNeedsAFreshUserActionOneSheetAtATimeAndCoolsDownAfterCancel() throws {
        let (runtime, session, view, backend) = try open()
        var clock = ProcessInfo.processInfo.systemUptime
        runtime.uptime = { clock }

        buy(view, directInput: false)
        XCTAssertEqual(outcome(view), "failed")
        XCTAssertEqual(backend.lookups, 0)

        buy(view)
        XCTAssertTrue(waitFor { backend.presented.count == 1 })
        XCTAssertEqual(backend.presented.first?.slug, slug)
        XCTAssertEqual(backend.presented.first?.pluginID, session.id)
        XCTAssertEqual(backend.presented.first?.bot.username, "terminal_farm_game")
        let first = backend.complete
        view.runtime.set("paid", .string("pending"))
        view.handle("buy", [.string(link)])
        XCTAssertEqual(outcome(view), "failed")
        buy(view)
        XCTAssertEqual(outcome(view), "failed")
        XCTAssertEqual(backend.presented.count, 1)
        first?(.cancelled)
        XCTAssertTrue(waitFor { view.runtime.value(of: "paid") == .string("cancelled") })

        buy(view)
        XCTAssertEqual(outcome(view), "failed")
        clock += LoomPluginPayments.cancelCooldown
        buy(view)
        XCTAssertTrue(waitFor { backend.presented.count == 2 })
        backend.complete?(.failed)
        XCTAssertEqual(outcome(view), "failed")
        buy(view)
        XCTAssertTrue(waitFor { backend.presented.count == 3 })
        backend.complete?(.paid)
        XCTAssertEqual(outcome(view), "paid")
        XCTAssertTrue(runtime.registry.journal(session.id).contains { $0.operation == "plugin.pay" && $0.allowed })
    }
}
