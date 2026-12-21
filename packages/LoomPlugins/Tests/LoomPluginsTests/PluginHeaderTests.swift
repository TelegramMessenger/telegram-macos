import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginHeaderTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.header"
    private let source = """
    import plugin
    state context = [:]
    state insets = ["top": 0, "leading": 0, "trailing": 0, "bottom": 0, "collapsed": false] from plugin.chromeInsets()
    state taps = 0
    ZStack(alignment: .topLeading) {
        Rect().background("#00FF00").fillWidth().fillHeight().onTap { taps += 1 }.id("full-bleed")
        Rect().background("#FF0000").frame(width: 2000, height: 200).onTap { taps += 1 }.id("cover")
    }.fillWidth().fillHeight()
    """

    private func files(entries: [JSON]? = nil) throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Header Test", source: source,
                               permissions: pluginFixturePermissions(["ui.page", "ui.modal"], required: true), entries: entries ?? [
            ["id": "page", "point": "page", "document": "main", "title": "Own Header", "header": "plugin"],
            ["id": "modal", "point": "modal", "document": "main", "title": "Window", "header": "plugin"]
        ])
    }

    func testPluginHeaderKeepsHostControlsClickableAbovePluginAndCollapsesBadge() throws {
        _ = NSApplication.shared
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-header-"))
        try registry.install(registry.prepare(LoomPluginPackage(files: files())), consent: ["ui.page", "ui.modal"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let (interface, page, window) = try openPluginTestPage(runtime, directoryPrefix: "loom-plugin-header-", theme: .dark)
        page.surface.pluginView.updateNow()

        let chrome = try XCTUnwrap(page.surface.floatingChrome)
        let back = try XCTUnwrap(chrome.buttons["back"])
        XCTAssertEqual(page.view.subviews, [page.surface.content, chrome.host])
        for control in [back, chrome.badge] {
            let center = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: page.view.superview)
            let hit = try XCTUnwrap(page.view.hitTest(center))
            XCTAssertTrue(hit === control || hit.isDescendant(of: control))
        }
        var backs = 0
        page.onBack = { backs += 1 }
        try tapComposer(back, "button")
        XCTAssertEqual(backs, 1)
        XCTAssertEqual(page.surface.pluginView.runtime.value(of: "taps")?.asInt, 0)
        XCTAssertEqual(runtime.composerFrames(in: window).count, 2)

        window.setContentSize(NSSize(width: 360, height: 500))
        page.view.frame = NSRect(x: 0, y: 0, width: 360, height: 500)
        page.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chrome.insets.collapsed)
        chrome.badge.updateNow()
        XCTAssertNil(chrome.badge.element(id: "badge-text"))
        XCTAssertNotNil(chrome.badge.element(id: "badge-icon"))

        interface.present(try XCTUnwrap(runtime.contributions(.modal).first), context: .modal(nil))
        try tapComposer(try XCTUnwrap(interface.modal?.surface.floatingChrome?.buttons["close"]), "button")
        XCTAssertNil(interface.modal)
    }

    func testManifestAllowsTheHeaderOnlyOnSurfacesWithChrome() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(entries: [
            ["id": "accessory", "point": "chatInputAccessory", "document": "main", "title": "Accessory", "header": "plugin"]
        ])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "header": "fullscreen"]
        ])))
        XCTAssertNoThrow(try LoomPluginPackage(files: files(entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "header": "app"]
        ])))
    }
}
