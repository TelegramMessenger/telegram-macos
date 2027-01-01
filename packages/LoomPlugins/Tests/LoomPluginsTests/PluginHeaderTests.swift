import Foundation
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
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files()), consent: ["ui.page", "ui.modal"])
        let (interface, page, window) = try openPluginTestPage(runtime, directoryPrefix: "loom-plugin-header-", theme: .dark)
        page.surface.pluginView.updateNow()

        let chrome = try XCTUnwrap(page.surface.floatingChrome)
        let back = try XCTUnwrap(chrome.buttons["back"])
        XCTAssertEqual(page.view.subviews, [page.surface.content, chrome.host as LoomPlatformView])
        for control in [back.platformView, chrome.badge] as [LoomPlatformView] {
            let center = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: page.view.superview)
            let hit = try XCTUnwrap(page.view.hitTest(center))
            XCTAssertTrue(hit === control || hit.isDescendant(of: control))
        }
        var backs = 0
        page.onBack = { backs += 1 }
        try pressPluginTestButton(back)
        XCTAssertEqual(backs, 1)
        XCTAssertEqual(page.surface.pluginView.runtime.value(of: "taps")?.asInt, 0)
        XCTAssertEqual(runtime.composerFrames(in: window).count, 2)

        window.setContentSize(CGSize(width: 360, height: 500))
        page.view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
        page.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chrome.insets.collapsed)
        chrome.badge.updateNow()
        XCTAssertNil(chrome.badge.pageRect(id: "badge-text"))
        XCTAssertNotNil(chrome.badge.pageRect(id: "badge-icon"))

        interface.present(try XCTUnwrap(runtime.contributions(.modal).first), context: .modal(nil))
        try pressPluginTestButton(XCTUnwrap(interface.modal?.surface.floatingChrome?.buttons["close"]))
        XCTAssertNil(interface.modal)
    }

    func testTheBadgeIsAsWideAsItsNameMeasures() {
        for name in ["Weather", "Погода за окном", "天气预报", "Cats 🐱👨‍👩‍👧", String(repeating: "Long name ", count: 9)] {
            let chrome = LoomPluginFloatingChrome(name: name, icon: "", theme: .dark, leading: [], trailing: [], localize: { $0 }, images: nil)
            chrome.layout(width: 2000, leadingObstruction: 0)
            XCTAssertEqual(chrome.badge.frame.width, min(180, ceil(LoomTextMetrics.width(name, font: .init(size: 12, weight: "semibold")))) + 44, name)
        }
    }

    func testPluginChromeInsetsExposeBottomTabBarObstruction() throws {
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files(entries: [
            ["id": "tab", "point": "tab", "document": "main", "title": "Own Tab Header", "header": "plugin"]
        ])), consent: ["ui.page", "ui.modal"])
        let (interface, window) = try pluginTestInterface(runtime, directoryPrefix: "loom-plugin-tab-header-", theme: .dark)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.tab).first)
        let page = try XCTUnwrap(interface.makeTabPage(item, size: CGSize(width: 700, height: 500), leadingInset: 0))
        showPluginTestContent(page.view, in: window)
        page.view.layoutSubtreeIfNeeded()
        let insets = page.surface.session.chromeInsets
        XCTAssertEqual(insets.bottom, LoomPluginChromeInsets.tabBarBottom)
    }
}
