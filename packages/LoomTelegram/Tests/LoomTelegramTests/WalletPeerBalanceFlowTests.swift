import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-297, WalletPeerBalanceController):
// - The modal shows the peer's wallet card (balance, fiat, upper-cased name, address, stickers) from the peer's cached walletCard and the wallet state
// - Notice above the card: own account -> "public balance" notice; another peer with a balance -> "<name> owns <balance>"; no balance -> no notice
// - Action button title: own -> Open My Money; another peer while the user has no wallet -> How does it work?; otherwise Send Money
// - Action (button or Return): own -> wallet unavailable text when the configuration disables the wallet, else showWallet; no wallet -> WalletInfoController(.wallet); otherwise showWalletSendMoney for the peer
// - Tapping the card's receive action opens WalletReceiveController for the card address, only when the address is not empty
// - Clicking outside the card closes the modal
// - The doc draws the 60 % black backdrop, fades the notice in 0.3 s after the modal appears (0.2 s in, 0.06 s out) and raises the action button on the host's sampled keyframes
// - The analytics context is captured for the peer and its presentation ends when the controller deinits

final class WalletPeerBalanceFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.peerBalance.loom"), encoding: .utf8)
    }

    private func bundledBinary() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try LoomScreenBuild.binary(at: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.peerBalance.loomb"), profile: .telegram)
    }

    private func elementIds(_ root: Element) -> [String: Element] {
        var out: [String: Element] = [:]
        func visit(_ element: Element) {
            if !element.style.id.isEmpty {
                out[element.style.id] = element
            }
            element.children.forEach(visit)
        }
        visit(root)
        return out
    }

    private func texts(_ root: Element) -> [String] {
        var out: [String] = []
        func visit(_ element: Element) {
            if !element.style.text.isEmpty { out.append(element.style.text) }
            element.children.forEach(visit)
        }
        visit(root)
        return out
    }

    private func record(own: Bool, walletAddress: String? = "UQmine", walletAvailable: Bool = true, hasBalance: Bool = true, address: String = "UQabc") -> Value {
        return .record([
            "peerId": .int(own ? 1 : 2),
            "accountPeerId": .int(1),
            "walletAddress": walletAddress.map(Value.string) ?? .null,
            "walletAvailable": .bool(walletAvailable),
            "name": .string("Alice"),
            "balance": hasBalance ? .int(12_500_000_000) : .null,
            "address": .string(address),
            "decimalSeparator": .string("."),
            "groupingSeparator": .string(","),
        ])
    }

    private func makeRuntime(_ data: Value, calls: Box) throws -> (Document, LoomRuntime) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("walletPeerBalance.state") { _, _, update in
            update(data)
            return {}
        }
        for name in ["openWallet", "info", "send", "receive"] {
            libraries.implementAction("walletPeerBalance.\(name)") { _, _ in calls.items.append(name) }
        }
        libraries.implementAction("ui.toast") { args, _ in calls.items.append("toast:\(args[0].text)") }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (doc, runtime)
    }

    final class Box { var items: [String] = [] }

    private func tapAction(_ runtime: LoomRuntime) throws {
        let wrapper = try XCTUnwrap(elementIds(runtime.root)["action"])
        func tappable(_ element: Element) -> Element? {
            element.style.onTap != nil ? element : element.children.lazy.compactMap(tappable).first
        }
        let action = try XCTUnwrap(tappable(wrapper))
        runtime.perform(action: try XCTUnwrap(action.style.onTap), on: action)
        _ = runtime.flush()
    }

    private func receive(_ runtime: LoomRuntime) throws {
        let card = try XCTUnwrap(elementIds(runtime.root)["card"])
        runtime.perform(action: try XCTUnwrap(card.style.onChange), on: card, arguments: [.bool(true)])
        _ = runtime.flush()
    }

    func testMeta() throws {
        let (doc, _) = try makeRuntime(record(own: false), calls: Box())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(400))
        XCTAssertEqual(doc.meta["analytics"], .string("wallet.peer_balance"))
        XCTAssertEqual(doc.meta["returnKey"], .string("action"))
    }

    func testPeerWithBalanceSendsMoney() throws {
        let calls = Box()
        let (_, runtime) = try makeRuntime(record(own: false), calls: calls)
        let ids = elementIds(runtime.root)
        XCTAssertNotNil(ids["notice"])
        XCTAssertNotNil(ids["card"])
        let all = texts(runtime.root)
        XCTAssertTrue(all.contains("Wallet.PeerBalanceController.PeerBalanceNotice"), "\(all)")
        XCTAssertTrue(all.contains("PeerInfo.HeadItem.SendMoney"), "\(all)")
        try tapAction(runtime)
        XCTAssertEqual(calls.items, ["send"])
        XCTAssertTrue(runtime.handle("action"))
        _ = runtime.flush()
        XCTAssertEqual(calls.items, ["send", "send"])
    }

    func testCardAndActionShareTheAvailableWidth() throws {
        let (_, runtime) = try makeRuntime(record(own: false), calls: Box())
        for (viewportWidth, expectedWidth) in [(600, 360), (320, 280), (600, 360)] {
            runtime.set("viewportWidth", .int(viewportWidth))
            _ = runtime.flush()
            let ids = elementIds(runtime.root)
            let card = try XCTUnwrap(ids["card"])
            let action = try XCTUnwrap(ids["action"]?.children.first { $0.kind == .button })
            XCTAssertEqual(card.style.width, CGFloat(expectedWidth))
            XCTAssertEqual(action.style.width, CGFloat(expectedWidth))
            XCTAssertNotNil(action.style.onTap)
        }
    }

    func testPeerWithoutWalletOpensInfo() throws {
        let calls = Box()
        let (_, runtime) = try makeRuntime(record(own: false, walletAddress: nil), calls: calls)
        XCTAssertTrue(texts(runtime.root).contains("Wallet.PeerBalanceController.HowDoesItWork"))
        try tapAction(runtime)
        XCTAssertEqual(calls.items, ["info"])
    }

    func testPeerWithoutBalanceHasNoNotice() throws {
        let (_, runtime) = try makeRuntime(record(own: false, hasBalance: false), calls: Box())
        XCTAssertNil(elementIds(runtime.root)["notice"])
    }

    func testOwnWalletOpensWalletOrShowsUnavailable() throws {
        let calls = Box()
        let (_, runtime) = try makeRuntime(record(own: true, hasBalance: false), calls: calls)
        XCTAssertNotNil(elementIds(runtime.root)["notice"])
        let all = texts(runtime.root)
        XCTAssertTrue(all.contains("Wallet.TransactionController.OpenMyMoney"), "\(all)")
        XCTAssertTrue(all.contains("Wallet.PeerBalanceController.PublicBalanceNotice"), "\(all)")
        try tapAction(runtime)
        XCTAssertEqual(calls.items, ["openWallet"])

        let unavailable = Box()
        let (_, disabled) = try makeRuntime(record(own: true, walletAvailable: false), calls: unavailable)
        try tapAction(disabled)
        XCTAssertEqual(unavailable.items, ["toast:Account.ViewController.WalletUnavailable"])
    }

    func testReceiveNeedsAddress() throws {
        let calls = Box()
        let (_, runtime) = try makeRuntime(record(own: false), calls: calls)
        try receive(runtime)
        XCTAssertEqual(calls.items, ["receive"])

        let empty = Box()
        let (_, noAddress) = try makeRuntime(record(own: false, address: ""), calls: empty)
        try receive(noAddress)
        XCTAssertEqual(empty.items, [])
    }

    private func timeline(from: Double, to: Double) -> Value {
        .record([
            "inset": .double(10),
            "button": .record(["y": .list([.double(12), .double(0)]), "opacity": .list([.double(0), .double(1)]), "times": .list([.double(0), .double(1)]), "duration": .double(0.65), "since": .double(5)]),
            "backdrop": .record(["opacity": .list([.double(from), .double(to)]), "times": .list([.double(0), .double(1)]), "duration": .double(0.25), "since": .double(5)]),
        ])
    }

    func testBackdropIsDrawnAndHiddenUntilTheHostEnters() throws {
        let (_, runtime) = try makeRuntime(record(own: false), calls: Box())
        XCTAssertEqual(runtime.value(of: "backdropShown"), .bool(false))
        XCTAssertEqual(runtime.value(of: "buttonShown"), .bool(false))
        XCTAssertEqual(runtime.value(of: "noticeVisible"), .bool(false))
        let backdrop = try XCTUnwrap(elementIds(runtime.root)["backdrop"])
        XCTAssertEqual(backdrop.style.opacity, 0)

        XCTAssertTrue(runtime.handle("enter", [timeline(from: 0, to: 1)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "backdropShown"), .bool(true))
        XCTAssertEqual(runtime.value(of: "buttonShown"), .bool(true))
        XCTAssertEqual(runtime.value(of: "backdropInset"), .double(10))
        XCTAssertEqual(try XCTUnwrap(elementIds(runtime.root)["backdrop"]).style.opacity, 1)
        XCTAssertEqual(try XCTUnwrap(elementIds(runtime.root)["action"]).style.opacity, 1)

        XCTAssertTrue(runtime.handle("leave", [timeline(from: 1, to: 0)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "backdropShown"), .bool(false))
        XCTAssertEqual(runtime.value(of: "buttonShown"), .bool(false))
        XCTAssertEqual(runtime.value(of: "noticeVisible"), .bool(false))
    }

    func testDimHidesBackdropAndNoticeButKeepsTheButton() throws {
        let (_, runtime) = try makeRuntime(record(own: false), calls: Box())
        XCTAssertTrue(runtime.handle("enter", [timeline(from: 0, to: 1)]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("dim", [.record(["opacity": .list([.double(1), .double(0)]), "times": .list([.double(0), .double(1)]), "duration": .double(0.25), "since": .double(5)])]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "backdropShown"), .bool(false))
        XCTAssertEqual(runtime.value(of: "buttonShown"), .bool(true))
        XCTAssertEqual(runtime.value(of: "noticeVisible"), .bool(false))
    }

    func testBundledBinaryMatchesSource() throws {
        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded()
        XCTAssertEqual(compiled, try bundledBinary())
    }
}
