import AppKit
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginHeaderTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.header"
    private var now: TimeInterval = 100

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

    private let headerSource = """
    import plugin
    state context = [:]
    state taps = 0
    VStack(spacing: 0, alignment: .leading) {
        Button("Run") { taps += 1 }.frame(width: 60, height: 28).padding(leading: 20, top: 12).id("header-button")
        Spacer()
    }.background("#202020").fillWidth().fillHeight()
    """

    private func files(entries: [JSON]? = nil, document: String? = nil) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Header Test", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "ui.page", "required": true, "reason": "Needed for the test"],
                            ["id": "ui.modal", "required": true, "reason": "Needed for the test"]],
            "extensions": entries ?? [
                ["id": "page", "point": "page", "document": "main", "title": "Own Header", "header": "plugin"],
                ["id": "plain", "point": "page", "document": "main", "title": "App Header"],
                ["id": "tab", "point": "tab", "document": "main", "title": "Tab", "header": "plugin"],
                ["id": "modal", "point": "modal", "document": "main", "title": "Window", "header": "plugin"],
                ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel", "header": "plugin"],
                ["id": "plainpanel", "point": "floatingPanel", "document": "main", "title": "Plain Panel"],
                ["id": "settings", "point": "settings", "document": "main", "title": "Settings", "header": "plugin"]
            ]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data((document ?? source).utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-header-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func setUpRuntime(document: String? = nil) throws -> (LoomPluginRuntime, LoomPluginRegistry) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(document: document))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: ["ui.page", "ui.modal"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.uptime = { [unowned self] in self.now }
        return (runtime, registry)
    }

    private func window(_ style: NSWindow.StyleMask = [.titled]) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        return window
    }

    private func interface(_ runtime: LoomPluginRuntime, _ window: NSWindow) throws -> LoomPluginInterface {
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .dark }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        return interface
    }

    private func page(_ entry: String, window: NSWindow) throws -> (LoomPluginPage, LoomPluginInterface, LoomPluginRuntime) {
        let (runtime, _) = try setUpRuntime()
        let interface = try interface(runtime, window)
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        let item = try XCTUnwrap(runtime.contributions(.page).first { $0.entryID == entry })
        interface.present(item, context: .page(nil))
        let page = try XCTUnwrap(pushed)
        page.view.frame = try XCTUnwrap(window.contentView).bounds
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        page.view.pluginView.updateNow()
        return (page, interface, runtime)
    }

    private func insets(_ view: LoomView) -> [String: Double] {
        guard case let .record(fields)? = view.runtime.value(of: "insets") else { return [:] }
        var out: [String: Double] = [:]
        for key in ["top", "leading", "trailing"] { out[key] = fields[key]?.asDouble }
        return out
    }

    func testDefaultPageIsUnchanged() throws {
        let (page, _, _) = try page("plain", window: window())
        XCTAssertFalse(page.ownsHeader)
        XCTAssertNil(page.view.floatingChrome)
        XCTAssertNotNil(page.badge, "the app header keeps its badge")
        XCTAssertEqual(insets(page.view.pluginView), ["top": 0, "leading": 0, "trailing": 0])
    }

    func testPluginHeaderPageKeepsBackAndBadgeOnTopAndClickable() throws {
        let (page, interface, runtime) = try page("page", window: window())
        XCTAssertTrue(page.ownsHeader)
        XCTAssertNil(page.badge, "no app header, so no header badge")
        let chrome = try XCTUnwrap(page.view.floatingChrome)
        let back = try XCTUnwrap(chrome.back)
        let order = page.view.subviews
        let hostIndex = try XCTUnwrap(order.firstIndex(of: chrome.host))
        XCTAssertGreaterThan(hostIndex, try XCTUnwrap(order.firstIndex(of: page.view.content)))
        XCTAssertGreaterThan(hostIndex, try XCTUnwrap(order.firstIndex(of: page.view.composerHost)))
        XCTAssertEqual(page.view.pluginView.frame, page.view.bounds, "the plugin gets the whole height")

        for control in [back, chrome.badge] {
            let center = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: page.view)
            let hit = try XCTUnwrap(page.view.hitTest(center))
            XCTAssertTrue(hit === control || hit.isDescendant(of: control), "a full-bleed plugin view never takes the host's clicks")
        }
        let away = NSPoint(x: page.view.bounds.midX, y: page.view.bounds.midY)
        let hitAway = try XCTUnwrap(page.view.hitTest(away))
        XCTAssertTrue(hitAway === page.view.pluginView || hitAway.isDescendant(of: page.view.pluginView), "elsewhere clicks reach the plugin")

        var backs = 0
        page.onBack = { backs += 1 }
        back.updateNow()
        let backButton = try XCTUnwrap(back.element(id: "button"))
        back.runtime.perform(action: try XCTUnwrap(backButton.style.onTap), on: backButton, directInput: true)
        XCTAssertEqual(backs, 1)
        var details: String?
        interface.showDetails = { details = $0 }
        chrome.badge.updateNow()
        let pill = try XCTUnwrap(chrome.badge.element(id: "badge"))
        chrome.badge.runtime.perform(action: try XCTUnwrap(pill.style.onTap), on: pill, directInput: true)
        XCTAssertEqual(details, pluginID)
        XCTAssertEqual(page.view.pluginView.runtime.value(of: "taps")?.asInt, 0)
        XCTAssertEqual(runtime.composerFrames(in: page.view.window!).count, 2, "plugin overlays are masked out of the Back button and the badge")
    }

    func testInsetsFollowTheControlsAndTheBadgeCollapses() throws {
        let window = window()
        let (page, _, _) = try page("page", window: window)
        let chrome = try XCTUnwrap(page.view.floatingChrome)
        let wide = insets(page.view.pluginView)
        XCTAssertEqual(wide["top"], Double(LoomPluginFloatingChrome.band))
        XCTAssertEqual(wide["leading"], Double(LoomPluginFloatingChrome.margin + LoomPluginFloatingChrome.control + LoomPluginFloatingChrome.gap))
        XCTAssertEqual(wide["trailing"] ?? 0, Double(LoomPluginFloatingChrome.margin + chrome.badge.frame.width + LoomPluginFloatingChrome.gap), accuracy: 0.5)
        XCTAssertFalse(chrome.insets.collapsed)
        XCTAssertGreaterThan(chrome.badge.frame.width, LoomPluginFloatingChrome.control)
        chrome.badge.updateNow()
        XCTAssertNotNil(chrome.badge.element(id: "badge-text"))

        window.setContentSize(NSSize(width: 360, height: 500))
        page.view.frame = NSRect(x: 0, y: 0, width: 360, height: 500)
        page.view.layoutSubtreeIfNeeded()
        page.view.pluginView.updateNow()
        XCTAssertTrue(chrome.insets.collapsed, "a narrow window collapses the badge to its icon")
        XCTAssertEqual(chrome.badge.frame.width, LoomPluginFloatingChrome.control)
        chrome.badge.updateNow()
        XCTAssertNil(chrome.badge.element(id: "badge-text"))
        XCTAssertNotNil(chrome.badge.element(id: "badge-icon"), "the badge never disappears")
        XCTAssertEqual(insets(page.view.pluginView)["trailing"], Double(LoomPluginFloatingChrome.margin + LoomPluginFloatingChrome.control + LoomPluginFloatingChrome.gap))
    }

    func testTrafficLightsPushTheBackButton() throws {
        let window = window([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        window.titlebarAppearsTransparent = true
        let (page, _, _) = try page("page", window: window)
        let back = try XCTUnwrap(page.view.floatingChrome?.back)
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let zoomFrame = try XCTUnwrap(zoom.superview).convert(zoom.frame, to: nil)
        let backFrame = back.convert(back.bounds, to: nil)
        XCTAssertGreaterThan(backFrame.minX, zoomFrame.maxX, "Back sits after the traffic lights")
        XCTAssertGreaterThanOrEqual(insets(page.view.pluginView)["leading"] ?? 0, Double(backFrame.maxX - page.view.convert(page.view.bounds, to: nil).minX))
    }

    func testTabOwnsHeaderWithTheBadgeOnly() throws {
        let (runtime, _) = try setUpRuntime()
        let window = window()
        let interface = try interface(runtime, window)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.tab).first)
        let page = try XCTUnwrap(interface.makeTabPage(item, size: CGSize(width: 700, height: 500), leadingInset: 0))
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        page.view.pluginView.updateNow()
        XCTAssertNil(page.view.chrome, "no title row")
        let chrome = try XCTUnwrap(page.view.floatingChrome)
        XCTAssertNil(chrome.back)
        XCTAssertEqual(insets(page.view.pluginView)["leading"], 0)
        XCTAssertEqual(insets(page.view.pluginView)["top"], Double(LoomPluginFloatingChrome.band))
    }

    func testModalOwnsHeaderWithFloatingClose() throws {
        let (runtime, _) = try setUpRuntime()
        let window = window()
        let interface = try interface(runtime, window)
        interface.present(try XCTUnwrap(runtime.contributions(.modal).first), context: .modal(nil))
        let modal = try XCTUnwrap(interface.modal)
        XCTAssertNil(modal.surface.chrome, "no title row")
        let chrome = try XCTUnwrap(modal.surface.floatingChrome)
        XCTAssertNotNil(chrome.buttons["close"])
        XCTAssertNil(chrome.back)
        modal.surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(modal.surface.pluginView.frame, modal.surface.bounds)
        let session = try XCTUnwrap(runtime.sessions(plugin: pluginID).first)
        XCTAssertEqual(session.chromeInsets.top, LoomPluginFloatingChrome.band)
        XCTAssertEqual(session.chromeInsets.leading, LoomPluginFloatingChrome.margin + LoomPluginFloatingChrome.control + LoomPluginFloatingChrome.gap)
        let close = try XCTUnwrap(chrome.buttons["close"])
        close.updateNow()
        let button = try XCTUnwrap(close.element(id: "button"))
        close.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        XCTAssertNil(interface.modal, "Close is Telegram's and closes the window")
    }

    func testPanelsOwnHeaderWithFloatingPanelControls() throws {
        let (runtime, _) = try setUpRuntime()
        let window = window()
        let interface = try interface(runtime, window)
        for (entry, point) in [("panel", LoomPluginPoint.floatingPanel), ("settings", .settings)] {
            let item = try XCTUnwrap(runtime.contributions(point).first { $0.entryID == entry })
            let session = try runtime.open(item, context: point == .settings ? .settings : .floatingPanel(nil))
            _ = try interface.panels.open(item, session: session)
            let chrome = try XCTUnwrap(session.hostChrome, entry)
            XCTAssertEqual(Set(chrome.buttons.keys), ["pin", "collapse", "dock"], entry)
            chrome.host.superview?.layoutSubtreeIfNeeded()
            XCTAssertEqual(session.chromeInsets.top, LoomPluginFloatingChrome.band, entry)
            XCTAssertGreaterThan(session.chromeInsets.trailing, 3 * LoomPluginFloatingChrome.control, entry)
            let body = try XCTUnwrap(chrome.host.superview)
            XCTAssertTrue(body.subviews.last === chrome.host, "the controls sit above the plugin's view")
            XCTAssertEqual(session.liveView?.frame, body.bounds, "the plugin gets the whole panel")
            for control in chrome.buttons.values {
                let center = control.convert(NSPoint(x: 16, y: 16), to: body)
                let hit = try XCTUnwrap(body.hitTest(center))
                XCTAssertTrue(hit === control || hit.isDescendant(of: control), entry)
            }
            interface.panels.closeAll()
            now += 2
        }
        let plain = try XCTUnwrap(runtime.contributions(.floatingPanel).first { $0.entryID == "plainpanel" })
        let session = try runtime.open(plain, context: .floatingPanel(nil))
        _ = try interface.panels.open(plain, session: session)
        XCTAssertNil(session.hostChrome, "panels keep Telegram's title row by default")
        XCTAssertEqual(session.chromeInsets, .none)
        interface.panels.closeAll()
    }

    private func panelHit(_ body: NSView, _ point: NSPoint, in host: NSView) -> NSView? {
        body.superview.map { body.hitTest(host.convert(point, to: $0)) } ?? nil
    }

    func testFullHeightPanelBandDragsTheWindowAroundTheControls() throws {
        for document in [headerSource, source] {
            let (runtime, _) = try setUpRuntime(document: document)
            let interface = try interface(runtime, window())
            let item = try XCTUnwrap(runtime.contributions(.floatingPanel).first { $0.entryID == "panel" })
            let session = try runtime.open(item, context: .floatingPanel(nil))
            _ = try interface.panels.open(item, session: session)
            let chrome = try XCTUnwrap(session.hostChrome)
            let body = try XCTUnwrap(chrome.host.superview)
            body.layoutSubtreeIfNeeded()
            let plugin = try XCTUnwrap(session.liveView)
            plugin.updateNow()
            let grip = try XCTUnwrap(chrome.host.subviews.first as? PluginPanelGrip, "the band's drag area sits under the controls")
            XCTAssertNotNil(grip.onDrag)
            XCTAssertEqual(grip.frame, NSRect(x: 0, y: 0, width: body.bounds.width, height: LoomPluginFloatingChrome.band))
            let handle = try XCTUnwrap(grip.handle, "Telegram draws a grab handle")
            XCTAssertEqual(handle.frame.midX, grip.bounds.midX, accuracy: 0.5)
            XCTAssertLessThan(handle.frame.maxY, PluginPanelGrip.strip)

            XCTAssertTrue(panelHit(body, NSPoint(x: 200, y: 4), in: chrome.host) === grip, "the top strip always drags")
            for control in chrome.buttons.values {
                let center = control.convert(NSPoint(x: 16, y: 16), to: chrome.host)
                let hit = try XCTUnwrap(panelHit(body, center, in: chrome.host))
                XCTAssertTrue(hit === control || hit.isDescendant(of: control), "the controls keep their clicks")
            }
            let controlsStart = try XCTUnwrap(chrome.host.subviews.filter { $0 !== grip && !$0.isHidden }.map(\.frame.minX).min())
            XCTAssertGreaterThan(controlsStart, 120)
            let empty = panelHit(body, NSPoint(x: (90 + controlsStart) / 2, y: 30), in: chrome.host)
            let below = panelHit(body, NSPoint(x: 200, y: LoomPluginFloatingChrome.band + 20), in: chrome.host)
            XCTAssertTrue(below === plugin || below?.isDescendant(of: plugin) == true, "under the band the plugin gets every click")
            if document == headerSource {
                XCTAssertTrue(empty === grip, "the band drags where there's no control")
                let button = try XCTUnwrap(plugin.element(id: "header-button"))
                let frame = plugin.absoluteFrame(button)
                let onButton = plugin.convert(NSPoint(x: frame.midX, y: frame.midY), to: chrome.host)
                XCTAssertLessThan(onButton.y, LoomPluginFloatingChrome.band)
                let hit = panelHit(body, onButton, in: chrome.host)
                XCTAssertTrue(hit === plugin || hit?.isDescendant(of: plugin) == true, "the plugin's own header buttons stay clickable")
            } else {
                XCTAssertTrue(empty === plugin || empty?.isDescendant(of: plugin) == true, "a tappable plugin area under the band keeps its clicks")
            }
            interface.panels.closeAll()
            now += 2
        }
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
