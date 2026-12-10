import AppKit
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginEmptyChatTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let backend = FakeComposerBackend()

    private let source = """
    import plugin
    state context = [:]
    VStack(spacing: 0) {
        Text(context.point ?? "").id("point")
        Button("Alice") { plugin.composeTo("peer:0:7") }.id("alice")
    }.fillWidth().fillHeight()
    """

    private func files(id: String, version: String = "1.0.0", entries: [JSON],
                       grants: [String: Bool] = ["ui.page": true]) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": id, "name": "Plugin " + id, "version": version, "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.keys.sorted().map { ["id": $0, "required": grants[$0]!, "reason": "Needed for the test"] },
            "extensions": entries
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func package(id: String, version: String = "1.0.0", entries: [JSON],
                         grants: [String: Bool] = ["ui.page": true]) throws -> LoomPluginPackage {
        try LoomPluginPackage(files: files(id: id, version: version, entries: entries, grants: grants))
    }

    private func emptyChatEntries(header: String? = nil) -> [JSON] {
        var pane: JSON = ["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]
        if let header { pane["header"] = header }
        return [pane, ["id": "page", "point": "page", "document": "main", "title": "Page"]]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-empty-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func setUp() throws -> (LoomPluginRegistry, LoomPluginRuntime) {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.composerBackend = { [backend] in backend }
        return (registry, runtime)
    }

    private func interface(_ runtime: LoomPluginRuntime) throws -> (LoomPluginInterface, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        return (interface, window)
    }

    func testKeepInNavigationIsOnlyOnEntriesThatOpenAsPages() throws {
        let kept = try package(id: "org.example.kept", entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "keepInNavigation": true],
            ["id": "menu", "point": "chatListMenu", "document": "main", "title": "Menu", "keepInNavigation": true],
            ["id": "plain", "point": "page", "document": "main", "title": "Plain", "keepInNavigation": false]
        ])
        XCTAssertEqual(kept.manifest.extensions.map(\.keepsInNavigation), [true, true, false])
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(kept.manifest))
        XCTAssertEqual(decoded.extensions.map(\.keepsInNavigation), [true, true, false], "the option survives the installed index")
        for point in ["modal", "tab", "floatingPanel", "emptyChat", "widget"] {
            XCTAssertThrowsError(try package(id: "org.example.wrong", entries: [
                ["id": "entry", "point": point, "document": "main", "title": "Entry", "keepInNavigation": true]
            ], grants: ["ui.page": true, "ui.modal": true]), "keepInNavigation is refused on \(point)")
        }
    }

    func testAKeptPageIsMarkedWhenItOpens() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.kept", entries: [
            ["id": "kept", "point": "page", "document": "main", "title": "Kept", "keepInNavigation": true],
            ["id": "plain", "point": "page", "document": "main", "title": "Plain"],
            ["id": "menu", "point": "chatListMenu", "document": "main", "title": "Menu", "keepInNavigation": true]
        ])), consent: ["ui.page"])
        let (interface, _) = try interface(runtime)
        var pushed: [LoomPluginPage] = []
        interface.pushPage = { pushed.append($0); return true }
        let pages = runtime.contributions(LoomPluginPoint.page)
        interface.present(try XCTUnwrap(pages.first { $0.entryID == "kept" }), context: .page(nil))
        interface.present(try XCTUnwrap(pages.first { $0.entryID == "plain" }), context: .page(nil))
        interface.openChatListMenu(try XCTUnwrap(interface.chatListMenuGroups().first?.items.first))
        XCTAssertEqual(pushed.map(\.title), ["Kept", "Plain", "Menu"])
        XCTAssertEqual(pushed.map(\.keepsInNavigation), [true, false, true])
    }

    func testEmptyChatEntryNeedsThePagePermissionAndIsSingle() throws {
        XCTAssertNoThrow(try package(id: "org.example.pane", entries: emptyChatEntries(header: "plugin")))
        XCTAssertThrowsError(try package(id: "org.example.pane", entries: emptyChatEntries(), grants: ["store": true]))
        XCTAssertThrowsError(try package(id: "org.example.pane", entries: emptyChatEntries() + [
            ["id": "second", "point": "emptyChat", "document": "main", "title": "Second"]
        ]))
        XCTAssertTrue(LoomPluginPoint.emptyChat.drawsChrome)
        XCTAssertFalse(LoomPluginPoint.emptyChat.requiresGesture)
        XCTAssertFalse(LoomPluginPoint.emptyChat.background)
    }

    func testFirstPluginTakesTheEmptyPaneAndTheSwitchMovesItExclusively() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries())), consent: ["ui.page"])
        try registry.install(registry.prepare(package(id: "org.example.beta", entries: emptyChatEntries())), consent: ["ui.page"])
        try registry.install(registry.prepare(package(id: "org.example.plain", entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page"]
        ])), consent: ["ui.page"])
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, true, "on by default when no other plugin uses the pane")
        XCTAssertEqual(registry.record("org.example.beta")?.showsWhenNoChat, false, "off by default when another plugin already uses it")
        XCTAssertNil(registry.record("org.example.plain")?.showsWhenNoChat)
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")
        XCTAssertEqual(runtime.emptyChat?.entryID, "pane")

        var changes = 0
        let forward = runtime.didChange
        runtime.didChange = { changes += 1; forward?() }
        try registry.setShowsWhenNoChat(true, plugin: "org.example.beta")
        XCTAssertGreaterThan(changes, 0, "the host hears about the choice and swaps the pane")
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, false, "turning it on for one turns it off for the other")
        XCTAssertEqual(registry.record("org.example.beta")?.showsWhenNoChat, true)
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.beta")

        try registry.setShowsWhenNoChat(false, plugin: "org.example.beta")
        XCTAssertNil(runtime.emptyChat, "nobody owns the pane: Telegram's own empty screen shows")
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, false)
        XCTAssertThrowsError(try registry.setShowsWhenNoChat(true, plugin: "org.example.plain"))
    }

    func testDisablingRevokingHidingOrRemovingTheOwnerRestoresTheStandardPane() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries(),
                                                      grants: ["ui.page": false])), consent: ["ui.page"])
        try registry.install(registry.prepare(package(id: "org.example.beta", entries: emptyChatEntries())), consent: ["ui.page"])
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")

        try registry.setEnabled(false, plugin: "org.example.alpha")
        XCTAssertNil(runtime.emptyChat, "a disabled owner falls back to the standard pane, never to another plugin")
        try registry.setEnabled(true, plugin: "org.example.alpha")
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")

        try registry.revoke("ui.page", plugin: "org.example.alpha")
        XCTAssertNil(runtime.emptyChat, "the pane needs ui.page")
        try runtime.grantFromSettings("ui.page", record: try XCTUnwrap(registry.record("org.example.alpha")))
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")

        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
        XCTAssertNil(runtime.emptyChat, "the Hidden Chats space never shows a plugin pane")
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false))
        XCTAssertEqual(runtime.emptyChat?.pluginID, "org.example.alpha")

        runtime.setAvailable(false)
        XCTAssertNil(runtime.emptyChat)
        runtime.setAvailable(true)

        try registry.remove("org.example.alpha")
        XCTAssertNil(runtime.emptyChat)
        XCTAssertEqual(registry.record("org.example.beta")?.showsWhenNoChat, false, "the remaining plugin keeps the user's choice")
    }

    func testAnUpdateKeepsTheChoice() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries())), consent: ["ui.page"])
        try registry.setShowsWhenNoChat(false, plugin: "org.example.alpha")
        try registry.install(registry.prepare(package(id: "org.example.alpha", version: "1.0.1", entries: emptyChatEntries())), consent: ["ui.page"])
        XCTAssertEqual(registry.record("org.example.alpha")?.manifest.version.description, "1.0.1")
        XCTAssertEqual(registry.record("org.example.alpha")?.showsWhenNoChat, false)
        XCTAssertNil(runtime.emptyChat)
        try registry.install(registry.prepare(package(id: "org.example.alpha", version: "1.0.2", entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page"]
        ])), consent: ["ui.page"])
        XCTAssertNil(registry.record("org.example.alpha")?.showsWhenNoChat, "an update without the entry drops the choice")
    }

    func testOnlyTheOwnerOpensThePaneAndWithoutAGesture() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries())), consent: ["ui.page"])
        try registry.install(registry.prepare(package(id: "org.example.beta", entries: emptyChatEntries())), consent: ["ui.page"])
        let other = try XCTUnwrap(runtime.contributions(LoomPluginPoint.emptyChat).first { $0.pluginID == "org.example.beta" })
        XCTAssertThrowsError(try runtime.open(other, context: .emptyChat), "a plugin that isn't chosen can't take the pane")
        let owner = try XCTUnwrap(runtime.emptyChat)
        let session = try runtime.open(owner, context: .emptyChat)
        addTeardownBlock { session.cancel() }
        XCTAssertEqual(session.context, .emptyChat)
        XCTAssertEqual(LoomPluginContext.emptyChat.value { _ in true }, .record(["point": .string("emptyChat")]), "no chat, no payload")
        XCTAssertThrowsError(try runtime.open(owner, context: .page(nil)), "the pane entry is not a page")
    }

    func testThePaneIsAFullHeightSurfaceWithoutBackAndAComposerThatNeverTargetsAChat() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries(header: "plugin"),
                                                      grants: ["ui.page": true, "messages.compose": true, "chats.read": true])),
                             consent: ["ui.page", "messages.compose", "chats.read"])
        let (interface, window) = try interface(runtime)
        let page = try XCTUnwrap(interface.makeTabPage(try XCTUnwrap(runtime.emptyChat), size: CGSize(width: 700, height: 500), leadingInset: 0))
        page.view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.ownsHeader)
        XCTAssertNil(page.view.floatingChrome?.back, "there is nothing to go back to from the empty pane")
        XCTAssertFalse(page.keepsInNavigation)
        page.view.pluginView.updateNow()
        XCTAssertEqual(page.view.pluginView.element(id: "point")?.style.text, "emptyChat")

        let composer = try XCTUnwrap(page.view.composer)
        XCTAssertNil(composer.target)
        let button = try XCTUnwrap(page.view.pluginView.element(id: "alice"))
        page.view.pluginView.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        XCTAssertEqual(composer.target?.id, "peer:0:7", "the pane can point Telegram's composer at a chat the user opens in it")
        XCTAssertTrue(registry.journal("org.example.alpha").contains { $0.operation == "composer.target" && $0.allowed })

        page.close()
        XCTAssertTrue(runtime.sessions(plugin: "org.example.alpha").isEmpty, "closing the pane ends its session")
    }

    func testAppHeaderPaneShowsTheProvenanceRow() throws {
        let (registry, runtime) = try setUp()
        try registry.install(registry.prepare(package(id: "org.example.alpha", entries: emptyChatEntries())), consent: ["ui.page"])
        let (interface, _) = try interface(runtime)
        let page = try XCTUnwrap(interface.makeTabPage(try XCTUnwrap(runtime.emptyChat), size: CGSize(width: 700, height: 500), leadingInset: 0))
        addTeardownBlock { page.close() }
        XCTAssertFalse(page.ownsHeader)
        XCTAssertEqual(page.view.badgeText, "Plugins.Provenance · Plugin org.example.alpha")
    }
}
