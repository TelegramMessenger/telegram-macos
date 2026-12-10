import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
@testable import LoomPlugins
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest

final class PluginComponentsTests: XCTestCase {
    private var runtime: LoomPluginRuntime?
    private var window: NSWindow?

    static let settings = """
    state context = [:]
    state notify = true
    state opened = ""
    state reset = 0
    on toggle(id) { if id == "notify" { notify = !notify } }
    on open(id) { if id == "reset" { reset += 1 } else { opened = id } }
    Screen {
        SectionGap()
        Header(text: "Notifications")
        Card {
            SwitchRow(title: "Show notifications", on: notify, id: "notify")
            RowSeparator()
            Row(id: "sound") { RowIcon(name: "icon.settingsNotifications"); RowTitle(text: "Sound"); Spacer(); RowValue(text: opened); RowNext() }
            RowSeparator()
            for i in range(0, 12) key i {
                VStack(spacing: 0) { if i > 0 { RowSeparator() }; LinkRow(title: "Item \\(i)", id: "item\\(i)", value: "\\(i)") }
            }
        }
        Footer(text: "Applies to new messages.")
        SectionGap()
        Card { ActionRow(title: "Reset", id: "reset", color: "red") }
    }
    """

    private func files(_ source: String) throws -> [String: Data] {
        let manifest: [String: Any] = [
            "format": 1, "id": "com.example.components", "name": "Components", "version": "1.0.0", "author": "Example",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"], "permissions": [] as [Any],
            "extensions": [["id": "settings", "point": "settings", "document": "main", "title": "Components"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func open(_ source: String) throws -> (LoomPluginSession, LoomView) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(source))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-components-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: directory, store: { store })
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: plan.added)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        self.runtime = runtime
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        addTeardownBlock { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 360, height: 900)))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        self.window = window
        view.updateNow()
        XCTAssertTrue(session.active)
        return (session, view)
    }

    func testComponentTapsRunTheDocumentsOwnHandlers() throws {
        let (session, view) = try open(Self.settings)
        func tap(_ id: String) throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id), id)), id)
            view.updateNow()
        }
        try tap("notify")
        XCTAssertEqual(view.runtime.value(of: "notify"), .bool(false))
        try tap("sound")
        XCTAssertEqual(view.runtime.value(of: "opened"), .string("sound"))
        try tap("item3")
        XCTAssertEqual(view.runtime.value(of: "opened"), .string("item3"))
        try tap("reset")
        XCTAssertEqual(view.runtime.value(of: "reset"), .int(1))
        XCTAssertTrue(session.active)
        XCTAssertFalse(session.recentEvents.contains { ["toggle", "open"].contains($0.name) }, "handled emits stay inside the add-on")
    }

    func testAnUnhandledComponentTapIsHarmless() throws {
        let (session, view) = try open("state context = [:]\nstate n = 0\nScreen { Card { Row(id: \"plain\") { RowTitle(text: \"Plain\") } } }")
        _ = view.automationTap(try XCTUnwrap(view.element(id: "plain")))
        view.updateNow()
        XCTAssertTrue(session.active)
        XCTAssertEqual(view.runtime.value(of: "n"), .int(0))
    }

    func testASettingsAddonFitsTheBudget() throws {
        let package = try LoomPluginPackage(files: files(Self.settings))
        let summary = try XCTUnwrap(package.budgetSummary["main"])
        let nodes = try XCTUnwrap(summary.split(separator: " ").first { $0.hasPrefix("nodes=") })
        let used = try XCTUnwrap(Int(nodes.dropFirst("nodes=".count).split(separator: "/")[0]))
        XCTAssertLessThan(used, LoomPluginBudget.initial.nodes / 4, summary)
    }

    func testThemeImagesAreBoundedToAddonIcons() {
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
        sandboxed.prefetchImages?(["check", "icon.giftTon", "icon.emptySearch"])
        XCTAssertEqual(requested, ["next", "icon.settingsPrivacy"])
        XCTAssertEqual(prefetched, ["check", "icon.emptySearch"])
    }
}
