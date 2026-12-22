import Foundation
import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginChatHeaderScopeTests: PluginArchiveTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.scope"
    private let user = LoomPluginPeer(namespace: 0, id: 42)
    private let team = LoomPluginPeer(namespace: 2, id: 77)
    private let otherGroup = LoomPluginPeer(namespace: 2, id: 78)

    private func header(_ id: String, chats: [String]? = nil, point: LoomPluginPoint = .chatHeader) -> JSON {
        var entry: JSON = ["id": id, "point": point.rawValue, "document": "main", "title": "Button"]
        if let chats { entry["chats"] = chats }
        return entry
    }

    private func files(grants: [String] = [], entries: [JSON]) throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Scope", source: "state context = [:]\nText(context.point)",
                               permissions: pluginFixturePermissions(grants), entries: entries)
    }

    private func shown(_ runtime: LoomPluginRuntime, _ peer: LoomPluginPeer, _ kind: LoomPluginChatKind?) -> [String] {
        runtime.chatHeaderContributions(peer, kind: kind).map(\.entryID)
    }

    func testHeaderLeavesTheGlassBackgroundVisible() throws {
        let package = try LoomPluginPackage(files: files(entries: [header("plain")]))
        let root = try pluginTestDirectory(prefix: "loom-plugin-header-")
        let registry = try LoomPluginRegistry(pluginTestRoot: root)
        try registry.install(registry.prepare(package), consent: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = pluginTestWindow(.zero)
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: root.appendingPathComponent("panels.json"),
                                            theme: { .dark }, dock: { _, _ in false })
        let view = try XCTUnwrap(interface.header(for: user, kind: .users) as? LoomView)
        XCTAssertEqual(view.backgroundToken, "clear")
    }

    func testTheManifestAcceptsKindsAndChatIdsOnlyOnChatHeaderEntries() throws {
        let kinds = try LoomPluginPackage(files: files(entries: [header("groups", chats: ["groups", "channels", "users", "bots"])]))
        XCTAssertEqual(kinds.manifest.extensions.first?.chats, ["groups", "channels", "users", "bots"], "kinds need no permission")
        let ids = try LoomPluginPackage(files: files(grants: ["chats.read"], entries: [header("team", chats: [team.id, "groups"])]))
        XCTAssertEqual(ids.manifest.extensions.first?.chats, [team.id, "groups"])
        XCTAssertNoThrow(try LoomPluginPackage(files: files(grants: ["messages.read"], entries: [header("team", chats: [team.id])])))
        XCTAssertNil(try LoomPluginPackage(files: files(entries: [header("plain")])).manifest.extensions.first?.chats, "without chats the button shows in every chat, as before")

        let invalid: [(grants: [String], entry: JSON)] = [
            ([], header("menu", chats: ["groups"], point: .chatMenu)),
            ([], header("empty", chats: [])),
            ([], header("friends", chats: ["friends"])),
            ([], header("twice", chats: ["groups", "groups"])),
            (["chats.read"], header("bad", chats: ["peer:2"])),
            (["chats.read"], header("many", chats: (1 ... 33).map { "peer:2:\($0)" })),
            ([], header("unseen", chats: [team.id])),
            (["contacts.read"], header("unseen", chats: [team.id]))
        ]
        for (grants, entry) in invalid {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: grants, entries: [entry])), "\(entry)")
        }
    }

    func testAScopedButtonShowsOnlyInMatchingChatsAndChatIdsNeedTheReadPermission() throws {
        let package = try LoomPluginPackage(files: files(grants: ["chats.read"], entries: [
            header("everywhere"),
            header("groups", chats: ["groups"]),
            header("team", chats: [team.id]),
            header("bots", chats: ["bots"])
        ]))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-scope-"))
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: plan.added)
        var hidden: Set<String> = []
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { !hidden.contains($0.id) })

        XCTAssertEqual(shown(runtime, team, .groups), ["everywhere", "groups", "team"])
        XCTAssertEqual(shown(runtime, otherGroup, .groups), ["everywhere", "groups"])
        XCTAssertEqual(shown(runtime, otherGroup, .channels), ["everywhere"])
        XCTAssertEqual(shown(runtime, user, .users), ["everywhere"])
        XCTAssertEqual(shown(runtime, user, .bots), ["everywhere", "bots"])
        XCTAssertEqual(shown(runtime, team, nil), ["everywhere", "team"], "before the chat's kind is known, only its id can match")

        try registry.revoke("chats.read", plugin: pluginID)
        XCTAssertEqual(shown(runtime, team, .groups), ["everywhere", "groups"], "without chats.read a chat id never matches, so a click can't tell the plugin which chat it is in")

        hidden = [otherGroup.id]
        XCTAssertTrue(shown(runtime, otherGroup, .groups).isEmpty, "a chat the plugin can't see gets no buttons at all")
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(shown(runtime, team, .groups).isEmpty)
    }
}
