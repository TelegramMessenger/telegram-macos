// Legacy behaviour (WalletTonConnectController and its preview page, InputDataController in WalletModalController), each asserted below or in WalletTonConnectLoomSession:
// 1. A 400 pt modal with the close X and two glass buttons (filled Cancel); analytics connect, sign_data or operation; the title is empty unless signing or asked by a bot, then the bot's name or Sign Data/Confirm Action with the domain under it; app trust (meta).
// 2. The accept button is Connect, Sign or Confirm; it and Return approve only after the input delay (clicks are swallowed until then) and while nothing is processing (button).
// 3. Approving: operations ask for the wallet's authorization; progress; success closes without rejecting (a connection shows Connected to … when no browser window is focused); failure alerts ConnectFailed or RequestFailed (WalletTonConnectLoomSession.approve, legacy walletBeginTonConnectApproval).
// 4. Closing any other way (X, Cancel, Escape) rejects the request once, then closes; dismissing from outside closes without rejecting (close).
// 5. Connection: the app icon (fetched, or the bot's avatar), Connect to <app>, the domain, the permissions (view wallet, proof per domain), the wallet card (click receives) and the no-funds notice (connection).
// 6. Operation: Confirm Action, the transfer card (amount or raw amount, fiat in the selected currency, recipient) whose info button opens the preview page once; the fee (operation).
// 7. Signing: Signing Data with the text, the decoded cell fields (indented by depth, at most 4) or the message fields, or the binary warning; the explanation, submission and fee as the footer (signing).
// 8. Preview page: Confirm Action with the transfers (amount, to address) and the preview items (icon, title, subtitle red when failed, signed amount green when incoming, comment) and the footer; Return approves (preview).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletTonConnectFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init(_ data: Value) {
            libraries.implementSource("walletTonConnect.state") { [unowned self] _, _, update in
                self.push = update
                update(data)
                return {}
            }
            libraries.implementAction("walletTonConnect.approve") { [unowned self] _, _ in self.calls.append("approve") }
            libraries.implementAction("walletTonConnect.reject") { [unowned self] _, _ in self.calls.append("reject") }
        }
    }

    private func source(_ id: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/\(id).loom"), encoding: .utf8)
    }

    private func runtime(_ h: Harness, _ id: String = "wallet.tonconnect", state: [String: Value] = [:]) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(id), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let rt = LoomRuntime(document: doc, initialState: state, libraries: h.libraries, trust: .app)
        rt.activateSources()
        _ = rt.flush()
        return rt
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func data(mode: String, locked: Bool = false, processing: Bool = false, title: String = "Wallet.Controller.Connect", extra: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "ready": .bool(true), "mode": .string(mode), "button": .record(["title": .string(title)]), "inputLocked": .bool(locked), "processing": .bool(processing),
            "appIcon": .string("walletTC:appIcon:0"), "domain": .string("app.example"), "appTitle": .string("Connect to Example"),
            "permission": .string("View your wallet address"), "notice": .string("Example can't move funds without your permission"),
            "fee": .string(""), "footer": .string(""), "signing": .null, "preview": .null,
        ]
        for (k, v) in extra { r[k] = v }
        return .record(r)
    }

    private var preview: Value {
        .record([
            "transfersTitle": .string("Transfer"),
            "messages": .list([.record(["id": .string("message_0"), "title": .string("1.5 GRAM"), "subtitle": .string("to EQAb…Cd")])]),
            "items": .list([
                .record(["id": .string("preview_a"), "icon": .string("walletTC:preview:outgoing"), "title": .string("EQAb…Cd"), "subtitle": .string("Withdrawal"), "failed": .bool(false), "amount": .string("−1.5"), "amountColor": .string("text"), "comment": .string("Thanks")]),
                .record(["id": .string("preview_b"), "icon": .string("walletTC:preview:contract"), "title": .string("Call Contract"), "subtitle": .string("Failed"), "failed": .bool(true), "amount": .string(""), "amountColor": .string("text"), "comment": .string("")]),
            ]),
            "footer": .string("Fee: 0.01 GRAM"),
        ])
    }

    func testMetaAndTrust() throws {
        let h = Harness(data(mode: "connection"))
        let doc = try Document(data: LoomCompiler.compile(try source("wallet.tonconnect"), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(try source("wallet.tonconnect"), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .user))
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(400))
        XCTAssertEqual(doc.meta["cancelButton"], .string("Wallet.Controller.Cancel"))
        XCTAssertEqual(doc.meta["buttonLayout"], .string("glass"))
        XCTAssertEqual(doc.meta["cancelStyle"], .string("filled"))
        XCTAssertEqual(doc.meta["buttonHeight"], .int(80))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["titleState"], .string("headerTitle"))
        XCTAssertEqual(doc.meta["subtitleState"], .string("headerSubtitle"))
        let page = try Document(data: LoomCompiler.compile(try source("wallet.tonconnect.preview"), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertEqual(page.title, "Wallet.Controller.ConfirmAction")
        XCTAssertEqual(page.meta["analytics"], .string("wallet.ton_connect.confirmation"))
        let rt = try runtime(h, state: ["headerTitle": .string("Example Bot"), "headerSubtitle": .string("app.example")])
        XCTAssertEqual(rt.value(of: "headerTitle"), .string("Example Bot"))
    }

    func testButtonFollowsTheInputGateAndCloseRejects() throws {
        let h = Harness(data(mode: "connection", locked: true))
        let rt = try runtime(h)
        guard case let .record(button)? = rt.value(of: "button") else { return XCTFail() }
        XCTAssertEqual(button["title"], .string("Wallet.Controller.Connect"))
        XCTAssertEqual(button["enabled"], .bool(false))
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [], "Return does nothing before the input delay passes")
        h.push?(data(mode: "connection", locked: false))
        _ = rt.flush()
        guard case let .record(unlocked)? = rt.value(of: "button") else { return XCTFail() }
        XCTAssertEqual(unlocked["enabled"], .bool(true))
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertTrue(rt.handle("close"))
        XCTAssertEqual(h.calls, ["approve", "reject"])
    }

    func testInputLockBlocksTheButtonAndReturnAgainAndWhileProcessing() throws {
        let h = Harness(data(mode: "connection", locked: false))
        let rt = try runtime(h)
        h.push?(data(mode: "connection", locked: true))
        _ = rt.flush()
        guard case let .record(relocked)? = rt.value(of: "button") else { return XCTFail() }
        XCTAssertEqual(relocked["enabled"], .bool(false))
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [], "a re-armed lock (the sheet revealed again) blocks Return; the pop path itself is covered by WalletTonConnectInputRearmTests")
        h.push?(data(mode: "connection", locked: false, processing: true))
        _ = rt.flush()
        guard case let .record(busy)? = rt.value(of: "button") else { return XCTFail() }
        XCTAssertEqual(busy["enabled"], .bool(false))
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [], "Return does nothing while an approval is running")
    }

    func testARecordWithoutTheLockFieldsStaysLocked() throws {
        let h = Harness(.record(["ready": .bool(true), "mode": .string("connection"), "button": .record(["title": .string("Wallet.Controller.Connect")])]))
        let rt = try runtime(h)
        guard case let .record(button)? = rt.value(of: "button") else { return XCTFail() }
        XCTAssertEqual(button["enabled"], .bool(false))
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [])
    }

    func testPreviewReturnFollowsTheInputGate() throws {
        let h = Harness(data(mode: "operation", locked: true))
        let rt = try runtime(h, "wallet.tonconnect.preview")
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [], "the preview page waits for the input delay too")
        h.push?(data(mode: "operation", locked: false, processing: true))
        _ = rt.flush()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, [])
        h.push?(data(mode: "operation", locked: false))
        _ = rt.flush()
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, ["approve"])
    }

    func testConnectionShowsAppPermissionsCardAndNotice() throws {
        let h = Harness(data(mode: "connection"))
        let rt = try runtime(h)
        let all = texts(rt)
        XCTAssertTrue(all.contains("Connect to Example"))
        XCTAssertTrue(all.contains("app.example"))
        XCTAssertTrue(all.contains("View your wallet address"))
        XCTAssertTrue(all.contains("Example can't move funds without your permission"))
        XCTAssertEqual(element(rt, "card")?.style.image, "wallet.card")
        XCTAssertEqual(element(rt, "appIcon")?.style.image, "walletTC:appIcon:0")
        XCTAssertEqual(element(rt, "appIcon")?.style.cornerRadius, 44)
        XCTAssertEqual(element(rt, "appTitle")?.style.font.size, 18)
        XCTAssertNil(element(rt, "transferCard"))
    }

    func testOperationShowsTransferCardAndFee() throws {
        let h = Harness(data(mode: "operation", title: "Wallet.Controller.Confirm", extra: ["appTitle": .string("Confirm Action"), "fee": .string("Fee: 0.01 GRAM"), "preview": preview]))
        let rt = try runtime(h)
        XCTAssertEqual(element(rt, "transferCard")?.style.image, "wallet.transferCard")
        XCTAssertTrue(texts(rt).contains("Fee: 0.01 GRAM"))
        XCTAssertNil(element(rt, "card"))
        h.push?(data(mode: "operation", title: "Wallet.Controller.Confirm", extra: ["appTitle": .string("Confirm Action"), "fee": .string(""), "preview": preview]))
        XCTAssertNil(element(rt, "fee"))
    }

    func testSigningShowsTextFieldsOrBinary() throws {
        let text: Value = .record(["kind": .string("text"), "text": .string("Sign me"), "groups": .list([])])
        let h = Harness(data(mode: "signing", title: "Wallet.Controller.Sign", extra: ["signing": text, "footer": .string("Explanation\n\nFee")]))
        let rt = try runtime(h)
        XCTAssertTrue(texts(rt).contains("Wallet.Controller.SigningData"))
        XCTAssertTrue(texts(rt).contains("Sign me"))
        XCTAssertEqual(element(rt, "signingText")?.style.selectable, true)
        XCTAssertTrue(texts(rt).contains("Explanation\n\nFee"))
        XCTAssertNil(element(rt, "appIcon"))
        let fields: Value = .record(["kind": .string("fields"), "spans": .list([
            .record(["text": .string("address: "), "color": .string("secondary")]),
            .string("EQAb\n"),
            .record(["text": .string("  amount: "), "color": .string("secondary")]),
            .string("1 GRAM"),
        ])])
        h.push?(data(mode: "signing", title: "Wallet.Controller.Sign", extra: ["signing": fields]))
        let structured = try XCTUnwrap(element(rt, "signingFields"))
        XCTAssertEqual(structured.style.selectable, true)
        XCTAssertEqual(structured.style.text, "address: EQAb\n  amount: 1 GRAM")
        h.push?(data(mode: "signing", title: "Wallet.Controller.Sign", extra: ["signing": .record(["kind": .string("binary"), "text": .string(""), "groups": .list([])])]))
        XCTAssertTrue(texts(rt).contains("Wallet.TonConnectSigningRowItem.BinaryWarning"))
        XCTAssertEqual(element(rt, "binaryWarningIcon")?.style.image, "walletTC:signingWarning")
        XCTAssertEqual(element(rt, "binaryWarningIcon")?.style.width, 16)
    }

    func testPreviewPageListsTransfersAndItemsAndApproves() throws {
        let h = Harness(data(mode: "operation", title: "Wallet.Controller.Confirm", extra: ["preview": preview]))
        let rt = try runtime(h, "wallet.tonconnect.preview")
        let all = texts(rt)
        XCTAssertTrue(all.contains("Transfer"))
        XCTAssertTrue(all.contains("1.5 GRAM"))
        XCTAssertTrue(all.contains("to EQAb…Cd"))
        XCTAssertTrue(all.contains("Wallet.Controller.PreviewHeader"))
        XCTAssertTrue(all.contains("−1.5"))
        XCTAssertTrue(all.contains("Thanks"))
        XCTAssertEqual(element(rt, "preview_a.amountIcon")?.style.width, 18)
        XCTAssertEqual(element(rt, "preview_a.comment")?.style.cornerRadius, 16)
        XCTAssertNil(element(rt, "preview_b.amountIcon"))
        XCTAssertNil(element(rt, "preview_b.comment"))
        XCTAssertTrue(all.contains("Fee: 0.01 GRAM"))
        let failed = elements(rt, { $0.kind == .text && $0.style.text == "Failed" })
        XCTAssertEqual(failed.count, 1)
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, ["approve"])
    }
}
