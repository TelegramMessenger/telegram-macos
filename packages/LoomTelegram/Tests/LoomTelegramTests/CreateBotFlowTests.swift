import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CreateBotFlowTests: XCTestCase {
    private final class Harness {
        let runtime: LoomRuntime
        var calls: [(name: String, args: [Value])] { recorder.calls }
        private let recorder = Recorder()

        private final class Recorder {
            var calls: [(name: String, args: [Value])] = []
            var manager: ((Value) -> Void)?
            var premium: ((Value) -> Void)?
            var username: ((Value) -> Void)?
            var usernameArgs: [Value] = []
            var cancelledChecks = 0
            var creationReply: LoomCall?
            var dialogReply: LoomCall?
        }

        init(openAutomatically: Bool = true, managerAvailable: Bool = true) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ComposeUI/Sources/ComposeUI/Loom/compose.createbot.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("createBot.managerAvatar") { [recorder] _, _, update in
                recorder.manager = update
                update(.string(managerAvailable ? "peer:181" : ""))
                return {}
            }
            libraries.implementSource("account.isPremium") { [recorder] _, _, update in
                recorder.premium = update
                update(.bool(false))
                return {}
            }
            libraries.implementSource("createBot.username") { [recorder] args, _, update in
                recorder.username = update
                recorder.usernameArgs = args
                update(Self.review(args, available: false))
                return { recorder.cancelledChecks += 1 }
            }
            libraries.implement("createBot.suffix") { args in
                .string(args[0].text.lowercased().count > 3 && args[0].text.lowercased().hasSuffix("bot") ? "" : "bot")
            }
            for name in ["createBot.create", "createBot.successNotice", "createBot.openPremiumLimits", "ui.alert", "ui.confirm", "ui.info", "ui.done", "navigate.chat", "navigate.premium"] {
                libraries.implementAction(name) { [recorder] args, call in
                    recorder.calls.append((name, args))
                    switch name {
                    case "createBot.create": recorder.creationReply = call
                    case "ui.confirm", "ui.alert": recorder.dialogReply = call
                    default: break
                    }
                }
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let environment = DefaultEnvironment(strings: [
                "Error.Username.AlreadyTaken": "Already taken",
                "CreateBot.SuccessTitle": "%@ created!",
                "CreateBot.SuccessInfo": "%@ will manage this bot for you.",
            ])
            runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
            runtime.set("managerUsername", "WorkshopBot")
            runtime.set("botName", "Workshop Helper")
            runtime.set("botUsername", "WorkshopHelper")
            runtime.set("openAutomatically", .bool(openAutomatically))
            runtime.activateSources()
            _ = runtime.flush()
        }

        private static func review(_ args: [Value], available: Bool) -> Value {
            .record(["text": args[0], "premium": args[1], "available": .bool(available), "issue": ["kind": "hint"]])
        }

        var enabled: Bool { runtime.value(of: "canSubmit") == .bool(true) }

        var cancelledChecks: Int { recorder.cancelledChecks }

        func didResolveManager() {
            recorder.manager?("peer:181")
            _ = runtime.flush()
        }

        func setPremium() {
            recorder.premium?(.bool(true))
            _ = runtime.flush()
        }

        func availability(_ available: Bool, for text: String? = nil) {
            var args = recorder.usernameArgs
            if let text { args[0] = .string(text) }
            recorder.username?(Self.review(args, available: available))
            _ = runtime.flush()
        }

        func element(_ id: String) throws -> Element {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(runtime.root), id)
        }

        func event(_ name: String, _ arguments: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, arguments), name)
            _ = runtime.flush()
        }

        func reply(peer: Value = .null, error: Value = .null) throws {
            try XCTUnwrap(recorder.creationReply).send("created", [peer, error])
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }

        func acceptDialog() throws {
            let call = try XCTUnwrap(recorder.dialogReply)
            let args = try XCTUnwrap(calls.last?.args)
            let event = calls.last?.name == "ui.alert" ? args[2].text : args[0].text
            call.send(event, [])
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }
    }

    func testSuggestedValuesAndAvailabilityGate() throws {
        let flow = try Harness(managerAvailable: false)
        _ = try flow.element("bot_name")
        _ = try flow.element("bot_username")
        XCTAssertEqual(flow.runtime.value(of: "botName"), "Workshop Helper")
        XCTAssertEqual(flow.runtime.value(of: "botUsername"), "WorkshopHelper")
        XCTAssertFalse(flow.enabled)
        flow.availability(true)
        XCTAssertFalse(flow.enabled)
        flow.didResolveManager()
        XCTAssertTrue(flow.enabled)

        flow.event("input", ["bot_name", ""])
        flow.event("input", ["bot_username", "RenamedBot"])
        XCTAssertGreaterThan(flow.cancelledChecks, 0)
        flow.availability(true, for: "WorkshopHelper")
        flow.event("input", ["bot_name", "Renamed"])
        flow.event("primary")
        XCTAssertFalse(flow.enabled)
        XCTAssertTrue(flow.calls.isEmpty)
        flow.availability(true)
        XCTAssertTrue(flow.enabled)

        flow.setPremium()
        XCTAssertFalse(flow.enabled)
        flow.availability(true)
        XCTAssertTrue(flow.enabled)
        XCTAssertEqual(flow.runtime.value(of: "botName"), "Renamed")
    }

    func testUsernameFieldHasTheAtPrefixAndTheGhostEndingFollowsEveryKeystroke() throws {
        let flow = try Harness()
        let field = try flow.element("bot_username")
        XCTAssertEqual(field.style.prefix, "@")
        XCTAssertEqual(field.style.suffix, "bot")
        XCTAssertEqual(field.style.limit, 32)
        flow.event("input", ["bot_username", "WorkshopBot"])
        XCTAssertEqual(try flow.element("bot_username").style.suffix, "")
        XCTAssertEqual(flow.runtime.value(of: "botUsername"), "WorkshopBot")
        flow.event("input", ["bot_username", ""])
        XCTAssertEqual(try flow.element("bot_username").style.suffix, "bot")
        XCTAssertEqual(flow.runtime.value(of: "botUsername"), "")
    }

    func testReturnSubmitsOnceAndReturnsCreatedPeer() throws {
        let flow = try Harness()
        flow.availability(true)
        flow.event("submit", ["bot_username"])
        flow.event("primary")
        flow.event("input", ["bot_name", "Edited During Request"])
        XCTAssertFalse(flow.enabled)
        XCTAssertEqual(flow.calls.map(\.name), ["createBot.create"])
        XCTAssertEqual(flow.calls.first?.args, ["Workshop Helper", "WorkshopHelper"])

        try flow.reply(peer: "9001")
        flow.event("created", ["9001", .null])
        XCTAssertEqual(flow.calls.map(\.name), ["createBot.create", "createBot.successNotice", "navigate.chat", "ui.done"])
        XCTAssertEqual(try XCTUnwrap(flow.calls.dropFirst().first?.args), ["Workshop Helper created!", "WorkshopBot will manage this bot for you."])
        XCTAssertEqual(flow.calls.suffix(2).map(\.args), [["9001"], ["9001"]])
        XCTAssertEqual(flow.runtime.value(of: "finished"), .bool(true))
        XCTAssertFalse(flow.enabled)
    }

    func testPeerPickerReturnsWithoutNavigation() throws {
        let flow = try Harness(openAutomatically: false)
        flow.availability(true)
        flow.event("primary")
        try flow.reply(peer: "9001")
        XCTAssertEqual(flow.calls.map(\.name), ["createBot.create", "createBot.successNotice", "ui.done"])
        XCTAssertEqual(flow.calls.last?.args, ["9001"])
    }

    func testCloseConfirmsAndDismissButtonCancelsDirectly() throws {
        let flow = try Harness()
        flow.event("close")
        XCTAssertEqual(flow.calls.map(\.name), ["ui.confirm"])
        XCTAssertEqual(flow.runtime.value(of: "finished"), .bool(false))
        try flow.acceptDialog()
        flow.event("cancel")
        XCTAssertEqual(flow.calls.map(\.name), ["ui.confirm", "ui.done"])
        XCTAssertEqual(flow.calls.last?.args, [])
        XCTAssertEqual(flow.runtime.value(of: "finished"), .bool(true))

        let direct = try Harness()
        let dismiss = try direct.element("dismiss")
        direct.runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = direct.runtime.flush()
        XCTAssertEqual(direct.calls.map(\.name), ["ui.done"])
        XCTAssertEqual(direct.runtime.value(of: "finished"), .bool(true))

        let cancel = try Harness()
        cancel.event("cancel")
        XCTAssertEqual(cancel.calls.map(\.name), ["ui.done"])
    }

    func testErrorsRestoreSubmitAndOfferPremiumWhereApplicable() throws {
        for premium in [false, true] {
            let flow = try Harness()
            if premium { flow.setPremium() }
            flow.availability(true)
            flow.event("link", ["premium"])
            flow.event("primary")
            try flow.reply(error: .record(["kind": "cancelled"]))
            XCTAssertTrue(flow.enabled)
            XCTAssertEqual(flow.calls.map(\.name), ["navigate.premium", "createBot.create"])

            flow.event("primary")
            try flow.reply(error: .record(["kind": "failed", "issue": ["kind": "taken"]]))
            XCTAssertTrue(flow.enabled)
            XCTAssertEqual(flow.calls.last?.name, "ui.info")
            XCTAssertEqual(flow.calls.last?.args, ["Already taken"])

            flow.event("primary")
            try flow.reply(error: .record(["kind": "limitExceeded", "premium": .bool(premium), "standardLimit": .int(20), "premiumLimit": .int(40)]))
            XCTAssertTrue(flow.enabled)
            XCTAssertEqual(flow.calls.last?.name, "ui.alert")
            if premium {
                XCTAssertEqual(flow.calls.last?.args.count, 1)
            } else {
                XCTAssertEqual(flow.calls.last?.args.last, "increaseLimit")
                try flow.acceptDialog()
                XCTAssertEqual(flow.calls.last?.name, "createBot.openPremiumLimits")
            }
        }
    }
}
