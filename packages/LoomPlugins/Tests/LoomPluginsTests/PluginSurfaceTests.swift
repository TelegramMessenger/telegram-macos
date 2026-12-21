import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginSurfaceTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.surfaces"
    private var now: TimeInterval = 100

    private let source = """
    import plugin
    state context = [:]
    on invoke(input) { if input.point == "timer" { plugin.openModal("modal") } }
    on openModalNow { plugin.openModal("modal") }
    VStack {
        Button("Window") { plugin.openModal("modal") }.id("open-modal")
        Button("Page") { plugin.openPage("page", ["note": "hi"]) }.id("open-page")
    }
    """

    private func files(grants: [String: Bool], entries: [JSON]? = nil) throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Example", source: source,
                               permissions: pluginFixturePermissions(grants), entries: entries ?? [
            ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"],
            ["id": "page", "point": "page", "document": "main", "title": "Page"],
            ["id": "modal", "point": "modal", "document": "main", "title": "Window"],
            ["id": "timer", "point": "timer", "document": "main", "title": "Timer", "interval": 60]
        ])
    }

    private func harness(grants: Set<String> = ["ui.page", "ui.modal"]) throws -> (LoomPluginRegistry, LoomPluginRuntime) {
        let package = try LoomPluginPackage(files: files(grants: ["ui.page": false, "ui.modal": false]))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-surfaces-"))
        try registry.install(registry.prepare(package), consent: grants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.uptime = { [unowned self] in self.now }
        return (registry, runtime)
    }

    private func item(_ runtime: LoomPluginRuntime, _ point: LoomPluginPoint) throws -> LoomPluginContribution {
        try XCTUnwrap(runtime.contributions(point).first)
    }

    private func interface(_ runtime: LoomPluginRuntime) throws -> LoomPluginInterface {
        let window = pluginTestWindow(NSRect(x: 40, y: 40, width: 900, height: 700))
        addTeardownBlock { window.close() }
        let ui = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try pluginTestDirectory(prefix: "loom-plugin-surfaces-").appendingPathComponent("panels.json"),
                                     theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { ui.dismiss() }
        return ui
    }

    func testEffectBudgetsAndManifestPermissions() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: [:])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["ui.page": true], entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page"],
            ["id": "modal", "point": "modal", "document": "main", "title": "Window"]
        ])))
        let (_, runtime) = try harness()
        let panel = try runtime.open(try item(runtime, .floatingPanel), context: .floatingPanel(nil))
        defer { panel.cancel() }
        let panelView = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        XCTAssertEqual(panelView.effectBudget, .plugin)
        XCTAssertNil(panelView.effectBudget?.continuous)
        let page = try runtime.open(try item(runtime, .page), context: .page(nil), gesture: runtime.userGesture(plugin: pluginID))
        defer { page.cancel() }
        XCTAssertEqual(try XCTUnwrap(page.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300))).effectBudget, .pluginGame)
    }

    func testGestureTokenSingleModalAndDirectInputEnforcement() throws {
        let (_, runtime) = try harness()
        let page = try item(runtime, .page)
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil)))
        let expired = runtime.userGesture(plugin: pluginID)
        now += 1.5
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: expired))
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: runtime.userGesture(plugin: "org.example.other")))
        let gesture = runtime.userGesture(plugin: pluginID)
        let pageSession = try runtime.open(page, context: .page(nil), gesture: gesture)
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: gesture))
        pageSession.cancel()

        let modal = try item(runtime, .modal)
        let first = try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID))
        XCTAssertThrowsError(try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID)))
        first.cancel()
        XCTAssertThrowsError(try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID)))
        now += 1.1
        try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID)).cancel()

        var requests: [(LoomPluginContribution, LoomPluginContext, LoomPluginGesture)] = []
        runtime.showSurface = { requests.append(($0, $1, $2)) }
        runtime.runBackground(try item(runtime, .timer), context: .timer)
        let panel = try runtime.open(try item(runtime, .floatingPanel), context: .floatingPanel(nil))
        defer { panel.cancel() }
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        XCTAssertTrue(view.handle("openModalNow"))
        let button = try XCTUnwrap(view.element(id: "open-modal"))
        XCTAssertTrue(view.automationTap(button))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(runtime.registry.journal(pluginID).contains { $0.operation == "open.modal" && !$0.allowed })

        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        let pageButton = try XCTUnwrap(view.element(id: "open-page"))
        view.runtime.perform(action: try XCTUnwrap(pageButton.style.onTap), on: pageButton, directInput: true)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(requests.map(\.0.point), [.modal, .page])
    }

    func testRevocationDisableRemovalAndClosingReleaseSurfaces() throws {
        _ = NSApplication.shared
        let (registry, runtime) = try harness(grants: ["ui.page"])
        let ui = try interface(runtime)
        var pushed: LoomPluginPage?
        var dismissed = 0
        ui.pushPage = { page in pushed = page; page.onDismiss = { dismissed += 1 }; return true }
        ui.present(try item(runtime, .modal), context: .modal(nil))
        XCTAssertNil(ui.modal)

        try runtime.grantFromSettings("ui.modal", record: try XCTUnwrap(registry.record(pluginID)))
        weak var session: LoomPluginSession?
        weak var content: LoomView?
        autoreleasepool {
            ui.present(try! item(runtime, .modal), context: .modal(nil))
            session = runtime.sessions(plugin: pluginID).first
            content = ui.modal?.surface.pluginView
            try! registry.revoke("ui.modal", plugin: pluginID)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNil(ui.modal)
        XCTAssertNil(session)
        XCTAssertNil(content)

        now += 2
        ui.present(try item(runtime, .page), context: .page(nil))
        XCTAssertNotNil(pushed)
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(ui.pages.isEmpty)
        XCTAssertEqual(dismissed, 1)
        try registry.setEnabled(true, plugin: pluginID)
        now += 2
        ui.present(try item(runtime, .page), context: .page(nil))
        try registry.remove(pluginID)
        XCTAssertTrue(ui.pages.isEmpty)
        XCTAssertEqual(dismissed, 2)
    }
}
