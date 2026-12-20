import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class QuickSwitcherFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "chat switcher: the list follows the typed query through one source restarted per query (start(context:recentlyUsed:search:)): testQueryRestartsTheSourceAndReselectsTheFirstRow",
        "every list update clears the selection and selects the first selectable row (cancelSelection + selectNext(false)), headers and the empty row are never selected: testRecentsNavigationAndReturnOpensTheChat, testQueryRestartsTheSourceAndReselectsTheFirstRow",
        "Down and Tab select the next row, Up the previous one, wrapping at the ends (selectNext/selectPrev), the selection scrolls into view: testRecentsNavigationAndReturnOpensTheChat, testNavigationWraps",
        "Command+1...9 select the nth row without scrolling, only while the query is empty; otherwise the key goes on: testCommandDigitsSelectOnlyWithAnEmptyQuery",
        "Return on a chat opens it with the message from a t.me post link in the query (navigateToChatWithFocus) and closes the switcher; a secret chat opens the secret chat, not its partner: testRecentsNavigationAndReturnOpensTheChat",
        "a click on a row selects it and acts like Return (selectionDidChange byClick -> returnKeyAction): testClickOpensTheRow, testAccountSwitcherSwitchesAndAddsAccounts",
        "Return with nothing selectable (empty search) does nothing and keeps the switcher open: testQueryRestartsTheSourceAndReselectsTheFirstRow",
        "Return on a forum clears the query and loads its topics once behind the modal progress (openForum) without closing; Escape before they arrive closes the switcher: testForumTopicsOpenFilterAndLeave",
        "the topic list replaces the chat list, selects its first topic on every update and filters by title with the query: testForumTopicsOpenFilterAndLeave",
        "Return on a topic opens it (openForumTopic) and closes; Return with no topic selected is swallowed: testForumTopicsOpenFilterAndLeave, testReturnWithoutTopicsIsSwallowed",
        "Escape in the topic list goes back to the chats and clears the query (escapeKeyAction -> cancelForum); outside it Escape closes the switcher: testForumTopicsOpenFilterAndLeave",
        "account switcher: Return on an account switches to it (switchToAccount) and closes: testAccountSwitcherSwitchesAndAddsAccounts",
        "Add Account: with as many listed accounts as the limit and none of them Premium it shows the accounts limit sheet, otherwise it starts a new sign-in; it closes either way: testAccountSwitcherSwitchesAndAddsAccounts",
        "keys the switcher doesn't use go on to the window (Left, Delete, Cmd+0): testCommandDigitsSelectOnlyWithAnEmptyQuery",
        "the search field takes the focus when the switcher opens (firstResponder = searchView.input): testRecentsNavigationAndReturnOpensTheChat",
        "a 300x360 modal without a header; analytics screen macos.quick_switcher, the host overrides it with macos.account_switcher for the account switcher: testModalMetaAndAnalytics",
    ]

    private final class Calls {
        var peersQueries: [String] = []
        var topicsPeers: [String] = []
        var emitPeers: ((Value) -> Void)?
        var emitTopics: ((Value) -> Void)?
        var actions: [String] = []
        var reveals: [String] = []
        var focused: [String] = []
        var passed = 0
    }

    private func source(_ id: String = "quick.switcher") throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("QuickSwitcher/Sources/QuickSwitcher/Loom/\(id).loom"), encoding: .utf8)
    }

    private func makeRuntime(_ calls: Calls, mode: String = "quick") throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("quickSwitcher.peers") { args, _, update in
            calls.peersQueries.append(args.first?.text ?? "")
            calls.emitPeers = update
            return {}
        }
        libraries.implementSource("quickSwitcher.topics") { args, _, update in
            guard case let .record(request) = args.first else { return {} }
            calls.topicsPeers.append(request["peer"]?.text ?? "")
            let generation = request["generation"] ?? .int(0)
            calls.emitTopics = { value in
                guard case var .record(data) = value else { return }
                data["generation"] = generation
                update(.record(data))
            }
            return {}
        }
        for name in ["openChat", "openTopic", "switchAccount", "addAccount", "accountsLimit"] {
            libraries.implementAction("quickSwitcher.\(name)") { args, _ in
                calls.actions.append(([name] + args.map(\.text)).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        libraries.implementAction("ui.revealMinimal") { args, _ in
            calls.reveals.append(args.map(\.text).joined(separator: " "))
            XCTAssertEqual(args.count, 2)
        }
        libraries.implementAction("ui.focus") { args, _ in calls.focused.append(args.first?.text ?? "") }
        libraries.implementAction("ui.pass") { _, _ in calls.passed += 1 }
        let document = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: try DefaultEnvironment(strings: englishScreenStrings()), initialState: ["mode": .string(mode)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func peer(_ id: String, _ title: String, secret: Bool = false, forum: Bool = false, account: String = "", premium: Bool = false, saved: Bool = false) -> Value {
        .record([
            "kind": "peer", "id": .string(id), "title": .string(title), "saved": .bool(saved), "avatar": .string("peer:\(id)"),
            "secret": .bool(secret), "forum": .bool(forum), "separator": .bool(true),
            "mark": "", "markWidth": .int(16), "leftMark": "", "account": .string(account), "premium": .bool(premium),
        ])
    }

    private func header(_ id: String) -> Value { .record(["kind": "header", "id": .string(id)]) }

    private func list(_ items: [Value], limit: Int = 3) -> Value {
        .record(["ready": .bool(true), "items": .list(items), "accountsLimit": .int(limit)])
    }

    private func topic(_ id: String, _ title: String) -> Value {
        .record(["id": .string(id), "title": .string(title), "icon": .string("emoji:\(id)"), "avatar": ""])
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        if found == nil, runtime.realizeRow(withId: id) != nil {
            runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        }
        return found
    }

    private func click(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func offsets(_ runtime: LoomRuntime) throws -> (peers: CGFloat, topics: CGFloat) {
        (try XCTUnwrap(element("peersPane", in: runtime)).style.offsetX, try XCTUnwrap(element("topicsPane", in: runtime)).style.offsetX)
    }

    private func type(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(element("search", in: runtime))
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func key(_ runtime: LoomRuntime, _ name: String) {
        XCTAssertTrue(runtime.handle("key", [.string(name)]))
        _ = runtime.flush()
    }

    private func recents(_ calls: Calls, _ runtime: LoomRuntime) throws {
        let update = try XCTUnwrap(calls.emitPeers)
        update(list([header("recently"), peer("201", "Alice", secret: true), peer("12", "Bob"), header("popular"), peer("13", "Carol")]))
        _ = runtime.flush()
    }

    func testRecentsNavigationAndReturnOpensTheChat() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(calls.focused, ["search"])
        XCTAssertEqual(calls.peersQueries, [""])
        try recents(calls, runtime)
        XCTAssertEqual(runtime.value(of: "highlighted"), "201")
        XCTAssertNotNil(element("row_recently", in: runtime))
        XCTAssertNotNil(element("row_201", in: runtime))
        key(runtime, "down")
        XCTAssertEqual(runtime.value(of: "highlighted"), "12")
        key(runtime, "tab")
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        key(runtime, "up")
        XCTAssertEqual(runtime.value(of: "highlighted"), "12")
        XCTAssertEqual(calls.reveals, ["row_12 top", "row_13 top", "row_12 bottom"])
        key(runtime, "up")
        key(runtime, "return")
        XCTAssertEqual(calls.actions, ["openChat 201 ", "done"])
        XCTAssertEqual(calls.passed, 0)
    }

    func testModalMetaAndAnalytics() throws {
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], "modal")
        XCTAssertEqual(document.meta["analytics"], "macos.quick_switcher")
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["size"], "fixed")
        XCTAssertEqual(document.meta["width"]?.asDouble, 300)
        XCTAssertEqual(document.meta["height"]?.asDouble, 360)
    }

    func testNavigationWraps() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try recents(calls, runtime)
        key(runtime, "up")
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        key(runtime, "down")
        XCTAssertEqual(runtime.value(of: "highlighted"), "201")
    }

    func testCommandDigitsSelectOnlyWithAnEmptyQuery() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try recents(calls, runtime)
        key(runtime, "cmd3")
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        key(runtime, "cmd9")
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        XCTAssertEqual(calls.reveals, [])
        XCTAssertEqual(calls.passed, 0)
        for name in ["cmd0", "left", "delete"] { key(runtime, name) }
        XCTAssertEqual(calls.passed, 3)
        try type(runtime, "bo")
        key(runtime, "cmd1")
        XCTAssertEqual(calls.passed, 4)
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        XCTAssertEqual(calls.actions, [])
    }

    func testQueryRestartsTheSourceAndReselectsTheFirstRow() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try recents(calls, runtime)
        key(runtime, "down")
        try type(runtime, "t.me/news/5")
        XCTAssertEqual(calls.peersQueries, ["", "t.me/news/5"])
        let update = try XCTUnwrap(calls.emitPeers)
        update(list([peer("7", "My Account", saved: true), peer("31", "News")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "highlighted"), "7")
        XCTAssertNil(element("row_recently", in: runtime))
        key(runtime, "down")
        key(runtime, "return")
        XCTAssertEqual(calls.actions, ["openChat 31 t.me/news/5", "done"])

        calls.actions = []
        update(list([.record(["kind": "empty", "id": "empty"])]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "highlighted"), "")
        XCTAssertNotNil(element("row_empty", in: runtime))
        key(runtime, "return")
        key(runtime, "down")
        XCTAssertEqual(calls.actions, [])
        XCTAssertEqual(calls.passed, 0)
    }

    func testSavedMessagesAndAccountRowsRenderTheirAccessibleTitles() throws {
        for (mode, ownTitle) in [("quick", "Saved Messages"), ("accounts", "My Account")] {
            let calls = Calls()
            let runtime = try makeRuntime(calls, mode: mode)
            try XCTUnwrap(calls.emitPeers)(list([peer("7", "My Account", saved: mode == "quick"), peer("8", "Alice")]))
            _ = runtime.flush()
            for (id, title) in [("row_7", ownTitle), ("row_8", "Alice")] {
                let row = try XCTUnwrap(element(id, in: runtime))
                var texts: [String] = []
                row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
                XCTAssertEqual(texts, [title])
                XCTAssertEqual(row.style.accessibilityLabel, title)
            }
        }
    }

    func testClickOpensTheRow() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try recents(calls, runtime)
        try click("row_13", in: runtime)
        XCTAssertEqual(runtime.value(of: "highlighted"), "13")
        XCTAssertEqual(calls.actions, ["openChat 13 ", "done"])
    }

    func testPeerMarksDisappearOverForumTopicsAndReturnOnEscape() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        guard case var .record(user) = peer("41", "Alice") else { return XCTFail() }
        user["leftMark"] = "peerStatus:41:left"
        user["mark"] = "peerStatus:41"
        try XCTUnwrap(calls.emitPeers)(list([peer("40", "Developers", forum: true), .record(user)]))
        _ = runtime.flush()

        func marks() throws -> [String] {
            let row = try XCTUnwrap(element("row_41", in: runtime))
            var names: [String] = []
            row.forEachDescendant { if $0.kind == .media { names.append($0.style.image) } }
            return names
        }

        let expected = ["peerStatus:41:left", "peerStatus:41"]
        XCTAssertEqual(try marks(), expected)
        key(runtime, "return")
        try XCTUnwrap(calls.emitTopics)(.record(["peer": "40", "ready": true, "items": .list([topic("1", "General")])]))
        _ = runtime.flush()
        XCTAssertEqual(try marks(), [])
        key(runtime, "escape")
        XCTAssertEqual(try marks(), expected)
    }

    func testForumTopicsOpenFilterAndLeave() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let update = try XCTUnwrap(calls.emitPeers)
        try type(runtime, "dev")
        update(list([peer("40", "Developers", forum: true), peer("41", "Design")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.topicsPeers, [""])
        key(runtime, "return")
        XCTAssertEqual(calls.actions, [])
        XCTAssertEqual(runtime.value(of: "forum"), "40")
        XCTAssertEqual(runtime.value(of: "query"), "")
        XCTAssertEqual(calls.topicsPeers, ["", "40"])
        XCTAssertEqual(try offsets(runtime).peers, 0)
        XCTAssertEqual(try offsets(runtime).topics, 200)

        XCTAssertTrue(runtime.handle("key", ["escape"]))
        XCTAssertEqual(calls.passed, 1)

        let topics = try XCTUnwrap(calls.emitTopics)
        topics(.record(["peer": "40", "ready": .bool(true), "items": .list([topic("1", "General"), topic("8", "Releases"), topic("9", "Bugs")])]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "topicHighlighted"), "1")
        XCTAssertNotNil(element("topic_8", in: runtime))
        XCTAssertNotNil(element("row_41", in: runtime))
        XCTAssertEqual(try offsets(runtime).peers, -100)
        XCTAssertEqual(try offsets(runtime).topics, 0)
        key(runtime, "down")
        XCTAssertEqual(runtime.value(of: "topicHighlighted"), "8")
        XCTAssertEqual(calls.reveals, ["topic_8 top"])

        try click("row_41", in: runtime)
        XCTAssertEqual(calls.actions, [])

        try type(runtime, "BU")
        XCTAssertNil(element("topic_8", in: runtime))
        XCTAssertNotNil(element("topic_9", in: runtime))
        XCTAssertEqual(runtime.value(of: "topicHighlighted"), "9")
        XCTAssertEqual(calls.topicsPeers, ["", "40"])

        key(runtime, "escape")
        XCTAssertEqual(runtime.value(of: "forum"), "")
        XCTAssertEqual(runtime.value(of: "query"), "")
        XCTAssertNotNil(element("row_41", in: runtime))
        XCTAssertNotNil(element("topic_9", in: runtime))
        XCTAssertEqual(try offsets(runtime).peers, 0)
        XCTAssertEqual(try offsets(runtime).topics, 300)
        XCTAssertEqual(calls.passed, 1)

        key(runtime, "return")
        XCTAssertEqual(runtime.value(of: "forum"), "40")
        topics(.record(["peer": "40", "ready": .bool(true), "items": .list([topic("77", "Stale")])]))
        _ = runtime.flush()
        XCTAssertNotNil(element("row_41", in: runtime))
        XCTAssertNil(element("topic_9", in: runtime))
        XCTAssertEqual(try offsets(runtime).topics, 200)
        try XCTUnwrap(calls.emitTopics)(.record(["peer": "40", "ready": .bool(true), "items": .list([topic("1", "General"), topic("8", "Releases")])]))
        _ = runtime.flush()
        topics(.record(["peer": "40", "ready": .bool(true), "items": .list([topic("77", "Stale")])]))
        _ = runtime.flush()
        try click("topic_8", in: runtime)
        XCTAssertEqual(calls.actions, ["openTopic 40 8", "done"])
    }

    func testReturnWithoutTopicsIsSwallowed() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try XCTUnwrap(calls.emitPeers)(list([peer("40", "Developers", forum: true)]))
        _ = runtime.flush()
        key(runtime, "return")
        try XCTUnwrap(calls.emitTopics)(.record(["peer": "40", "ready": .bool(true), "items": .list([])]))
        _ = runtime.flush()
        key(runtime, "return")
        key(runtime, "down")
        XCTAssertEqual(calls.actions, [])
        XCTAssertEqual(calls.passed, 0)
        XCTAssertEqual(runtime.value(of: "forum"), "40")
    }

    func testAccountSwitcherSwitchesAndAddsAccounts() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, mode: "accounts")
        let update = try XCTUnwrap(calls.emitPeers)
        let addAccount: Value = .record(["kind": "addAccount", "id": "addAccount"])
        update(list([peer("1", "Me", account: "100"), peer("2", "Work", account: "200"), addAccount], limit: 3))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "highlighted"), "1")
        key(runtime, "down")
        key(runtime, "return")
        XCTAssertEqual(calls.actions, ["switchAccount 200", "done"])

        calls.actions = []
        key(runtime, "down")
        XCTAssertEqual(runtime.value(of: "highlighted"), "addAccount")
        key(runtime, "return")
        XCTAssertEqual(calls.actions, ["addAccount", "done"])

        calls.actions = []
        update(list([peer("1", "Me", account: "100"), peer("2", "Work", account: "200"), peer("3", "Home", account: "300"), addAccount], limit: 3))
        _ = runtime.flush()
        try click("row_addAccount", in: runtime)
        XCTAssertEqual(calls.actions, ["accountsLimit 3", "done"])

        calls.actions = []
        update(list([peer("1", "Me", account: "100"), peer("2", "Work", account: "200", premium: true), peer("3", "Home", account: "300"), addAccount], limit: 3))
        _ = runtime.flush()
        key(runtime, "up")
        key(runtime, "return")
        XCTAssertEqual(calls.actions, ["addAccount", "done"])
    }
}
