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
import LoomUI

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

    private func compile(_ name: String, _ h: Harness, trust: LoomTrust = .app) throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let folder = packages.appendingPathComponent("WalletUI/Sources/WalletUI/Loom")
        let source = try String(contentsOf: folder.appendingPathComponent("\(name).loom"), encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: h.libraries, trust: trust,
                                        modules: LoomModules.fileResolver(root: folder))
    }

    private func runtime(_ h: Harness, _ id: String = "wallet.tonconnect") throws -> LoomRuntime {
        let doc = try Document(data: compile(id, h).encoded())
        let environment = DefaultEnvironment(strings: [
            "Wallet.TransferPresentation.Fee": "Fee",
            "Wallet.TransferPresentation.SignTextExplanation": "Explanation",
            "Wallet.Controller.Failed": "Failed",
            "Wallet.Controller.ConnectTo": "Connect to %@",
            "Wallet.Controller.PermissionViewWallet": "It will be able to view your wallet address, balance and activity.",
            "Wallet.Controller.NoFundsWithoutPermission": "%@ won’t be able to move funds without permission.",
            "Wallet.Controller.TransferHeader": "TRANSFER",
            "Wallet.Controller.ToAddress": "to %@",
        ])
        let rt = LoomRuntime(document: doc, environment: environment, initialState: [:], libraries: h.libraries, trust: .app)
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

    private func data(mode: String, locked: Bool = false, processing: Bool = false, extra: [String: Value] = [:]) -> Value {
        let fields: [String: Value] = [
            "ready": true, "kind": .string(mode == "connection" ? "connection" : "operation"),
            "inputOpen": .bool(!locked), "processing": .bool(processing), "iconVersion": 0,
            "domain": "app.example", "applicationName": "Example", "permissions": .list([]),
        ]
        return .record(fields.merging(extra) { _, value in value })
    }

    private var preview: Value {
        .record([
            "messages": .list([["id": "message_0", "title": "1.5 GRAM", "shortAddress": "EQAb…Cd"]]),
            "items": .list([
                ["id": "preview_a", "icon": "walletTC:preview:outgoing", "title": "EQAb…Cd", "subtitle": "Withdrawal", "direction": "outgoing", "succeeded": true, "amount": "1.5", "comment": " Thanks "],
                ["id": "preview_b", "icon": "walletTC:preview:contract", "title": "Call Contract", "subtitle": "Failed", "succeeded": false],
            ]),
        ])
    }

    func testMetaAndTrust() throws {
        let h = Harness(data(mode: "connection"))
        let doc = try compile("wallet.tonconnect", h)
        XCTAssertThrowsError(try compile("wallet.tonconnect", h, trust: .user))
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
        let page = try compile("wallet.tonconnect.preview", h)
        XCTAssertEqual(page.title, "Wallet.Controller.ConfirmAction")
        XCTAssertEqual(page.meta["analytics"], .string("wallet.ton_connect.confirmation"))
        let rt = try runtime(h)
        h.push?(data(mode: "connection", extra: ["botName": "Example Bot"]))
        _ = rt.flush()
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
        let h = Harness(.record(["ready": .bool(true), "kind": .string("connection")]))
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
        XCTAssertTrue(all.contains("It will be able to view your wallet address, balance and activity."))
        XCTAssertTrue(all.contains("Example won’t be able to move funds without permission."))
        XCTAssertEqual(element(rt, "card")?.style.image, "wallet.card")
        XCTAssertEqual(element(rt, "appIcon")?.style.image, "walletTC:appIcon:0")
        XCTAssertEqual(element(rt, "appIcon")?.style.cornerRadius, 44)
        XCTAssertEqual(element(rt, "appTitle")?.style.font.size, 18)
        XCTAssertNil(element(rt, "transferCard"))
    }

    func testOperationShowsTransferCardAndFee() throws {
        let h = Harness(data(mode: "operation", extra: ["feeAmount": "0.01 GRAM", "preview": preview]))
        let rt = try runtime(h)
        XCTAssertEqual(element(rt, "transferCard")?.style.image, "wallet.transferCard")
        XCTAssertTrue(texts(rt).contains("Fee: 0.01 GRAM."))
        XCTAssertNil(element(rt, "card"))
        h.push?(data(mode: "operation", extra: ["feeAmount": .null, "preview": preview]))
        XCTAssertNil(element(rt, "fee"))
    }

    func testSigningShowsTextFieldsOrBinary() throws {
        let text: Value = .record(["kind": .string("text"), "text": .string("Sign me"), "groups": .list([])])
        let h = Harness(data(mode: "signing", extra: ["signing": text, "feeAmount": "1"]))
        let rt = try runtime(h)
        XCTAssertTrue(texts(rt).contains("Wallet.Controller.SigningData"))
        XCTAssertTrue(texts(rt).contains("Sign me"))
        XCTAssertEqual(element(rt, "signingText")?.style.selectable, true)
        XCTAssertTrue(texts(rt).contains("Explanation\n\nFee: 1."))
        XCTAssertNil(element(rt, "appIcon"))
        let fields: Value = .record(["kind": .string("cell"), "spans": .list([
            .record(["text": .string("address: "), "color": .string("secondary")]),
            .string("EQAb\n"),
            .record(["text": .string("  amount: "), "color": .string("secondary")]),
            .string("1 GRAM"),
        ])])
        h.push?(data(mode: "signing", extra: ["signing": fields]))
        let structured = try XCTUnwrap(element(rt, "signingFields"))
        XCTAssertEqual(structured.style.selectable, true)
        XCTAssertEqual(structured.style.text, "address: EQAb\n  amount: 1 GRAM")
        h.push?(data(mode: "signing", extra: ["signing": .record(["kind": .string("binary"), "text": .string(""), "groups": .list([])])]))
        XCTAssertTrue(texts(rt).contains("Wallet.TonConnectSigningRowItem.BinaryWarning"))
        XCTAssertEqual(element(rt, "binaryWarningIcon")?.style.image, "walletTC:signingWarning")
        XCTAssertEqual(element(rt, "binaryWarningIcon")?.style.width, 16)
    }

    func testPreviewPageListsTransfersAndItemsAndApproves() throws {
        let h = Harness(data(mode: "operation", extra: ["preview": preview, "feeAmount": "0.01 GRAM"]))
        let rt = try runtime(h, "wallet.tonconnect.preview")
        let all = texts(rt)
        XCTAssertTrue(all.contains("TRANSFER"))
        XCTAssertTrue(all.contains("1.5 GRAM"))
        XCTAssertTrue(all.contains("to EQAb…Cd"))
        XCTAssertTrue(all.contains("Wallet.Controller.PreviewHeader"))
        XCTAssertTrue(all.contains("−1.5"))
        XCTAssertTrue(all.contains("Thanks"))
        XCTAssertEqual(element(rt, "preview_a.amountIcon")?.style.width, 18)
        XCTAssertEqual(element(rt, "preview_a.comment")?.style.cornerRadius, 16)
        XCTAssertNil(element(rt, "preview_b.amountIcon"))
        XCTAssertNil(element(rt, "preview_b.comment"))
        XCTAssertTrue(all.contains("Fee: 0.01 GRAM."))
        let failed = elements(rt, { $0.kind == .text && $0.style.text == "Failed" })
        XCTAssertEqual(failed.count, 1)
        XCTAssertTrue(rt.handle("primary"))
        XCTAssertEqual(h.calls, ["approve"])
    }
}
