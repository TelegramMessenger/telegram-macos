import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelBlocklistFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a chat that isn't a channel or group shows the empty text (community or group wording) with a spinner while loading",
        "with the ban permission: Remove User (picks a member and bans them) and the group or channel description; hidden while searching",
        "BLOCKED: one row per banned user with who blocked or restricted them; clicking opens the profile; a row being unbanned is disabled",
        "Edit/Done (only with the ban permission) shows remove buttons on every row but the creator's; remove unbans",
        "the context menu: Add To Group (groups only) and Remove",
        "search (Cmd+F) lists restricted and banned users matching the query; scrolling to the end loads more",
        "title PeerInfo.RemovedUsers; analytics peer_info.removed_users or community.removed_users (set by the source)",
    ]

    private final class Stubs {
        var calls: [String] = []
        var queries: [String] = []
        var update: ((Value) -> Void)?
    }

    private func peer(_ id: String, status: Value = .record(["restrictedBy": "Admin", "blocked": true]), editable: Bool = true, removing: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string("User " + id), "avatar": .string("peer:" + id), "status": status, "editable": .bool(editable), "removing": .bool(removing)])
    }

    private func state(canBan: Bool = true, isChannel: Bool = false, peers: [Value]) -> Value {
        .record(["ready": .bool(true), "channel": .bool(true), "loading": .bool(false), "canBan": .bool(canBan), "isGroup": .bool(!isChannel), "isChannel": .bool(isChannel), "isCommunity": .bool(false), "peers": .list(peers)])
    }

    private func runtime(_ stubs: Stubs, initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("PeerModerationUI/Sources/PeerModerationUI/Loom/peer.blocklist.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("blocklist.state") { args, _, update in
            stubs.queries.append(args[0].text)
            stubs.update = update
            update(initial)
            return {}
        }
        for name in ["loadMore", "add"] {
            libraries.implementAction("blocklist." + name) { _, _ in stubs.calls.append(name) }
        }
        for name in ["unban", "returnToGroup", "openInfo"] {
            libraries.implementAction("blocklist." + name) { args, _ in stubs.calls.append(name + " " + args[0].text) }
        }
        libraries.implementAction("ui.menu") { args, _ in
            var ids: [String] = []
            if case let .list(items) = args[1] {
                for item in items {
                    if case let .record(fields) = item, let id = fields["id"]?.asString { ids.append(id) }
                }
            }
            stubs.calls.append("menu " + ids.joined(separator: ","))
        }
        libraries.implementAction("ui.pass") { _, _ in stubs.calls.append("pass") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.removed_users"))
        XCTAssertEqual(document.meta["search"], .string("searching"))
        XCTAssertEqual(document.meta["barButtons"], .string("bar"))
        XCTAssertNil(document.meta["done"])
        XCTAssertEqual(document.title, "PeerInfo.RemovedUsers")
        let environment = DefaultEnvironment(strings: ["Channel.Blacklist.BlockedBy": "Blocked by %@", "Channel.Blacklist.RestrictedBy": "Restricted by %@"])
        let runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func bar(_ runtime: LoomRuntime) -> [String: LoomBarButtonSpec] {
        _ = runtime.flush()
        let specs = LoomBarButtonSpec.parse(runtime.value(of: "bar"))
        XCTAssertEqual(specs.map(\.id), ["search", "edit"])
        return Dictionary(uniqueKeysWithValues: specs.map { ($0.id, $0) })
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    func testPeerStatusText() throws {
        let cases: [(Value, String)] = [
            (.record(["restrictedBy": "Admin", "blocked": true]), "Blocked by Admin"),
            (.record(["restrictedBy": "", "blocked": false]), "Restricted by "),
            (.record(["botAccess": true]), "PeerInfo.BotStatus.HasAccess"),
            (.record(["botAccess": false]), "PeerInfo.BotStatus.HasNoAccess"),
            (.record(["presence": "Online"]), "Online"),
            (.null, "Peer.Status.recently"),
        ]
        for (status, expected) in cases {
            let screen = try runtime(Stubs(), initial: state(peers: [peer("1", status: status)]))
            let row = try XCTUnwrap(element(screen, "1"))
            var texts: [String] = []
            row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertTrue(texts.contains(expected), "\(texts)")
        }
    }

    func testRowsOpenAddAndMenu() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(peers: [peer("1"), peer("2", removing: true)]))
        XCTAssertNotNil(element(runtime, "add"))
        let buttons = bar(runtime)
        XCTAssertEqual(buttons["search"]?.kind, .image("icon.chatSearch"))
        XCTAssertEqual(buttons["search"]?.label, "VoiceOver.Common.Search")
        XCTAssertEqual(buttons["search"]?.hidden, false)
        XCTAssertEqual(buttons["edit"]?.kind, .text("Navigation.Edit"))
        XCTAssertEqual(buttons["edit"]?.hidden, false)
        try tap(runtime, "add")
        try tap(runtime, "1")
        try tap(runtime, "2")
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        XCTAssertTrue(runtime.handle("picked", [.string("returnToGroup")]))
        XCTAssertTrue(runtime.handle("picked", [.string("remove")]))
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["add", "openInfo 1", "menu returnToGroup,remove", "returnToGroup 1", "unban 1", "loadMore"])
    }

    func testChannelMenuHasOnlyRemoveAndNoBanPermissionHidesEdit() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(canBan: false, isChannel: true, peers: [peer("1")]))
        XCTAssertNil(element(runtime, "add"))
        let buttons = bar(runtime)
        XCTAssertEqual(buttons["edit"]?.hidden, true)
        XCTAssertEqual(buttons["search"]?.hidden, true, "legacy hid the whole stacked bar without the ban permission")
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["menu remove"])
    }

    func testEditModeRemovesAndBlocksProfile() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(peers: [peer("1"), peer("9", editable: false)]))
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        XCTAssertEqual(bar(runtime)["edit"]?.kind, .text("Navigation.Done"))
        try tap(runtime, "1")
        XCTAssertTrue(runtime.handle("remove", [.string("1")]))
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "editing"), .bool(false))
        XCTAssertEqual(bar(runtime)["edit"]?.kind, .text("Navigation.Edit"))
        XCTAssertEqual(stubs.calls, ["unban 1"])
    }

    func testSearchRestartsSourceAndHidesAdd() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(peers: [peer("1")]))
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertTrue(runtime.handle("search", [.string("ali")]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "add"))
        XCTAssertEqual(stubs.queries.last, "ali")
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.queries.last, "")
        XCTAssertTrue(runtime.handle("key", [.string("other")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["pass"])
    }

    func testNotAChannelShowsEmptyState() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: .record(["ready": .bool(true), "channel": .bool(false), "loading": .bool(true), "isCommunity": .bool(false), "peers": .list([])]))
        XCTAssertNotNil(element(runtime, "empty"))
        XCTAssertNil(element(runtime, "add"))
    }

    func testSearchButtonTogglesSearchAndHidesWithoutRows() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(peers: []))
        XCTAssertEqual(bar(runtime)["search"]?.hidden, true, "legacy hid search until there were rows")
        XCTAssertEqual(bar(runtime)["edit"]?.hidden, false)
        stubs.update?(state(peers: [peer("1")]))
        XCTAssertEqual(bar(runtime)["search"]?.hidden, false)
        XCTAssertTrue(runtime.handle("barButton", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "searching"), .bool(true))
        stubs.update?(state(peers: []))
        XCTAssertEqual(bar(runtime)["search"]?.hidden, false, "search stays while searching")
        XCTAssertTrue(runtime.handle("barButton", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(stubs.queries.last, "")
        XCTAssertEqual(bar(runtime)["search"]?.hidden, true)
        XCTAssertEqual(stubs.calls, [])
    }
}
