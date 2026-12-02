import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AddTonBalanceFlowTests: XCTestCase {
    func testFundingModalDisplaysTheAmountAndOpensFragmentOnce() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AddTonBalanceUI/Sources/AddTonBalanceUI/Loom/ton.add_funds.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let amount: Value = .int(1_234_567_890_123)
        var formattedAmounts: [[Value]] = []
        var actions: [String] = []
        libraries.implement("tonFunding.amount") { args in
            formattedAmounts.append(args)
            return .string("1,234.56")
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            actions.append("done")
        }
        libraries.implementAction("navigate.link") { args, _ in
            XCTAssertEqual(args, [.string("https://fragment.com/ads/topup")])
            actions.append("link")
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Fragment.Ton.AddFunds.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Fragment.Ton.AddFunds.Action"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["analytics"], .string("ton.add_funds"))

        let environment = DefaultEnvironment(strings: [
            "Fragment.Ton.AddFunds.Header.Amount": "%1$@ TON Needed",
            "Fragment.Ton.AddFunds.Header.Info": "You can add funds to your balance via the third-party platform Fragment.",
            "Fragment.Ton.AddFunds.Link": "https://fragment.com/ads/topup",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["tonAmount": amount], libraries: libraries, trust: .app)
        _ = runtime.flush()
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
        XCTAssertEqual(sticker?.style.image, "lottie:diamond")
        XCTAssertFalse(formattedAmounts.isEmpty)
        XCTAssertTrue(formattedAmounts.allSatisfy { $0 == [amount] })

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
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AddTonBalanceUI/Sources/AddTonBalanceUI/Loom/ton.add_funds.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let amount: Value = .int(1_234_567_890_123)
        var actions: [String] = []
        libraries.implement("tonFunding.amount") { _ in .string("1,234.56") }
        libraries.implementAction("ui.done") { _, _ in actions.append("done") }
        libraries.implementAction("navigate.link") { args, _ in actions.append("link:\(args.first?.text ?? "")") }

        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Fragment.Ton.AddFunds.Title")
        XCTAssertEqual(doc.meta["button"], .string("Fragment.Ton.AddFunds.Action"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))

        let environment = DefaultEnvironment(strings: [
            "Fragment.Ton.AddFunds.Header.Amount": "Fragment.Ton.AddFunds.Header.Amount:%1$@",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["tonAmount": amount], libraries: libraries, trust: .app)
        _ = runtime.flush()

        var items: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .media {
                items.append("media:\(element.style.image)")
            } else if element.kind == .text {
                items.append("text:\(element.style.id):\(LoomSpans.plainText(element.style.spans))")
            }
        }
        XCTAssertEqual(items, [
            "media:lottie:diamond",
            "text:funding-header:Fragment.Ton.AddFunds.Header.Amount:1,234.56\n\nFragment.Ton.AddFunds.Header.Info",
        ])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(actions, ["link:Fragment.Ton.AddFunds.Link", "done"])
    }
}
