import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletReceiveFlowTests: XCTestCase {
    private let sampleAddress = "UQAREREREREREREREREREREREREREREREREREREREREREbvW"

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.receive.loom"), encoding: .utf8)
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

    private func makeRuntime(libraries: LoomLibraries, state: [String: Value]) throws -> (Document, LoomRuntime) {
        libraries.implement("walletReceive.artwork") { args in
            let address = args[0].text
            return .record(["ring": .string("walletReceive:ring:" + address), "qr": .string("walletReceive:qr:" + address)])
        }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (doc, runtime)
    }

    func testOwnWalletCopyToggleBuyAndClose() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var pendingBuyEvent: String?
        libraries.implementAction("walletReceive.copy") { args, _ in
            calls.append("copy:\(args[0].text)")
        }
        libraries.implementAction("walletReceive.buy") { args, _ in
            pendingBuyEvent = args[0].text
            calls.append("buy:\(args[1].text)")
        }
        libraries.implementAction("walletReceive.openOnramp") { _, _ in
            calls.append("openOnramp")
        }
        libraries.implementAction("walletReceive.alert") { args, _ in
            calls.append("alert:\(args[0].text)|\(args[1].text)")
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.append("done:\(args.first?.asString ?? "")")
        }

        let (doc, runtime) = try makeRuntime(libraries: libraries, state: [
            "address": .string(sampleAddress),
            "isOwnWallet": .bool(true),
            "displaysAddress": .bool(false),
        ])
        XCTAssertEqual(doc.title, "")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(380))
        XCTAssertEqual(doc.meta["analytics"], .string("wallet.receive"))

        var ids = elementIds(runtime.root)
        XCTAssertNotNil(ids["qr"])
        XCTAssertNotNil(ids["action"])
        XCTAssertNotNil(ids["caption"])
        XCTAssertNotNil(ids["buy"])
        XCTAssertNotNil(ids["close"])
        XCTAssertNil(ids["addressGrid"])
        XCTAssertNil(ids["copied"])
        let card = try XCTUnwrap(ids["card"])
        XCTAssertTrue(card.style.clip)
        guard case let .record(corners) = card.style.corners else {
            return XCTFail("Receive card needs its native corner curve")
        }
        XCTAssertEqual(corners["curve"]?.asString, "continuous")

        let action = try XCTUnwrap(ids["action"])
        runtime.perform(action: try XCTUnwrap(action.style.onTap), on: action)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "displaysAddress"), .bool(true))
        XCTAssertEqual(calls, ["copy:\(sampleAddress)"])

        ids = elementIds(runtime.root)
        XCTAssertNil(ids["qr"])
        XCTAssertNotNil(ids["addressGrid"])
        XCTAssertNotNil(ids["copied"])

        let showQr = try XCTUnwrap(ids["action"])
        runtime.perform(action: try XCTUnwrap(showQr.style.onTap), on: showQr)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "displaysAddress"), .bool(false))
        XCTAssertEqual(calls, ["copy:\(sampleAddress)"])
        XCTAssertNotNil(elementIds(runtime.root)["qr"])

        let buy = try XCTUnwrap(elementIds(runtime.root)["buy"])
        runtime.perform(action: try XCTUnwrap(buy.style.onTap), on: buy)
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "buy:\(sampleAddress)")
        let buyEvent = try XCTUnwrap(pendingBuyEvent)

        XCTAssertTrue(runtime.handle(buyEvent, [.string("unavailable")]))
        XCTAssertEqual(calls.last, "alert:Wallet.ReceiveController.PurchaseUnavailableTitle|Wallet.ReceiveController.PurchaseUnavailableInfo")

        XCTAssertTrue(runtime.handle(buyEvent, [.string("failed")]))
        XCTAssertEqual(calls.last, "alert:Wallet.ReceiveController.PurchaseFailedTitle|Wallet.ReceiveController.PurchaseFailedInfo")

        let countBeforeReady = calls.count
        XCTAssertTrue(runtime.handle(buyEvent, [.string("ready")]))
        XCTAssertEqual(Array(calls.dropFirst(countBeforeReady)), ["done:buy", "openOnramp"])

        let close = try XCTUnwrap(elementIds(runtime.root)["close"])
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        XCTAssertEqual(calls.last, "done:")
    }

    func testCardAndRingFollowReduceMotion() throws {
        let libraries = LoomTelegramLibraries.registry()
        var updateMotion: ((Value) -> Void)?
        libraries.implementSource("motion.reduced") { _, _, update in
            updateMotion = update
            update(.bool(false))
            return {}
        }
        libraries.implementAction("walletReceive.copy") { _, _ in }

        let (_, runtime) = try makeRuntime(libraries: libraries, state: ["address": .string(sampleAddress)])
        let ringName = "walletReceive:ring:" + sampleAddress

        func findRing(in element: Element) -> Element? {
            if element.style.image == ringName { return element }
            return element.children.lazy.compactMap { findRing(in: $0) }.first
        }

        var ids = elementIds(runtime.root)
        XCTAssertEqual(findRing(in: runtime.root)?.kind, .media)
        XCTAssertEqual(ids["card"]?.style.contentTransition, "flipOrFade")

        XCTAssertTrue(runtime.handle("copy", []))
        _ = runtime.flush()
        ids = elementIds(runtime.root)
        XCTAssertNotNil(ids["addressGrid"])
        XCTAssertEqual(ids["card"]?.style.contentTransition, "flipOrFade")

        try XCTUnwrap(updateMotion)(.bool(true))
        _ = runtime.flush()
        ids = elementIds(runtime.root)
        XCTAssertEqual(findRing(in: runtime.root)?.kind, .image)
        XCTAssertEqual(ids["card"]?.style.contentTransition, "")
        XCTAssertEqual(ids["addressGrid"]?.style.transition, "fade|none")
        XCTAssertEqual(ids["copied"]?.style.transition, "fade")
        let showQr = try XCTUnwrap(ids["action"])
        XCTAssertEqual(showQr.style.transition, "fade|none")
        XCTAssertEqual(showQr.style.animation, 0.2)

        XCTAssertTrue(runtime.handle("showQr", []))
        _ = runtime.flush()
        ids = elementIds(runtime.root)
        XCTAssertEqual(ids["qr"]?.style.transition, "fade|none")
        let copy = try XCTUnwrap(ids["action"])
        XCTAssertFalse(copy === showQr)
        XCTAssertEqual(copy.style.transition, "fade|none")
        XCTAssertEqual(copy.style.animation, 0.2)
        XCTAssertEqual(findRing(in: runtime.root)?.kind, .image)
    }

    func testPeerWalletHidesBuyAndTogglesAddress() throws {
        let libraries = LoomTelegramLibraries.registry()
        var copied: [String] = []
        libraries.implementAction("walletReceive.copy") { args, _ in
            copied.append(args[0].text)
        }

        let (_, runtime) = try makeRuntime(libraries: libraries, state: [
            "address": .string(sampleAddress),
            "isOwnWallet": .bool(false),
            "displaysAddress": .bool(false),
        ])

        var ids = elementIds(runtime.root)
        XCTAssertNotNil(ids["qr"])
        XCTAssertNotNil(ids["action"])
        XCTAssertNotNil(ids["caption"])
        XCTAssertNil(ids["buy"])

        let action = try XCTUnwrap(ids["action"])
        runtime.perform(action: try XCTUnwrap(action.style.onTap), on: action)
        _ = runtime.flush()
        XCTAssertEqual(copied, [sampleAddress])
        XCTAssertEqual(runtime.value(of: "displaysAddress"), .bool(true))
        ids = elementIds(runtime.root)
        XCTAssertNotNil(ids["addressGrid"])
        XCTAssertNotNil(ids["copied"])
    }
}
