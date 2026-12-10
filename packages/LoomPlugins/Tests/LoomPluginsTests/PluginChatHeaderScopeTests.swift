import Foundation
import LoomAssetServer
import LoomStore
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginChatHeaderScopeTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.scope"
    private let user = LoomPluginPeer(namespace: 0, id: 42)
    private let team = LoomPluginPeer(namespace: 2, id: 77)
    private let otherGroup = LoomPluginPeer(namespace: 2, id: 78)

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private func header(_ id: String, chats: [String]? = nil, point: LoomPluginPoint = .chatHeader) -> JSON {
        var entry: JSON = ["id": id, "point": point.rawValue, "document": "main", "title": "Button"]
        if let chats { entry["chats"] = chats }
        return entry
    }

    private func files(grants: [String] = [], entries: [JSON]) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Scope", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Needed for the test"] },
            "extensions": entries
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data("state context = [:]\nText(context.point)".utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-scope-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func shown(_ runtime: LoomPluginRuntime, _ peer: LoomPluginPeer, _ kind: LoomPluginChatKind?) -> [String] {
        runtime.chatHeaderContributions(peer, kind: kind).map(\.entryID)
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
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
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
