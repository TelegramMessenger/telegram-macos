import AppKit
import LoomCore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginEmptyChatTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let backend = FakeComposerBackend()

    private func package(id: String, version: String = "1.0.0", entries: [JSON],
                         grants: [String: Bool] = ["ui.page": true]) throws -> LoomPluginPackage {
        let source = "import plugin\nstate context = [:]\nVStack { Text(context.point ?? \"\").id(\"point\"); Button(\"Alice\") { plugin.composeTo(\"peer:0:7\") }.id(\"alice\") }"
        return try LoomPluginPackage(files: pluginFixtureFiles(id: id, name: "Plugin " + id, source: source, version: version,
                                                               permissions: pluginFixturePermissions(grants), entries: entries))
    }

    private func emptyChatEntries(header: String? = nil) -> [JSON] {
        var pane: JSON = ["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]
        if let header { pane["header"] = header }
        return [pane, ["id": "page", "point": "page", "document": "main", "title": "Page"]]
    }

    func testManifestRulesForKeepInNavigationAndEmptyChat() throws {
        let kept = try package(id: "org.example.kept", entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "keepInNavigation": true],
            ["id": "menu", "point": "chatListMenu", "document": "main", "title": "Menu", "keepInNavigation": true],
            ["id": "plain", "point": "page", "document": "main", "title": "Plain", "keepInNavigation": false]
        ])
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(kept.manifest))
        XCTAssertEqual(decoded.extensions.map(\.keepsInNavigation), [true, true, false])
        for point in ["modal", "tab", "floatingPanel", "emptyChat", "widget"] {
            XCTAssertThrowsError(try package(id: "org.example.wrong", entries: [
                ["id": "entry", "point": point, "document": "main", "title": "Entry", "keepInNavigation": true]
            ], grants: ["ui.page": true, "ui.modal": true]))
        }
        XCTAssertNoThrow(try package(id: "org.example.pane", entries: emptyChatEntries(header: "plugin")))
        XCTAssertThrowsError(try package(id: "org.example.pane", entries: emptyChatEntries(), grants: ["store": true]))
        XCTAssertThrowsError(try package(id: "org.example.pane", entries: emptyChatEntries() + [
            ["id": "second", "point": "emptyChat", "document": "main", "title": "Second"]
        ]))
    }

    func testExclusiveOwnershipRevocationPrivacyUpdateAndComposerLifecycle() throws {
        _ = NSApplication.shared
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-empty-"))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.composerBackend = { [backend] in backend }

        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries(header: "plugin"),
                                                      grants: ["ui.page": false, "messages.compose": true, "chats.read": true])),
                             consent: ["ui.page", "messages.compose", "chats.read"])
        try registry.install(registry.prepare(package(id: "org.example.beta", entries: emptyChatEntries())), consent: ["ui.page"])
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")
        XCTAssertEqual(registry.record("org.example.beta")?.showsWhenNoChat, false)
        let other = try XCTUnwrap(runtime.contributions(LoomPluginPoint.emptyChat).first { $0.pluginID == "org.example.beta" })
        XCTAssertThrowsError(try runtime.open(other, context: .emptyChat))

        try registry.setShowsWhenNoChat(true, plugin: "org.example.beta")
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, false)
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.beta")
        try registry.setShowsWhenNoChat(true, plugin: "org.example.alpha")

        try registry.setEnabled(false, plugin: "org.example.alpha")
        XCTAssertNil(runtime.emptyChat)
        try registry.setEnabled(true, plugin: "org.example.alpha")
        try registry.revoke("ui.page", plugin: "org.example.alpha")
        XCTAssertNil(runtime.emptyChat)
        try runtime.grantFromSettings("ui.page", record: try XCTUnwrap(registry.record("org.example.alpha")))
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
        XCTAssertNil(runtime.emptyChat)
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false))
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")

        let window = pluginTestWindow(NSRect(x: 40, y: 40, width: 700, height: 500))
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try pluginTestDirectory(prefix: "loom-plugin-empty-").appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        let page = try XCTUnwrap(interface.makeTabPage(try XCTUnwrap(runtime.emptyChat), size: CGSize(width: 700, height: 500), leadingInset: 0))
        page.view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        XCTAssertNil(page.surface.floatingChrome?.buttons["back"])
        let composer = try XCTUnwrap(page.surface.composer)
        XCTAssertNil(composer.target)
        let button = try XCTUnwrap(page.surface.pluginView.element(id: "alice"))
        page.surface.pluginView.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        XCTAssertEqual(composer.target?.id, "peer:0:7")
        page.close()
        XCTAssertTrue(runtime.sessions(plugin: "org.example.alpha").isEmpty)

        try registry.setShowsWhenNoChat(false, plugin: "org.example.alpha")
        try registry.install(registry.prepare(package(id: "org.example.alpha", version: "1.0.1", entries: emptyChatEntries())), consent: ["ui.page"])
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, false)
        try registry.install(registry.prepare(package(id: "org.example.alpha", version: "1.0.2", entries: [["id": "page", "point": "page", "document": "main", "title": "Page"]])), consent: ["ui.page"])
        XCTAssertNil(registry.record("org.example.alpha")?.showsWhenNoChat)
    }
}
