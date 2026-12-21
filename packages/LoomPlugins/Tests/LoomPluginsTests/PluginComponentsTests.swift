import AppKit
import LoomCore
@testable import LoomPlugins
@_spi(LoomTools) import LoomUI
import XCTest

final class PluginComponentsTests: XCTestCase {
    func testComponentTapsStayInsideAddonAndThemeImagesAreBounded() throws {
        _ = NSApplication.shared
        let source = """
        state context = [:]
        state notify = true
        state opened = ""
        on toggle(id) { if id == "notify" { notify = !notify } }
        on open(id) { opened = id }
        Screen {
            Card {
                SwitchRow(title: "Show", on: notify, id: "notify")
                Row(id: "sound") { RowTitle(text: "Sound") }
            }
        }
        """
        let package = try LoomPluginPackage(files: pluginFixtureFiles(id: "com.example.components", name: "Components", source: source, author: "Example"))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-components-"))
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: plan.added)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let session = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 360, height: 400)))
        view.updateNow()
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "notify"))))
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "sound"))))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "notify"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "opened"), .string("sound"))
        XCTAssertFalse(session.recentEvents.contains { ["toggle", "open"].contains($0.name) })

        var requested: [String] = []
        var prefetched: [String] = []
        let image = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        var theme = LoomTheme.light
        theme.images = { name in requested.append(name); return image }
        theme.prefetchImages = { prefetched += $0 }
        let sandboxed = LoomPluginRuntime.sandboxedTheme(theme)
        XCTAssertNotNil(sandboxed.images?("next"))
        XCTAssertNotNil(sandboxed.images?("icon.settingsPrivacy"))
        XCTAssertNil(sandboxed.images?("icon.fragmentBoostLevel.7"))
        XCTAssertNil(sandboxed.images?("icon.affiliateBadge"))
        sandboxed.prefetchImages?(["check", "theme:Icon_Ton_Currency:white", "icon.emptySearch"])
        XCTAssertEqual(requested, ["next", "icon.settingsPrivacy"])
        XCTAssertEqual(prefetched, ["check", "icon.emptySearch"])
    }
}
