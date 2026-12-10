import AppKit
import LoomCore
import LoomStore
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
    on invoke(input) {
        if input.point == "timer" { plugin.openModal("modal") }
    }
    on openModalNow { plugin.openModal("modal") }
    on openPageNow { plugin.openPage("page", ["note": "hi"]) }
    VStack {
        Text("Plugin · Fake").id("fake")
        Button("Window") { plugin.openModal("modal") }.id("open-modal")
        Button("Page") { plugin.openPage("page", ["note": "hi"]) }.id("open-page")
    }
    """

    private func files(grants: [String: Bool], entries: [JSON]? = nil, source: String? = nil) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Example", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.keys.sorted().map { ["id": $0, "required": grants[$0]!, "reason": "Needed for the test"] },
            "extensions": entries ?? [
                ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"],
                ["id": "page", "point": "page", "document": "main", "title": "Page"],
                ["id": "modal", "point": "modal", "document": "main", "title": "Window"],
                ["id": "timer", "point": "timer", "document": "main", "title": "Timer", "interval": 60]
            ]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data((source ?? self.source).utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-surfaces-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func pump(_ time: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: time))
    }

    private func harness(grants: Set<String> = ["ui.page", "ui.modal"]) throws -> (LoomPluginRegistry, LoomPluginRuntime) {
        let package = try LoomPluginPackage(files: files(grants: ["ui.page": false, "ui.modal": false]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: grants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.uptime = { [unowned self] in self.now }
        return (registry, runtime)
    }

    private func item(_ runtime: LoomPluginRuntime, _ point: LoomPluginPoint) throws -> LoomPluginContribution {
        try XCTUnwrap(runtime.contributions(point).first)
    }

    private func interface(_ runtime: LoomPluginRuntime, window: NSWindow) throws -> LoomPluginInterface {
        LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                            theme: { .light }, localize: { ["Plugins.Provenance": "Plugin", "Plugins.Close": "Close"][$0] ?? $0 },
                            dock: { _, _ in false })
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        return window
    }

    func testForegroundViewsRunEffectsUnderThePluginBudget() throws {
        let (_, runtime) = try harness()
        let panel = try runtime.open(try item(runtime, .floatingPanel), context: .floatingPanel(nil))
        defer { panel.cancel() }
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        XCTAssertEqual(view.effectBudget, .plugin)
        XCTAssertNil(view.effectBudget?.continuous, "panels run one-shot physics only")
        let page = try runtime.open(try item(runtime, .page), context: .page(nil), gesture: runtime.userGesture(plugin: pluginID))
        defer { page.cancel() }
        let pageView = try XCTUnwrap(page.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        XCTAssertEqual(pageView.effectBudget, .pluginGame, "pages may run continuous game physics")
        XCTAssertEqual(pageView.effectBudget?.continuous, .plugin)
        XCTAssertTrue(LoomPluginPoint.tab.hostsGames)
        XCTAssertTrue(LoomPluginPoint.emptyChat.hostsGames)
        XCTAssertTrue(LoomPluginPoint.chatListMenu.hostsGames)
        XCTAssertFalse(LoomPluginPoint.sidePanel.hostsGames)
        XCTAssertFalse(LoomPluginPoint.floatingPanel.hostsGames)
        XCTAssertFalse(LoomPluginPoint.modal.hostsGames)
        XCTAssertFalse(LoomPluginPoint.widget.hostsGames)
    }

    func testManifestDeclaresSurfacePermissions() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: [:])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["ui.page": true], entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page"],
            ["id": "modal", "point": "modal", "document": "main", "title": "Window"]
        ])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["ui.page": true], entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page"]
        ])))
        let package = try LoomPluginPackage(files: files(grants: ["ui.page": true, "ui.modal": false]))
        XCTAssertEqual(package.manifest.requiredGrants, ["ui.page"])
        XCTAssertFalse(LoomPluginPoint.page.background)
        XCTAssertTrue(LoomPluginPoint.modal.requiresGesture)
    }

    func testGestureTokenIsRequiredConsumedOnceAndExpires() throws {
        let (_, runtime) = try harness()
        let page = try item(runtime, .page)
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil)))

        let expired = runtime.userGesture(plugin: pluginID)
        now += 1.5
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: expired))

        let foreign = runtime.userGesture(plugin: "org.example.other")
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: foreign))

        let gesture = runtime.userGesture(plugin: pluginID)
        now += 0.5
        let session = try runtime.open(page, context: .page(nil), gesture: gesture)
        XCTAssertThrowsError(try runtime.open(page, context: .page(nil), gesture: gesture))
        session.cancel()
    }

    func testBackgroundAndProgrammaticCallsCannotOpenSurfaces() throws {
        let (_, runtime) = try harness()
        var requests: [(LoomPluginContribution, LoomPluginContext, LoomPluginGesture)] = []
        runtime.showSurface = { requests.append(($0, $1, $2)) }

        runtime.runBackground(try item(runtime, .timer), context: .timer)
        let panel = try runtime.open(try item(runtime, .floatingPanel), context: .floatingPanel(nil))
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        XCTAssertTrue(view.handle("openModalNow"))
        let button = try XCTUnwrap(view.element(id: "open-modal"))
        XCTAssertTrue(view.automationTap(button))
        pump()
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(runtime.registry.journal(pluginID).contains { $0.operation == "open.modal" && !$0.allowed })

        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        let pageButton = try XCTUnwrap(view.element(id: "open-page"))
        view.runtime.perform(action: try XCTUnwrap(pageButton.style.onTap), on: pageButton, directInput: true)
        pump()
        XCTAssertEqual(requests.map(\.0.point), [.modal, .page])
        guard case let .record(fields)? = requests.last?.1.value({ _ in true }) else { return XCTFail("Missing page context") }
        XCTAssertEqual(fields["payload"], .record(["note": .string("hi")]))
        let modal = try runtime.open(requests[0].0, context: requests[0].1, gesture: requests[0].2)
        XCTAssertThrowsError(try runtime.open(requests[0].0, context: requests[0].1, gesture: requests[0].2))
        modal.cancel()
        panel.cancel()
    }

    func testSingleModalAndReopenCooldown() throws {
        let (_, runtime) = try harness()
        let modal = try item(runtime, .modal)
        let first = try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID))
        XCTAssertTrue(runtime.hasOpenModal)
        XCTAssertThrowsError(try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID)))
        first.cancel()
        XCTAssertFalse(runtime.hasOpenModal)
        XCTAssertThrowsError(try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID)))
        now += 1.1
        let second = try runtime.open(modal, context: .modal(nil), gesture: runtime.userGesture(plugin: pluginID))
        second.cancel()
    }

    func testBadgeIsAppDrawnAboveClippedContent() throws {
        _ = NSApplication.shared
        let (_, runtime) = try harness()
        let parent = window()
        let interface = try interface(runtime, window: parent)
        defer { interface.dismiss() }
        interface.present(try item(runtime, .modal), context: .modal(nil))
        let modal = try XCTUnwrap(interface.modal)
        let surface = modal.surface
        surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(surface.badgeText, "Plugin · Example")
        let chrome = try XCTUnwrap(surface.chrome)
        XCTAssertNotNil(chrome.element(id: "badge-icon"))
        XCTAssertTrue(surface.subviews.last === chrome)
        XCTAssertLessThanOrEqual(surface.content.frame.maxY, chrome.frame.minY)
        XCTAssertEqual(surface.content.layer?.masksToBounds, true)
        XCTAssertTrue(surface.pluginView.superview === surface.content)
        surface.addSubview(NSView(frame: surface.bounds))
        XCTAssertTrue(surface.subviews.last === chrome)
        XCTAssertLessThanOrEqual(modal.window.frame.width, LoomPluginModal.maximum.width + 1)
        XCTAssertEqual(modal.window.frame.midX, parent.frame.midX, accuracy: 1)
        XCTAssertTrue(modal.window.parent === parent)

        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        now += 2
        interface.present(try item(runtime, .page), context: .page(nil))
        let page = try XCTUnwrap(pushed)
        XCTAssertNil(page.view.chrome, "a page shows the host's navigation bar instead of its own chrome row")
        page.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.view.content.frame, page.view.bounds)
        let badge = try XCTUnwrap(page.badge)
        badge.updateNow()
        XCTAssertEqual(badge.element(id: "badge-text")?.style.text, "Example")
        XCTAssertNotNil(badge.element(id: "badge-icon"))
        XCTAssertFalse(badge.isDescendant(of: page.view), "the badge is app-drawn outside the plugin's clipped view")
        var details: String?
        interface.showDetails = { details = $0 }
        let pill = try XCTUnwrap(badge.element(id: "badge"))
        badge.runtime.perform(action: try XCTUnwrap(pill.style.onTap), on: pill, directInput: true)
        XCTAssertEqual(details, pluginID, "tapping the badge opens the plugin's details")
    }

    func testRevocationDisableAndRemovalCloseOpenSurfaces() throws {
        _ = NSApplication.shared
        let (registry, runtime) = try harness(grants: ["ui.page"])
        let interface = try interface(runtime, window: window())
        defer { interface.dismiss() }
        var pushed: LoomPluginPage?
        var dismissed = 0
        interface.pushPage = { page in
            pushed = page
            page.onDismiss = { dismissed += 1 }
            return true
        }
        interface.present(try item(runtime, .modal), context: .modal(nil))
        XCTAssertNil(interface.modal)

        try runtime.grantFromSettings("ui.modal", record: try XCTUnwrap(registry.record(pluginID)))
        interface.present(try item(runtime, .modal), context: .modal(nil))
        let modalWindow = try XCTUnwrap(interface.modal?.window)
        try registry.revoke("ui.modal", plugin: pluginID)
        XCTAssertNil(interface.modal)
        XCTAssertFalse(modalWindow.isVisible)

        now += 2
        interface.present(try item(runtime, .page), context: .page(nil))
        XCTAssertNotNil(pushed)
        XCTAssertEqual(interface.pages.count, 1)
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(interface.pages.isEmpty)
        XCTAssertEqual(dismissed, 1)

        try registry.setEnabled(true, plugin: pluginID)
        now += 2
        interface.present(try item(runtime, .page), context: .page(nil))
        XCTAssertEqual(interface.pages.count, 1)
        try registry.remove(pluginID)
        XCTAssertTrue(interface.pages.isEmpty)
        XCTAssertEqual(dismissed, 2)
    }

    func testClosingReleasesSessionAndView() throws {
        _ = NSApplication.shared
        let (_, runtime) = try harness()
        let interface = try interface(runtime, window: window())
        defer { interface.dismiss() }
        weak var session: LoomPluginSession?
        weak var content: LoomView?
        weak var surfaceWindow: NSWindow?
        autoreleasepool {
            interface.present(try! item(runtime, .modal), context: .modal(nil))
            session = runtime.sessions(plugin: pluginID).first
            content = interface.modal?.surface.pluginView
            surfaceWindow = interface.modal?.window
            XCTAssertNotNil(session)
            interface.modal?.window.onEscape?()
        }
        pump(0.2)
        XCTAssertNil(interface.modal)
        XCTAssertNil(session)
        XCTAssertNil(content)
        XCTAssertFalse(surfaceWindow?.isVisible ?? false)

        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        now += 2
        weak var pageSession: LoomPluginSession?
        autoreleasepool {
            interface.present(try! item(runtime, .page), context: .page(nil))
            pageSession = runtime.sessions(plugin: pluginID).first
            pushed?.close()
            pushed = nil
        }
        pump(0.2)
        XCTAssertTrue(interface.pages.isEmpty)
        XCTAssertNil(pageSession)
    }

    func testQuickNotesSampleOpensPageAndPreviewFromButtons() throws {
        _ = NSApplication.shared
        let folder = try XCTUnwrap(LoomPluginGallery.pluginsDirectory()).appendingPathComponent("quick-notes", isDirectory: true)
        let package = try LoomPluginPackage(folder: folder)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: package.manifest.requestedGrants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let interface = try interface(runtime, window: window())
        defer { interface.dismiss() }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        let peer = LoomPluginPeer(namespace: 0, id: 42)
        let panel = try runtime.open(try item(runtime, .sidePanel), context: .sidePanel(peer))
        defer { panel.cancel() }
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 400)))
        view.publish("draft", .string("Buy milk"))
        for id in ["open-preview", "open-page"] {
            let button = try XCTUnwrap(view.element(id: id))
            view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        }
        pump()
        let modal = try XCTUnwrap(interface.modal)
        XCTAssertEqual(modal.surface.badgeText, "Plugin · Quick Notes")
        XCTAssertEqual(modal.surface.pluginView.element(id: "preview")?.style.text, "Buy milk")
        XCTAssertEqual(pushed?.title, "All Notes")
        pushed?.badge?.updateNow()
        XCTAssertEqual(pushed?.badge?.element(id: "badge-text")?.style.text, "Quick Notes")
    }
}
