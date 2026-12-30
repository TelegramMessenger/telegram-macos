import XCTest
import LoomCore
import LoomTelegram

final class AddTonBalanceFlowTests: XCTestCase, LoomEnvironment {
    let loomLocale = Locale(identifier: "en_US")
    private let translations = DefaultEnvironment()
    private lazy var libraries = LoomTelegramLibraries.registry()
    private let amount: Value = .int(1_234_567_890_123)

    func localized(_ key: String) -> String { translations.localized(key) }

    private func session(strings: [String: String]) throws -> LoomRustSession {
        let file = featureLoomFile("WalletUI/Sources/WalletUI/Loom/ton.add_funds.loom")
        let doc = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(doc.title, "Fragment.Ton.AddFunds.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Fragment.Ton.AddFunds.Action"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["analytics"], .string("ton.add_funds"))

        translations.strings = strings
        let runtime = LoomRustSession(document: doc, environment: self, initialState: ["tonAmount": amount], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testFundingModalDisplaysTheAmountAndOpensFragmentOnce() throws {
        var actions: [String] = []
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            actions.append("done")
        }
        libraries.implementAction("navigate.link") { args, _ in
            XCTAssertEqual(args, [.string("https://fragment.com/ads/topup")])
            actions.append("link")
        }

        let runtime = try session(strings: [
            "Fragment.Ton.AddFunds.Header.Amount": "%1$@ TON Needed",
            "Fragment.Ton.AddFunds.Header.Info": "You can add funds to your balance via the third-party platform Fragment.",
            "Fragment.Ton.AddFunds.Link": "https://fragment.com/ads/topup",
        ])
        var header: Element?
        var sticker: Element?
        func visit(_ element: Element) {
            if element.style.id == "funding-header" { header = element }
            if element.kind == .media { sticker = element }
            element.children.forEach(visit)
        }
        visit(runtime.root)

        let row = try XCTUnwrap(header)
        XCTAssertNil(row.style.onTap)
        XCTAssertEqual(LoomSpans.plainText(row.style.spans), "1,234.56 TON Needed\n\nYou can add funds to your balance via the third-party platform Fragment.")
        XCTAssertEqual(sticker?.style.image, "frames:app.diamond:loop")

        XCTAssertFalse(runtime.handle("close"))
        XCTAssertTrue(actions.isEmpty)
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(actions, ["link", "done"])
        XCTAssertEqual(runtime.value(of: "tonAmount"), amount)
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testLegacyRawL10nKeysAndMediaOrder() throws {
        var actions: [String] = []
        libraries.implementAction("ui.done") { _, _ in actions.append("done") }
        libraries.implementAction("navigate.link") { args, _ in actions.append("link:\(args.first?.text ?? "")") }

        let runtime = try session(strings: [
            "Fragment.Ton.AddFunds.Header.Amount": "Fragment.Ton.AddFunds.Header.Amount:%1$@",
        ])

        var items: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .media {
                items.append("media:\(element.style.image)")
            } else if element.kind == .text {
                items.append("text:\(element.style.id):\(LoomSpans.plainText(element.style.spans))")
            }
        }
        XCTAssertEqual(items, [
            "media:frames:app.diamond:loop",
            "text:funding-header:Fragment.Ton.AddFunds.Header.Amount:1,234.56\n\nFragment.Ton.AddFunds.Header.Info",
        ])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(actions, ["link:Fragment.Ton.AddFunds.Link", "done"])
    }
}
