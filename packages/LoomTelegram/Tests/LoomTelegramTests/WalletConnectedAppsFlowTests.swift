// Legacy behaviour (WalletConnectedAppsController and WalletConnectedAppInfoController, InputDataModalController), each asserted below or in WalletConnectedAppsLoomFlow:
// 1. Both modals need app trust; the list is a 360 pt modal titled Wallet.ConnectedAppsController.Title with analytics wallet.connected_apps, the info modal wallet.connected_app (apps only, meta).
// 2. The list shows connected sessions with a manifest: 30 pt icon, name, domain and a chevron; a click opens that app's info modal unless a disconnect, an info modal or the closing is in progress (list rows, WalletConnectedAppsLoomFlow.openApp).
// 3. Disconnect All (red, Wallet_DisconnectAll icon) shows only with more than one app; it confirms with title, info, Disconnect All and Cancel, then disconnects every app (list rows, WalletConnectedAppsLoomFlow.disconnectAll).
// 4. The info modal shows the 88 pt icon, the name, the description and the domain, which opens the manifest URL (info).
// 5. The info modal's Disconnect is destructive; while it runs the button reads Disconnecting and is disabled, and a second press does nothing; a failure re-enables it and keeps the modal open; success closes it (info).
// 7. A failed disconnect alerts DisconnectFailed or DisconnectAllFailed; success shows the AppDisconnected or AllAppsDisconnected toast, and closes the list when no app is left; an app that disappears closes its info modal (WalletConnectedAppsLoomFlow.disconnect and reconcile, legacy code).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletConnectedAppsFlowTests: XCTestCase {
    private func source(_ id: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/\(id).loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private func app(_ id: String) -> Value {
        .record(["id": .string(id), "name": .string("App" + id), "domain": .string("app\(id).io"), "url": .string("https://app\(id).io/manifest.json"), "icon": .string("walletApp:" + id)])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var items: [Value] = []
        var reply: Bool?
        var pendingReply: ((Bool) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("wallet.connectedApps") { [unowned self] _, _, update in
                self.push = update
                update(.record(["ready": .bool(true), "items": .list(self.items)]))
                return {}
            }
            libraries.implementSource("wallet.connectedAppsIdle") { _, _, update in
                update(.bool(true))
                return {}
            }
            libraries.implementAction("wallet.openConnectedApp") { [unowned self] args, _ in
                self.calls.append("open " + args[0].text)
            }
            libraries.implementAction("wallet.disconnectAllApps") { [unowned self] _, _ in
                self.calls.append("disconnectAll")
            }
            libraries.implementAction("wallet.openUrl") { [unowned self] args, _ in
                self.calls.append("url " + args[0].text)
            }
            libraries.implementAction("wallet.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + args[1].text + " " + args[3].text)
                call.send(args[0].text, [])
            }
            libraries.implementAction("wallet.disconnectApp") { [unowned self] args, call in
                self.calls.append("disconnect " + args[0].text)
                let event = args[1].text
                self.pendingReply = { ok in call.send(event, [.bool(ok)]) }
            }
            libraries.implementAction("ui.done") { [unowned self] _, _ in
                self.calls.append("done")
            }
        }
    }

    private func runtime(_ h: Harness, _ id: String, state: [String: Value] = [:]) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(id), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func button(_ runtime: LoomRuntime) -> (String, Bool)? {
        guard case let .record(b)? = runtime.value(of: "button") else { return nil }
        return (b["title"]?.text ?? "", b["enabled"]?.isTruthy ?? false)
    }

    func testCompileOnlyForApps() throws {
        for id in ["wallet.connectedApps", "wallet.connectedApp"] {
            XCTAssertThrowsError(try LoomCompiler.compile(try source(id), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        }
    }

    func testListRowsDisconnectAllAndOpen() throws {
        let h = Harness()
        h.items = [app("1")]
        let list = try runtime(h, "wallet.connectedApps")
        XCTAssertEqual(ids(list), ["1"], "no Disconnect All with one app")
        XCTAssertTrue(texts(list).contains("App1"))
        XCTAssertTrue(texts(list).contains("app1.io"))
        XCTAssertEqual(elements(list, { $0.style.image == "walletApp:1:30" }).count, 1)
        h.push?(.record(["ready": .bool(true), "items": .list([app("1"), app("2"), app("3")])]))
        XCTAssertEqual(ids(list), ["disconnectAll", "1", "2", "3"])
        try tap(list, "2")
        try tap(list, "disconnectAll")
        XCTAssertEqual(h.calls, ["open 2", "confirm Wallet.ConnectedAppsController.DisconnectAllConfirmTitle Wallet.ConnectedAppsController.DisconnectAll", "disconnectAll"])
    }

    func testInfoDisconnectButtonAndResult() throws {
        let h = Harness()
        guard case let .record(record) = app("7") else { return XCTFail() }
        let info = try runtime(h, "wallet.connectedApp", state: ["app": .record(record)])
        XCTAssertTrue(texts(info).contains("App7"))
        XCTAssertTrue(texts(info).contains("app7.io"))
        XCTAssertEqual(elements(info, { $0.style.image == "walletApp:7:88" }).count, 1)
        XCTAssertEqual(button(info)?.0, "Wallet.ConnectedAppsController.Disconnect")
        let link = try XCTUnwrap(elements(info, { $0.kind == .text && $0.style.text == "app7.io" && $0.style.onTap != nil }).first)
        info.perform(action: try XCTUnwrap(link.style.onTap), on: link)
        XCTAssertTrue(info.handle("primary"))
        XCTAssertEqual(button(info)?.0, "Wallet.ConnectedAppsController.Disconnecting")
        XCTAssertEqual(button(info)?.1, false)
        XCTAssertTrue(info.handle("primary"))
        XCTAssertEqual(h.calls, ["url https://app7.io/manifest.json", "disconnect 7"], "a second press while disconnecting does nothing")
        h.pendingReply?(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = info.flush()
        XCTAssertEqual(button(info)?.0, "Wallet.ConnectedAppsController.Disconnect")
        XCTAssertEqual(button(info)?.1, true)
        XCTAssertFalse(h.calls.contains("done"), "a failed disconnect keeps the modal open")
        XCTAssertTrue(info.handle("primary"))
        h.pendingReply?(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = info.flush()
        XCTAssertEqual(h.calls.last, "done")
    }

    func testListHasCloseButtonAndAppDetailsHasNoHeader() throws {
        let h = Harness()
        let list = try runtime(h, "wallet.connectedApps")
        for id in ["wallet.connectedApps", "wallet.connectedApp"] {
            let doc = try Document(data: LoomCompiler.compile(try source(id), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
            XCTAssertEqual(doc.meta["closeButton"], id == "wallet.connectedApps" ? .bool(true) : nil, id)
            XCTAssertEqual(doc.meta["closable"], .string("idle"), id)
            XCTAssertEqual(doc.meta["width"], .int(360), id)
        }
        XCTAssertTrue(list.handle("closeButton"))
        XCTAssertEqual(h.calls, ["done"])
        h.calls = []
        guard case let .record(record) = app("7") else { return XCTFail() }
        let info = try runtime(h, "wallet.connectedApp", state: ["app": .record(record)])
        XCTAssertTrue(info.handle("primary"))
        XCTAssertEqual(info.value(of: "idle"), .bool(false))
        XCTAssertFalse(info.handle("closeButton"))
        XCTAssertEqual(h.calls, ["disconnect 7"])
        h.pendingReply?(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(info.value(of: "idle"), .bool(true))
    }
}
