import Foundation
import LoomPluginsTestSupport
import XCTest
@testable import LoomPluginsCore

final class PluginPaymentRuleTests: XCTestCase {
    private var files: [String: Data] {
        get throws {
            try pluginFixtureFiles(id: "org.example.shop", name: "Farm", source: "import plugin\nstate context = [:]\non buy(link) { let _ = await plugin.pay(link) }\nText(\"Shop\")", engine: "1.9.0",
                                   permissions: pluginFixturePermissions(["bot.call", "payments"], reason: "Buy seeds for Stars"),
                                   bot: ["username": "terminal_farm_game", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff"])
        }
    }

    private final class SilentBackend: LoomPluginPaymentBackend {
        var cancelledLookups = 0
        func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void { { self.cancelledLookups += 1 } }
        func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void { {} }
        func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void) {}
    }

    func testReviewCountsThePaymentsGrantAndNamesTheBot() throws {
        let package = try LoomPluginPackage(files: files)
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
        let backend = SilentBackend()
        var refusal: LoomPluginPaymentRefusal?
        _ = LoomPluginPayments.check(slug: "abc", bot: LoomPluginManifest.Bot(username: "terminal_farm_game", origin: "https://app1.tgcloud.ai", key: String(repeating: "ab", count: 16), longPoll: nil),
                                     backend: backend, timeout: 0.1) { refusal = $0 }
        let deadline = Date(timeIntervalSinceNow: 5)
        while refusal == nil, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(refusal, .timeout)
        XCTAssertEqual(backend.cancelledLookups, 1)
    }
}
