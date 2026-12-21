import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginChatListMenuTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.menu"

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
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-menu-"))
        if let consent { try registry.install(registry.prepare(package(entries: entries)), consent: consent) }
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = pluginTestWindow(NSRect(x: 40, y: 40, width: 700, height: 500))
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try pluginTestDirectory(prefix: "loom-plugin-menu-").appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        return (registry, runtime, interface)
    }

    func testMenuPromptsForPageGrantRequiresGestureAndHandlesDecline() throws {
        let (registry, runtime, interface) = try setUp(entries: 1, consent: [])
        let item = try XCTUnwrap(interface.chatListMenuGroups().first?.items.first)
        var answer: ((Bool) -> Void)?
        runtime.requestPermission = { _, grant, completion in
            XCTAssertEqual(grant, "ui.page")
            answer = completion
        }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }

        interface.openChatListMenu(item)
        XCTAssertNil(pushed)
        try XCTUnwrap(answer)(false)
        XCTAssertNil(pushed)
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)

        interface.openChatListMenu(item)
        try XCTUnwrap(answer)(true)
        XCTAssertTrue(try XCTUnwrap(registry.record(pluginID)).grants.contains("ui.page"))
        XCTAssertEqual(try XCTUnwrap(pushed).ownsHeader, true)
        XCTAssertTrue(runtime.registry.journal(pluginID).contains { $0.operation == "open.chatListMenu" && $0.allowed })
        XCTAssertThrowsError(try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.chatListMenu).first), context: .chatListMenu))
    }

    func testLiveInstallDisableAndMoreOverflow() throws {
        let (registry, runtime, interface) = try setUp(entries: 5, consent: nil)
        XCTAssertTrue(interface.chatListMenuGroups().isEmpty)
        try registry.install(registry.prepare(package(entries: 5)), consent: ["ui.page"])
        XCTAssertTrue(runtime.activePoints.contains(.chatListMenu))
        let group = try XCTUnwrap(interface.chatListMenuGroups().first)
        XCTAssertEqual(group.items.count, LoomPluginInterface.chatListMenuItemsPerPlugin)
        XCTAssertEqual(group.more.map(\.title), ["Entry 3", "Entry 4"])
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(interface.chatListMenuGroups().isEmpty)
    }
}
