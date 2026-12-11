import AppKit
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginChatListMenuTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.menu"

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-menu-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func package(entries: Int) throws -> LoomPluginPackage {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Menu Test", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "ui.page", "required": false, "reason": "Needed for the test"]],
            "extensions": (0..<entries).map { index -> JSON in
                ["id": "entry\(index)", "point": "chatListMenu", "document": "main", "title": "Entry \(index)", "header": "plugin"]
            }
        ]
        return try LoomPluginPackage(files: ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                                             "documents/main.loom": Data("import plugin\nstate context = [:]\nText(\"menu page\").id(\"body\")".utf8)])
    }

    private func setUp(entries: Int, consent: Set<String>? = ["ui.page"]) throws -> (LoomPluginRegistry, LoomPluginRuntime, LoomPluginInterface) {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        if let consent {
            try registry.install(registry.prepare(package(entries: entries)), consent: consent)
        }
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        return (registry, runtime, interface)
    }

    func testMenuEntryOpensAFullHeightPageInTheMainArea() throws {
        let (_, runtime, interface) = try setUp(entries: 1)
        let groups = interface.chatListMenuGroups()
        XCTAssertEqual(groups.map(\.pluginName), ["Menu Test"])
        XCTAssertEqual(groups.first?.items.map(\.title), ["Entry 0"])
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.openChatListMenu(try XCTUnwrap(groups.first?.items.first))
        let page = try XCTUnwrap(pushed, "the entry opens as a page pushed into the main navigation")
        XCTAssertTrue(page.ownsHeader)
        XCTAssertNotNil(page.view.floatingChrome?.back)
        XCTAssertEqual(runtime.sessions(plugin: pluginID).first?.context, .chatListMenu)
        XCTAssertTrue(runtime.registry.journal(pluginID).contains { $0.operation == "open.chatListMenu" && $0.allowed })
    }

    func testMenuShowsAnEnabledPluginWithOrWithoutThePageGrant() throws {
        let (registry, runtime, interface) = try setUp(entries: 1, consent: [])
        XCTAssertEqual(interface.chatListMenuGroups().first?.items.map(\.title), ["Entry 0"], "without ui.page the item still shows and asks for it when chosen")
        try runtime.grantFromSettings("ui.page", record: try XCTUnwrap(registry.record(pluginID)))
        XCTAssertEqual(interface.chatListMenuGroups().count, 1)
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(interface.chatListMenuGroups().isEmpty, "a disabled plugin offers nothing")
    }

    func testMenuItemAppearsRightAfterAnInstallWhileRunning() throws {
        let (registry, runtime, interface) = try setUp(entries: 1, consent: nil)
        XCTAssertTrue(interface.chatListMenuGroups().isEmpty)
        var changes = 0
        let forward = runtime.didChange
        runtime.didChange = { changes += 1; forward?() }
        try registry.install(registry.prepare(package(entries: 1)), consent: ["ui.page"])
        XCTAssertGreaterThan(changes, 0, "an install notifies the host, which refreshes its hooks")
        XCTAssertTrue(runtime.activePoints.contains(.chatListMenu))
        XCTAssertEqual(interface.chatListMenuGroups().first?.items.map(\.title), ["Entry 0"])
    }

    func testChoosingTheItemWithoutThePageGrantAsksForItThenOpensThePage() throws {
        let (registry, runtime, interface) = try setUp(entries: 1, consent: [])
        var asked: [String] = []
        var answer: ((Bool) -> Void)?
        runtime.requestPermission = { record, grant, completion in
            asked.append(record.manifest.id + " " + grant)
            answer = completion
        }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        let item = try XCTUnwrap(interface.chatListMenuGroups().first?.items.first)

        interface.openChatListMenu(item)
        XCTAssertEqual(asked, [pluginID + " ui.page"], "the normal permission request")
        XCTAssertNil(pushed, "nothing opens before the answer")
        try XCTUnwrap(answer)(true)
        XCTAssertTrue(try XCTUnwrap(registry.record(pluginID)).grants.contains("ui.page"))
        let page = try XCTUnwrap(pushed, "the page opens once the grant is given")
        XCTAssertTrue(page.ownsHeader)
        XCTAssertEqual(runtime.sessions(plugin: pluginID).first?.context, .chatListMenu)

        asked = []
        interface.openChatListMenu(item)
        XCTAssertTrue(asked.isEmpty, "a granted plugin opens without asking again")
    }

    func testDecliningThePageGrantOpensNothing() throws {
        let (registry, runtime, interface) = try setUp(entries: 1, consent: [])
        runtime.requestPermission = { _, _, completion in completion(false) }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.openChatListMenu(try XCTUnwrap(interface.chatListMenuGroups().first?.items.first))
        XCTAssertNil(pushed)
        XCTAssertFalse(try XCTUnwrap(registry.record(pluginID)).grants.contains("ui.page"))
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
    }

    func testExtraEntriesGoToMore() throws {
        let (_, _, interface) = try setUp(entries: 5)
        let group = try XCTUnwrap(interface.chatListMenuGroups().first)
        XCTAssertEqual(group.items.count, LoomPluginInterface.chatListMenuItemsPerPlugin)
        XCTAssertEqual(group.more.map(\.title), ["Entry 3", "Entry 4"])
    }

    func testOpeningNeedsTheMenuGesture() throws {
        let (_, runtime, _) = try setUp(entries: 1)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.chatListMenu).first)
        XCTAssertThrowsError(try runtime.open(item, context: .chatListMenu), "a plugin can't open its menu page by itself")
    }
}
