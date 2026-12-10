import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIAssistantConnectFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header (AIAssistant.ConnectController.ConnectAIAssistant, ConnectionInfo) with its option rows",
        "Connect (the modal button) pairs through AIAssistantService.pair() behind modal progress: ai.acceptPairing; success closes the modal and opens the AI chat (connected): ui.done + navigate.aiChat",
        "a failed pairing shows the localized or raw error in red under the header and allows another try; a cancelled progress allows another try",
        "a connection that reports paired while the modal is open closes it and opens the AI chat once (ai.pairingStatus)",
        "closing the modal without pairing declines the pending pairing once: ai.declinePairing",
        "Return doesn't connect (the modal swallows it; the screen passes other keys)",
    ]

    private final class Calls {
        var log: [String] = []
        var reply = ""
        var updatePairing: ((Value) -> Void)?
        var observationEnded = false
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.connect.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("ai.pairingStatus") { _, _, update in
            calls.log.append("observe")
            calls.updatePairing = update
            update(.bool(false))
            return {
                calls.updatePairing = nil
                calls.observationEnded = true
            }
        }
        libraries.implementAction("ai.acceptPairing") { args, _ in
            calls.reply = args[0].text
            calls.log.append("accept")
        }
        libraries.implementAction("ai.declinePairing") { _, _ in calls.log.append("decline") }
        libraries.implementAction("ui.done") { _, _ in calls.log.append("done") }
        libraries.implementAction("navigate.aiChat") { _, _ in calls.log.append("chat") }
        libraries.implementAction("ui.pass") { _, _ in calls.log.append("pass") }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary))
        XCTAssertEqual(document.title, "AIAssistant.ConnectController.AIAssistant")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("AIAssistant.ConnectController.Connect"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(380))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, where match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ element: Element) {
            if match(element) { out.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    private func row(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    func testConnectFailureAndCancelledProgressAllowRetry() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        for id in ["chats", "confirmation", "mac", "voice"] {
            XCTAssertNil(try XCTUnwrap(row(id, in: runtime)).style.onTap)
        }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.log, ["observe", "accept"])
        XCTAssertEqual(runtime.value(of: "phase"), .string("connecting"))

        XCTAssertTrue(runtime.handle(calls.reply, [.string("failed"), .record(["kind": "unavailable"])]))
        XCTAssertEqual(try XCTUnwrap(row("pairingError", in: runtime)).style.text, "AIAssistant.ChatContents.DictatorUnavailable")
        XCTAssertEqual(runtime.value(of: "phase"), .string("waiting"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertNil(row("pairingError", in: runtime))
        XCTAssertTrue(runtime.handle(calls.reply, [.string("cancelled"), .string("")]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("waiting"))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle(calls.reply, [.string("paired"), .string("")]))
        calls.updatePairing?(.bool(true))
        XCTAssertEqual(calls.log, ["observe", "accept", "accept", "accept", "done", "chat"])
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
        XCTAssertEqual(runtime.value(of: "error"), .string(""))
    }

    func testPairingObservedBeforeOrDuringApprovalCompletesOnce() throws {
        for approvalStarted in [false, true] {
            let calls = Calls()
            let runtime = try screen(calls)
            if approvalStarted { XCTAssertTrue(runtime.handle("primary")) }
            calls.updatePairing?(.bool(true))
            XCTAssertTrue(runtime.handle("pairingResult", [.string("paired"), .string("")]))
            XCTAssertTrue(runtime.handle("close"))
            XCTAssertEqual(calls.log, ["observe"] + (approvalStarted ? ["accept"] : []) + ["done", "chat"])
            XCTAssertEqual(runtime.value(of: "paired"), .bool(true))
            XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
        }
    }

    func testReturnDoesNotApproveAndClosingDeclinesOnce() throws {
        let calls = Calls()
        var runtime: LoomRuntime? = try screen(calls)
        XCTAssertEqual(runtime?.handle("key", [.string("return")]), true)
        XCTAssertEqual(runtime?.handle("key", [.string("delete")]), true)
        XCTAssertEqual(calls.log, ["observe", "pass"])

        XCTAssertEqual(runtime?.handle("primary"), true)
        XCTAssertEqual(runtime?.handle("close"), true)
        XCTAssertEqual(runtime?.handle("close"), true)
        XCTAssertEqual(runtime?.handle(calls.reply, [.string("failed"), .record(["kind": "agent", "message": "Late failure"])]), true)
        calls.updatePairing?(.bool(true))
        XCTAssertEqual(calls.log, ["observe", "pass", "accept", "decline", "done"])
        XCTAssertEqual(runtime?.value(of: "phase"), .string("finished"))
        XCTAssertEqual(runtime?.value(of: "error"), .string(""))
        runtime = nil
        XCTAssertTrue(calls.observationEnded)
    }

    func testHeaderOptionsAndErrorMatchLegacyKeysIconsAndOrder() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(elements(runtime) { $0.kind == .image }.map(\.style.image), [
            "ai.logo",
            "symbol:bubble.left.and.text.bubble.right:18:accent",
            "symbol:checkmark.shield:18:accent",
            "symbol:macwindow:18:accent",
            "symbol:waveform:18:accent",
        ])
        XCTAssertEqual(elements(runtime) { !$0.style.id.isEmpty }.map(\.style.id), [
            "chats", "confirmation", "mac", "voice",
        ])
        let baseTexts = [
            "AIAssistant.ConnectController.ConnectAIAssistant\nAIAssistant.ConnectController.ConnectionInfo",
            "AIAssistant.ConnectController.ReadsChatsYouAllow",
            "AIAssistant.ConnectController.AllowedChatsInfo",
            "AIAssistant.ConnectController.AsksBeforeActing",
            "AIAssistant.ConnectController.ConfirmationInfo",
            "AIAssistant.ConnectController.WorksWithYourMac",
            "AIAssistant.ConnectController.MacPermissionsInfo",
            "AIAssistant.ConnectController.UnderstandsVoice",
            "AIAssistant.ConnectController.VoicePluginInfo",
        ]
        XCTAssertEqual(elements(runtime) { $0.kind == .text }.map(\.style.text), baseTexts)

        runtime.set("error", .string("AIAssistant.ServiceNotConnected"))
        XCTAssertEqual(elements(runtime) { !$0.style.id.isEmpty }.map(\.style.id), [
            "chats", "confirmation", "mac", "voice", "pairingError",
        ])
        XCTAssertEqual(elements(runtime) { $0.kind == .text }.map(\.style.text), baseTexts + ["AIAssistant.ServiceNotConnected"])
    }
}
