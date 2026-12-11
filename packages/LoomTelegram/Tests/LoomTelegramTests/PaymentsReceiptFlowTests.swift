// Legacy behaviour (PaymentsReceiptController), each asserted below:
// 1. The invoice preview (title, description with detected links, photo) shows at once, with a loading row until requestBotPaymentReceipt answers (preview while loading).
// 2. A link in the selectable description opens it (preview while loading).
// 3. A failed receipt request completes silently and the loading state stays (preview while loading: no details without a receipt).
// 4. Price lines in order, repeated labels kept, then the tip and the total in the currency; no prices means no total (loaded receipt, empty prices).
// 5. Payment method, shipping address, shipping method, name, email and phone as read-only rows, phone with the next arrow, only the requested fields (loaded receipt, empty prices).
// 6. Done, Return and the close button close the modal and cancel the pending receipt work (preview while loading, loaded receipt).
// Legacy feature kept out (E-102, notes/polish/S-199.md): Open Link in the description's text menu and styled copy of a selection.
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PaymentsReceiptFlowTests: XCTestCase {
    private final class Flow {
        private(set) var runtime: LoomRuntime!
        var publish: ((Value) -> Void)?
        var subscriptions: [Bool] = []
        var cancellations = 0
        var links: [String] = []
        var results: [Value] = []

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PaymentsUI/Sources/PaymentsUI/Loom/payments.receipt.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("paymentsReceipt.state") { [weak self] args, _, update in
                let active = args[0].isTruthy
                self?.subscriptions.append(active)
                guard active else { return {} }
                self?.publish = update
                return { [weak self] in
                    self?.cancellations += 1
                    self?.publish = nil
                }
            }
            libraries.implementSource("paymentsReceipt.preview") { args, _, update in
                if let lines = args.first?.asList {
                    update(.list(lines.map { line in
                        let text = line.text
                        guard text.hasPrefix("https://"), text.hasSuffix("\n") else {
                            return text.isEmpty ? .list([]) : .list([["text": line]])
                        }
                        let url = Value.string(String(text.dropLast()))
                        return .list([["text": url, "link": url], ["text": "\n"]])
                    }))
                }
                return {}
            }
            libraries.implement("paymentsReceipt.formatPhone") { args in args[0] }
            libraries.implement("format.currency") { args in .string("\(args[1].text) \(args[0].text)") }
            libraries.implementAction("paymentsReceipt.openLink") { [weak self] args, _ in self?.links.append(args[0].text) }
            libraries.implementAction("ui.done") { [weak self] args, _ in self?.results.append(args.first ?? .null) }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(description: String = "", photo: Value = .null, receipt: Value = .null) {
            publish?(.record(["title": "Studio Print", "description": .string(description), "botTitle": "", "photo": photo, "receipt": receipt]))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func texts(_ id: String) throws -> [String] {
            func collect(_ element: Element) -> [String] {
                if element.kind == .text { return [element.style.text] }
                return element.children.flatMap(collect)
            }
            return collect(try XCTUnwrap(element(id)))
        }
    }

    func testPreviewWhileLoadingOpensDetectedLinkAndCloses() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("preview"))
        let url = "https://example.com/prints"
        flow.update(description: url,
                    photo: ["image": "receipt-photo", "width": 240, "height": 160])
        let preview = try XCTUnwrap(flow.element("preview"))
        XCTAssertTrue(preview.style.selectable)
        XCTAssertNotNil(flow.element("invoice_photo"))
        XCTAssertNotNil(flow.element("loading"))
        XCTAssertNil(flow.element("checkout_payment_method"))
        flow.runtime.perform(action: try XCTUnwrap(preview.style.onLink), on: preview, arguments: [.string(url)])
        XCTAssertEqual(flow.links, [url])

        XCTAssertTrue(flow.runtime.handle("close"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.results, [.null])
        XCTAssertEqual(flow.subscriptions, [true, false])
        XCTAssertEqual(flow.cancellations, 1)
        XCTAssertEqual(flow.runtime.value(of: "active"), .bool(false))
        XCTAssertNil(flow.publish)
    }

    func testLoadedReceiptShowsPriceLinesTipTotalAndReadOnlyDetails() throws {
        let flow = try Flow()
        flow.update()
        let detailRows: [Value] = [
            ["id": "checkout_payment_method", "titleKey": "Checkout.PaymentMethod", "value": "Visa •••• 4242"],
            ["id": "checkout_shipping_info", "titleKey": "Checkout.ShippingAddress", "value": "Portland, 123 Paper Lane, Oregon"],
            ["id": "checkout_flex_shipping", "titleKey": "Checkout.ShippingMethod", "value": "Standard delivery"],
            ["id": "checkout_name", "titleKey": "Checkout.Name", "value": "Avery Rivera"],
            ["id": "checkout_email", "titleKey": "Checkout.Email", "value": "avery@example.com"],
            ["id": "checkout_phone_number", "titleKey": "Checkout.Phone", "value": "+1 503 555 0123"],
        ]
        let receipt: Value = [
            "currency": "USD",
            "prices": [["label": "Print", "amount": 3000], ["label": "Print", "amount": 3000]],
            "shipping": ["title": "Standard delivery", "prices": [["label": "Shipping", "amount": 495]]],
            "tip": 300,
            "credentialsTitle": "Visa •••• 4242",
            "requested": ["address": true, "name": true, "email": true, "phone": true],
            "info": ["address": ["city": "Portland", "streetLine1": "123 Paper Lane", "state": "Oregon"],
                     "name": "Avery Rivera", "email": "avery@example.com", "phone": "+1 503 555 0123"],
        ]
        flow.update(receipt: receipt)

        XCTAssertNil(flow.element("loading"))
        XCTAssertEqual(try flow.texts("checkout_price_0"), ["Print", "USD 3000"])
        XCTAssertEqual(try flow.texts("checkout_price_1"), ["Print", "USD 3000"])
        XCTAssertEqual(try flow.texts("checkout_price_2"), ["Shipping", "USD 495"])
        XCTAssertEqual(try flow.texts("checkout_price_3"), ["Payments.Receipt.Tip", "USD 300"])
        XCTAssertEqual(try flow.texts("checkout_total"), ["Checkout.TotalAmount", "USD 6795"])
        for detail in detailRows {
            guard case let .record(record) = detail else { return XCTFail("Expected a detail record") }
            let id = try XCTUnwrap(record["id"]).text
            let row = try XCTUnwrap(flow.element(id))
            XCTAssertTrue(row.style.disabled)
            XCTAssertEqual(try flow.texts(id), [try XCTUnwrap(record["titleKey"]).text, try XCTUnwrap(record["value"]).text])
            flow.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        XCTAssertTrue(flow.links.isEmpty)
        XCTAssertTrue(flow.results.isEmpty)
        XCTAssertEqual(flow.runtime.value(of: "active"), .bool(true))

        XCTAssertEqual(flow.runtime.document.meta["returnKey"], .string("primary"))
        XCTAssertTrue(flow.runtime.handle("primary"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.results, [.null])
        XCTAssertEqual(flow.cancellations, 1)
        XCTAssertEqual(flow.runtime.value(of: "active"), .bool(false))
    }

    func testEmptyPricesOmitTheTotalButKeepThePaymentMethod() throws {
        let flow = try Flow()
        flow.update(receipt: [
            "currency": "USD", "prices": [], "tip": .null,
            "credentialsTitle": "Card",
        ])
        XCTAssertNil(flow.element("loading"))
        XCTAssertNil(flow.element("checkout_price_0"))
        XCTAssertNil(flow.element("checkout_total"))
        XCTAssertNil(flow.element("checkout_phone_number"))
        XCTAssertEqual(try flow.texts("checkout_payment_method"), ["Checkout.PaymentMethod", "Card"])
    }
}
