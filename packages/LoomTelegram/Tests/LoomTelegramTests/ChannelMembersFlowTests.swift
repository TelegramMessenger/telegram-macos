import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelMembersFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a spinner until both the contacts and the recent members load",
        "the hide-members switch with its footer for large enough groups the account can add to; toggling it updates the setting",
        "Add Members / Add Subscribers with the add icon when the account may invite (channels add the list description); it picks contacts and adds them",
        "contacts first under Contacts / Group Contacts, then Other Members; rows show the owner/admin badge or member tag",
        "clicking a row (outside edit mode) or right clicking shows edit tag (when allowed), open info and delete (when removable)",
        "Edit/Done shows remove buttons on removable rows; removing disables the row until the server answers",
        "Cmd+F opens the member search modal; scrolling to the end loads more",
        "title PeerInfo.Subscribers for channels, PeerInfo.Members for groups; analytics peer_info.members",
    ]

    private final class Stubs {
        var calls: [String] = []
    }

    private func row(_ id: String, role: String = "member", rank: String? = nil, presence: String? = "online", isBot: Bool = false, labelColor: String = "", removable: Bool = true, editTag: Bool = false, removing: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string("User " + id), "avatar": .string("peer:" + id), "presence": presence.map(Value.string) ?? .null, "isBot": .bool(isBot), "rank": rank.map(Value.string) ?? .null, "role": .string(role), "labelColor": .string(labelColor), "removable": .bool(removable), "editTag": .bool(editTag), "removing": .bool(removing)])
    }

    private func runtime(_ stubs: Stubs, state: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("PeerModerationUI/Sources/PeerModerationUI/Loom/peer.members.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("members.state") { _, _, update in
            update(state)
            return {}
        }
        for name in ["loadMore", "add", "search"] {
            libraries.implementAction("members." + name) { _, _ in stubs.calls.append(name) }
        }
        for name in ["remove", "openInfo", "editTag", "toggleHideMembers"] {
            libraries.implementAction("members." + name) { args, _ in stubs.calls.append(name + " " + args[0].text) }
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
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.members"))
        XCTAssertEqual(document.meta["titleState"], .string("heading"))
        XCTAssertEqual(document.meta["barButtons"], .string("bar"))
        XCTAssertNil(document.meta["done"])
        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func state(isChannel: Bool = false, canAdd: Bool = true, hide: Value = .null, contacts: [Value] = [], others: [Value] = []) -> Value {
        .record(["ready": .bool(true), "isChannel": .bool(isChannel), "canAdd": .bool(canAdd), "hideMembers": hide, "contacts": .list(contacts), "others": .list(others)])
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

    func testRanksAndPresenceFallbacks() throws {
        let cases: [(Value, [String])] = [
            (row("1", role: "owner", labelColor: "accent"), ["User 1", "online", "Chat.OwnerBadge"]),
            (row("1", role: "admin", presence: nil, isBot: true, labelColor: "green"), ["User 1", "Presence.bot", "Chat.AdminBadge"]),
            (row("1", role: "admin", rank: "", presence: nil, labelColor: "green"), ["User 1"]),
            (row("1", rank: "Guide", presence: "Online", isBot: true), ["User 1", "Online", "Guide"]),
        ]
        for (member, expected) in cases {
            let screen = try runtime(Stubs(), state: state(others: [member]))
            let item = try XCTUnwrap(element(screen, "1"))
            var texts: [String] = []
            item.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertEqual(texts, expected)
        }
    }

    func testLoadingSpinner() throws {
        let runtime = try runtime(Stubs(), state: .record(["ready": .bool(false), "isChannel": .bool(true), "canAdd": .bool(false), "hideMembers": .null, "contacts": .list([]), "others": .list([])]))
        XCTAssertNotNil(element(runtime, "loading"))
    }

    func testGroupSectionsMenuAndActions() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: state(hide: .bool(false), contacts: [row("1", role: "owner", labelColor: "#976fff", removable: false)], others: [row("2", editTag: true)]))
        XCTAssertEqual(runtime.value(of: "heading"), .string("PeerInfo.Members"))
        XCTAssertNotNil(element(runtime, "hideMembers"))
        try tap(runtime, "hideMembers")
        try tap(runtime, "add")
        try tap(runtime, "1")
        try tap(runtime, "2")
        XCTAssertTrue(runtime.handle("picked", [.string("editTag")]))
        XCTAssertTrue(runtime.handle("picked", [.string("openInfo")]))
        XCTAssertTrue(runtime.handle("picked", [.string("remove")]))
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertTrue(runtime.handle("key", [.string("x")]))
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["toggleHideMembers true", "add", "menu openInfo", "menu editTag,openInfo,remove", "editTag 2", "openInfo 2", "remove 2", "search", "pass", "loadMore"])
    }

    func testChannelTitleAndNoAddWithoutPermission() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: state(isChannel: true, canAdd: false, others: [row("5")]))
        XCTAssertEqual(runtime.value(of: "heading"), .string("PeerInfo.Subscribers"))
        XCTAssertNil(element(runtime, "add"))
        XCTAssertNil(element(runtime, "hideMembers"))
    }

    func testEditModeRemovesOnlyRemovableRows() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: state(others: [row("1"), row("2", removable: false), row("3", removing: true)]))
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        _ = runtime.flush()
        try tap(runtime, "1")
        XCTAssertTrue(runtime.handle("remove", [.string("1")]))
        XCTAssertTrue(runtime.handle("remove", [.string("2")]))
        XCTAssertTrue(runtime.handle("remove", [.string("3")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["remove 1"])
        let specs = LoomBarButtonSpec.parse(runtime.value(of: "bar"))
        XCTAssertEqual(specs.map(\.id), ["search", "edit"])
        XCTAssertEqual(specs.last?.kind, .text("Navigation.Done"))
    }

    func testSearchBarButtonOpensMemberSearch() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: state(others: [row("1")]))
        let specs = LoomBarButtonSpec.parse(runtime.value(of: "bar"))
        XCTAssertEqual(specs, [
            LoomBarButtonSpec(id: "search", kind: .image("icon.chatSearch"), label: "VoiceOver.Common.Search"),
            LoomBarButtonSpec(id: "edit", kind: .text("Navigation.Edit")),
        ])
        XCTAssertTrue(runtime.handle("barButton", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["search"])
        XCTAssertEqual(runtime.value(of: "editing"), .bool(false))
    }
}
