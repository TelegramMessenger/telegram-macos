import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class CommunityViewFlowTests: XCTestCase {
    private final class Calls {
        var publish: ((Value) -> Void)?
        var cancelled = false
        var log: [(String, [Value])] = []
        var replies: [String: LoomCall] = [:]
    }

    private func screen(_ calls: Calls, canAddChats: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.view.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("community.viewState") { args, _, update in
            XCTAssertEqual(args, [])
            calls.publish = update
            return {
                calls.publish = nil
                calls.cancelled = true
            }
        }
        for name in [
            "community.setViewCollapsed", "community.toggleViewMute", "community.changeViewLink",
            "community.openViewEdit", "community.openViewRequests", "community.pickViewChat",
            "community.openViewAddChat", "community.openMiniApp", "navigate.chat",
            "ui.done", "ui.menu", "ui.confirm", "ui.info",
        ] {
            libraries.implementAction(name) { args, call in
                calls.log.append((name, args))
                calls.replies[name] = call
            }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "CommunityView.Title")
        XCTAssertEqual(document.meta["analytics"], .string("community"))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("CommunityView.AddChatToCommunity"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["height"], .int(500))
        XCTAssertEqual(document.meta["ready"], .string("community"))
        XCTAssertEqual(document.meta["titleState"], .string("heading"))
        XCTAssertNil(document.meta["modalTopInset"])
        let environment = DefaultEnvironment(strings: [
            "CommunityView.Title": "Community",
            "CommunityView.Members_other": "%1$d members",
            "CommunityView.SomethingWentWrong": "Something went wrong.",
            "CommunityView.AddChatToCommunity": "Add a Chat to Community",
            "CommunityView.RemoveChatConfirm": "Remove this chat from the community?",
            "CommunityView.Remove": "Remove",
            "CommunityView.PendingRequests": "Pending Requests",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["canAddChats": .bool(canAddChats)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func chat(_ id: String, _ values: [String: Value] = [:]) -> Value {
        let defaults: [String: Value] = [
            "id": .string(id), "title": .string("Chat " + id),
            "participation": .null, "botHasWebApp": .null,
            "canViewHistory": .bool(false), "visible": .null, "members": .int(0), "preview": .list([]),
            "timestamp": .null, "date": .string(""), "unread": .int(0),
            "markedUnread": .bool(false), "muted": .bool(false),
        ]
        return .record(defaults.merging(values) { $1 })
    }

    private func publish(_ calls: Calls, chats: [Value], admin: Bool = true, collapsed: Bool = false, pending: Int = 2, title: String = "Fixture Community") {
        calls.publish?(.record([
            "title": .string(title), "admin": .bool(admin), "collapsed": .bool(collapsed),
            "pending": .int(pending), "chats": .list(chats),
        ]))
    }

    private func row(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func interact(_ id: String, in runtime: LoomRuntime, menu: Bool = false) throws {
        let row = try XCTUnwrap(row(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func text(in root: Element) -> [String] {
        var result: [String] = []
        root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func menu(_ calls: Calls) throws -> [LoomMenuItem] {
        let args = try XCTUnwrap(calls.log.last?.1)
        XCTAssertEqual(args.first, .string("chatMenu"))
        return LoomMenuItem.parse(try XCTUnwrap(args.last))
    }

    private func respond(_ call: LoomCall, _ event: String, _ args: [Value] = []) {
        let handled = expectation(description: event)
        call.send(event, args)
        DispatchQueue.main.async { handled.fulfill() }
        wait(for: [handled], timeout: 1)
    }

    private func assertLog(_ calls: Calls, _ expected: [(String, [Value])], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(calls.log.map { $0.0 }, expected.map { $0.0 }, file: file, line: line)
        XCTAssertEqual(calls.log.map { $0.1 }, expected.map { $0.1 }, file: file, line: line)
    }

    func testLiveSectionOrderingAndBadges() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(row("collapse", in: runtime))

        let olderJoined = chat("9007199254740993", ["participation": .int(0), "timestamp": .int(1)])
        let newerBot = chat("bot", ["botHasWebApp": .bool(true), "timestamp": .int(3), "canViewHistory": .bool(true)])
        let visible = chat("visible", ["canViewHistory": .bool(true), "timestamp": .int(10)])
        let requestable = chat("requestable", ["members": .int(20)])
        let botWithoutHistory = chat("bot-without-history", ["botHasWebApp": .bool(false), "canViewHistory": .bool(true)])
        publish(calls, chats: [visible, requestable, olderJoined, newerBot, botWithoutHistory])
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var ids: [String] = []
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { ids.append($0.style.id) } }
        XCTAssertEqual(ids, ["collapse", "edit", "requests", "bot", "app-bot", "9007199254740993", "visible", "requestable", "bot-without-history"])
        XCTAssertEqual(runtime.value(of: "heading"), .string("Fixture Community"))
        XCTAssertTrue(text(in: try XCTUnwrap(row("requests", in: runtime))).contains("2"))
        XCTAssertTrue(text(in: try XCTUnwrap(row("requestable", in: runtime))).contains("20 members"))

        publish(calls, chats: [chat("requestable", ["members": .int(41)])], pending: 0, title: "Renamed")
        XCTAssertNil(row("requests", in: runtime))
        XCTAssertTrue(text(in: try XCTUnwrap(row("requestable", in: runtime))).contains("41 members"))
        XCTAssertEqual(runtime.value(of: "heading"), .string("Renamed"))
        XCTAssertTrue(calls.log.isEmpty)
    }

    func testLiveSourceCancelsWithTheRuntime() throws {
        let calls = Calls()
        do {
            let runtime = try screen(calls)
            XCTAssertNotNil(calls.publish)
            withExtendedLifetime(runtime) { XCTAssertFalse(calls.cancelled) }
        }
        XCTAssertTrue(calls.cancelled)
    }

    func testBotWithAWebAppAndNoHistoryOpensFromTheRequestRowButton() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let id = "9007199254740993"
        publish(calls, chats: [.null, chat(id, ["botHasWebApp": .bool(true), "canViewHistory": .bool(true)])])
        let request = try XCTUnwrap(row(id, in: runtime))
        XCTAssertTrue(runtime.handle("open", [.null]))
        XCTAssertTrue(calls.log.isEmpty)
        var button: Element?
        request.forEachDescendant { if $0.kind == .button { button = $0 } }
        let target = try XCTUnwrap(button)
        runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        _ = runtime.flush()
        assertLog(calls, [("ui.done", []), ("community.openMiniApp", [.string(id)])])
    }

    func testAdminMenuUsesLiveRightsAndConfirmsRemoval() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let id = "9007199254740993"
        let hidden = chat(id, ["participation": .int(0), "visible": .bool(false), "muted": .bool(true)])
        publish(calls, chats: [hidden, chat("visible", ["canViewHistory": .bool(true)]), chat("requestable")])
        try interact(id, in: runtime, menu: true)
        let options = try menu(calls)
        XCTAssertEqual(options.map(\.icon), ["menu_unmuted", "menu_eye", "menu_delete"])
        XCTAssertEqual(options.map(\.destructive), [false, false, true])
        let pick = try XCTUnwrap(calls.replies["ui.menu"])
        calls.log.removeAll()
        respond(pick, "chatMenu", [options[0].reply])
        respond(pick, "chatMenu", [options[1].reply])
        respond(pick, "chatMenu", [options[2].reply])
        assertLog(calls, [
            ("community.toggleViewMute", [.string(id)]),
            ("community.changeViewLink", [.string(id), .bool(true)]),
            ("ui.confirm", [.string("removeConfirmed"), .null, .string("Remove this chat from the community?"), .string("Remove")]),
        ])
        XCTAssertEqual(runtime.value(of: "removal"), .string(id))
        let confirm = try XCTUnwrap(calls.replies["ui.confirm"])
        respond(confirm, "removeConfirmed", [])
        respond(confirm, "removeConfirmed", [])
        XCTAssertEqual(calls.log.last?.0, "community.changeViewLink")
        XCTAssertEqual(calls.log.last?.1, [.string(id), .null])
        XCTAssertEqual(calls.log.count, 4)
        XCTAssertEqual(runtime.value(of: "removal"), .string(""))

        respond(pick, "chatMenu", [options[2].reply])
        publish(calls, chats: [hidden, chat("visible", ["canViewHistory": .bool(true)]), chat("requestable")], admin: false)
        calls.log.removeAll()
        respond(confirm, "removeConfirmed", [])
        respond(pick, "chatMenu", [options[1].reply])
        try interact("visible", in: runtime, menu: true)
        try interact("requestable", in: runtime, menu: true)
        XCTAssertNil(row("edit", in: runtime))
        XCTAssertTrue(calls.log.isEmpty)
        XCTAssertEqual(runtime.value(of: "removal"), .string(""))
    }

    func testActionsAndNavigationPreserveTheModalFlow() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let bot = chat("bot", ["botHasWebApp": .bool(true), "timestamp": .int(1)])
        let group = chat("group", ["canViewHistory": .bool(true)])
        publish(calls, chats: [bot, group])
        try interact("collapse", in: runtime)
        let collapse = try XCTUnwrap(calls.replies["community.setViewCollapsed"])
        respond(collapse, "communityViewFailed", [])
        publish(calls, chats: [bot, group], collapsed: true)
        try interact("collapse", in: runtime)
        try interact("requests", in: runtime)
        let requests = try XCTUnwrap(calls.replies["community.openViewRequests"])
        respond(requests, "communityViewRequestSettings", [])
        try interact("edit", in: runtime)
        try interact("group", in: runtime)
        try interact("app-bot", in: runtime)
        assertLog(calls, [
            ("community.setViewCollapsed", [.bool(true)]),
            ("ui.info", [.string("Something went wrong.")]),
            ("community.setViewCollapsed", [.bool(false)]),
            ("community.openViewRequests", []),
            ("ui.done", []), ("community.openViewEdit", []),
            ("ui.done", []), ("community.openViewEdit", []),
            ("navigate.chat", [.string("group")]), ("ui.done", []),
            ("ui.done", []), ("community.openMiniApp", [.string("bot")]),
        ])
        guard case let .record(state)? = runtime.value(of: "community") else { return XCTFail("Missing community state") }
        XCTAssertEqual(state["collapsed"], .bool(true))
    }

    func testAddChatSelectionRequiresPermissionAndKeepsTheCommunityOpen() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        let picker = try XCTUnwrap(calls.replies["community.pickViewChat"])
        respond(picker, "communityViewChatPicked", [.string("9007199254740993")])
        assertLog(calls, [
            ("community.pickViewChat", [.string("Add a Chat to Community")]),
            ("community.openViewAddChat", [.string("9007199254740993")]),
        ])
        XCTAssertEqual(runtime.value(of: "canAddChats"), .bool(true))

        let deniedCalls = Calls()
        let denied = try screen(deniedCalls, canAddChats: false)
        XCTAssertTrue(denied.handle("primary"))
        XCTAssertTrue(denied.handle("communityViewChatPicked", [.string("9007199254740993")]))
        XCTAssertTrue(deniedCalls.log.isEmpty)
        XCTAssertEqual(denied.value(of: "canAddChats"), .bool(false))
    }
}
