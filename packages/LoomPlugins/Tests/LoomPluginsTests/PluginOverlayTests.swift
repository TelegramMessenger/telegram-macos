import AppKit
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginOverlayTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.overlay"

    private static let snow = """
    state context = [:]
    ZStack {
        Particles(birthRate: 6, lifetime: 12, velocity: 40, direction: 90, color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line")
            .fillWidth().fillHeight().id("flakes")
        Rectangle().fillWidth().fillHeight().shader("shimmer", animated: true).opacity(0.2)
    }.fillWidth().fillHeight()
    """

    private static let button = """
    state context = [:]
    state taps = 0
    ZStack(alignment: .topLeading) {
        Particles(birthRate: 4, lifetime: 6, color: "#ffffff").fillWidth().fillHeight()
        Button("") { taps += 1 }.frame(width: 40, height: 40).id("small")
    }.fillWidth().fillHeight()
    """

    private static let wide = """
    state context = [:]
    Button("Everything") { }.fillWidth().fillHeight().id("wide")
    """

    private func files(_ source: String, entries: [JSON]? = nil, grants: [String] = ["ui.overlay"], version: String = "1.0.0") throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Overlay", "version": version, "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": true, "reason": "Needed for the test"] },
            "extensions": entries ?? [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:audio.profileplayer"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func overlaySource(_ particles: String) -> String {
        "state context = [:]\nZStack {\n\(particles)\n}.fillWidth().fillHeight()"
    }

    private func refusal(_ source: String) -> String? {
        do {
            _ = try LoomPluginPackage(files: files(source))
            return nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return message
        }
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-overlays-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func harness(_ source: String = PluginOverlayTests.snow, entries: [JSON]? = nil, grants: [String] = ["ui.overlay"]) throws -> (LoomPluginRegistry, LoomPluginRuntime, LoomPluginOverlays) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(source, entries: entries, grants: grants))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
        overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        addTeardownBlock { overlays.detachAll() }
        return (registry, runtime, overlays)
    }

    private func screen() -> (NSWindow, NSView, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        window.contentView = root
        let container = NSView(frame: root.bounds)
        root.addSubview(container)
        let below = NSView(frame: container.bounds)
        container.addSubview(below)
        return (window, container, below)
    }

    func testManifestNeedsATargetAndTheOverlayPermission() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(Self.snow)))
        for target in ["window", "leftColumn", "rightColumn", "chat", "chatList", "profile", "screen:audio.profileplayer", "screen:settings.privacy"] {
            XCTAssertNotNil(LoomPluginOverlayTarget(target), target)
            XCTAssertEqual(LoomPluginOverlayTarget(target)?.description, target)
        }
        for target in ["", "screen:", "screen:Audio", "screen:audio.", "screen:a b", "chats", "screen:../x"] {
            XCTAssertNil(LoomPluginOverlayTarget(target), target)
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: [["id": "snow", "point": "overlay", "document": "main", "title": "Snow"]])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:"]])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, grants: [])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files("state context = [:]\nText(\"a\")", entries: [
            ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel", "target": "window"]
        ], grants: [])))
        XCTAssertFalse(LoomPluginPoint.overlay.background)
        XCTAssertFalse(LoomPluginPoint.overlay.requiresGesture)
        XCTAssertEqual(LoomPluginPoint.overlay.surfacePermission, "ui.overlay")
    }

    func testOverlayAllowsParticlesAndBuiltInShadersThatOtherPointsRefuse() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(Self.snow)))
        let panel: [JSON] = [["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"]]
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: panel, grants: []))) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("unsupported views in add-ons"), "\(error)")
        }
        let shared: [JSON] = [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "window"],
                              ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"]]
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: shared)), "a document shared with a panel keeps the panel profile")
        let shaderOnly = "state context = [:]\nRectangle().fillWidth().fillHeight().shader(\"glow\", \"#ffffff\", animated: true)"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(shaderOnly, entries: panel, grants: [])))
        XCTAssertNil(refusal(shaderOnly))
        XCTAssertTrue(refusal("state context = [:]\nstate typed = \"\"\nTextField(\"Type\", text: $typed)")?.contains("unsupported views in screen overlays") == true, "overlays have no text input")
        XCTAssertNotNil(refusal("state context = [:]\nZStack { Text(\"a\") }.physics()"))
        XCTAssertTrue(LoomPluginRuntime.allowedViews.contains("Scene3D"))
        XCTAssertTrue(LoomPluginRuntime.allowedViews.contains("Particles"), "pages and panels get one-shot particles")
    }

    func testParticleCaps() throws {
        XCTAssertNil(refusal(overlaySource("Particles(birthRate: 60, lifetime: 8, image: \"sparkle\", size: 48).id(\"a\")")))
        XCTAssertTrue(refusal(overlaySource("Particles(birthRate: 61, lifetime: 2)"))?.contains("birthRate must be a number of at most 60") == true)
        XCTAssertNotNil(refusal(overlaySource("Particles(birthRate: 10, lifetime: 13)")), "lifetime cap")
        XCTAssertNotNil(refusal(overlaySource("Particles(birthRate: 10, size: 49)")), "size cap")
        XCTAssertNotNil(refusal(overlaySource("Particles(birthRate: 10, image: \"AppIcon\")")), "only listed symbols")
        XCTAssertNotNil(refusal(overlaySource("Particles(engine: \"spritekit\", birthRate: 10)")), "no SpriteKit")
        XCTAssertNotNil(refusal(overlaySource("Particles(\"fire.sks\")")), "no particle files")
        XCTAssertNotNil(refusal(overlaySource("Particles(birthRate: 10, style: \"spoiler\")")), "no spoiler dust")
        let five = (0..<5).map { _ in "Particles(birthRate: 1, lifetime: 1)" }.joined(separator: "\n")
        XCTAssertTrue(refusal(overlaySource(five))?.contains("at most 4 particle emitters") == true, "emitter count cap")
        let crowd = (0..<2).map { _ in "Particles(birthRate: 60, lifetime: 12, lifetimeRange: 4)" }.joined(separator: "\n")
        XCTAssertTrue(refusal(overlaySource(crowd))?.contains("the limit is 500") == true, "live particle cap")
        let cells = "Particles(lifetime: 10, cells: [[\"birthRate\": 20], [\"birthRate\": 20, \"image\": \"star.fill\"]])"
        XCTAssertNil(refusal(overlaySource(cells)))
        let tooManyCells = "Particles(lifetime: 2, cells: [[\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1]])"
        XCTAssertNotNil(refusal(overlaySource(tooManyCells)), "cell count cap")
        let crowdedCells = "Particles(lifetime: 12, cells: [[\"birthRate\": 30], [\"birthRate\": 30]])"
        XCTAssertNotNil(refusal(overlaySource(crowdedCells)), "cells count toward the live cap")
        XCTAssertNotNil(refusal("state context = [:]\nstate rate = 10\nParticles(birthRate: rate)"), "options are literals")
        XCTAssertNotNil(refusal("state context = [:]\nVStack { for i in [1, 2] key i { Particles(birthRate: 1) } }"), "no emitters in loops")
        XCTAssertNil(refusal("state context = [:]\nstate on = true\nZStack { if on { Particles(birthRate: 10) } }"))
        let shaders = (0..<3).map { _ in "Rectangle().frame(width: 10, height: 10).shader(\"shimmer\")" }.joined(separator: "\n")
        XCTAssertNotNil(refusal(overlaySource(shaders)), "shader count cap")
    }

    func testOverlayPassesInputThroughExceptSmallButtons() throws {
        let (_, _, overlays) = try harness(Self.button)
        let (_, container, below) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertTrue(container.subviews.last === overlay)
        XCTAssertEqual(overlay.frame, container.bounds)
        XCTAssertFalse(overlay.isAccessibilityElement())
        XCTAssertEqual(overlay.accessibilityChildren()?.count, 0)
        XCTAssertFalse(overlay.acceptsFirstResponder)
        let plugin = try XCTUnwrap(overlay.pluginViews.first)
        XCTAssertFalse(plugin.acceptsFocus)

        for point in [NSPoint(x: 200, y: 300), NSPoint(x: 390, y: 10), NSPoint(x: 5, y: 300)] {
            XCTAssertTrue(container.hitTest(point) === below, "\(point)")
        }
        let element = try XCTUnwrap(plugin.element(id: "small"))
        let frame = plugin.convert(plugin.renderedFrame(element), to: container)
        let hit = container.hitTest(NSPoint(x: frame.midX, y: frame.midY))
        XCTAssertNotNil(hit)
        XCTAssertTrue(hit?.isDescendant(of: overlay) == true, "a small button stays clickable")
    }

    func testLargeInteractiveElementsStillPassThrough() throws {
        let (_, _, overlays) = try harness(Self.wide)
        let (_, container, below) = screen()
        _ = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertTrue(container.hitTest(NSPoint(x: 200, y: 300)) === below)
    }

    func testAttachAndDetachFollowTheTargetScreen() throws {
        let (registry, runtime, overlays) = try harness()
        let (_, container, _) = screen()
        XCTAssertNil(overlays.attach(.screen("settings.privacy"), to: container), "no overlay targets this screen")
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)

        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertEqual(runtime.sessions(plugin: pluginID).count, 1)
        XCTAssertEqual(runtime.sessions(plugin: pluginID).first?.context.point, .overlay)
        XCTAssertTrue(overlays.attach(.screen("audio.profileplayer"), to: container) === overlay, "reappearing reuses the overlay")
        XCTAssertEqual(runtime.sessions(plugin: pluginID).count, 1)

        container.setFrameSize(NSSize(width: 320, height: 500))
        XCTAssertEqual(overlay.frame.size, NSSize(width: 320, height: 500))

        overlays.detach(from: container)
        XCTAssertNil(overlay.superview)
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)

        _ = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertNil(overlays.overlay(in: container)?.superview)
        try registry.setEnabled(true, plugin: pluginID)
        overlays.refresh()
        XCTAssertNotNil(overlays.overlay(in: container)?.superview, "a refresh brings the overlay back while the screen is open")

        try registry.revoke("ui.overlay", plugin: pluginID)
        overlays.refresh()
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertNil(overlays.overlay(in: container)?.superview)
    }

    func testClosedScreenReleasesItsOverlay() throws {
        let (_, runtime, overlays) = try harness()
        weak var released: NSView?
        autoreleasepool {
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
            released = container
            XCTAssertNotNil(overlays.attach(.screen("audio.profileplayer"), to: container))
        }
        XCTAssertNil(released)
        overlays.refresh()
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertTrue(overlays.attachedTargets.isEmpty)
    }

    func testReduceMotionHidesAndHiddenWindowPauses() throws {
        let (_, _, overlays) = try harness()
        var reduced = false
        var visible = true
        overlays.configure = { view in
            view.reducesMotion = { reduced }
            view.windowVisible = { _ in visible }
        }
        let (window, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertTrue(overlay.window === window)
        XCTAssertFalse(overlay.paused)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertEqual(overlay.layer?.speed, 1)

        visible = false
        overlay.updateActivity()
        XCTAssertTrue(overlay.paused)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertEqual(overlay.layer?.speed, 0)

        visible = true
        overlay.updateActivity()
        XCTAssertFalse(overlay.paused)
        XCTAssertEqual(overlay.layer?.speed, 1)

        reduced = true
        overlay.updateActivity()
        XCTAssertTrue(overlay.paused)
        XCTAssertTrue(overlay.isHidden)
        XCTAssertNil(overlay.hitTest(NSPoint(x: 10, y: 10)))
    }

    func testContextCarriesTheTargetAndGatesScreenData() throws {
        let payload = try XCTUnwrap(LoomPluginOverlays.sanitized(.record([
            "title": .string(String(repeating: "й", count: 400)), "artist": .string("Lena"), "playing": .bool(true),
            "progress": .double(0.5), "nested": .record(["a": .int(1)]), "list": .list([.int(1)])
        ])))
        guard case let .record(fields) = payload else { return XCTFail() }
        XCTAssertNil(fields["nested"])
        XCTAssertNil(fields["list"])
        XCTAssertLessThanOrEqual(fields["title"]?.asString?.utf8.count ?? 0, LoomPluginLimits.overlayPayloadTextBytes)
        XCTAssertEqual(fields["artist"], .string("Lena"))

        let context = LoomPluginContext.overlay(.screen("audio.profileplayer"), payload: payload)
        XCTAssertEqual(context.point, .overlay)
        guard case let .record(hidden) = context.value({ _ in false }) else { return XCTFail() }
        XCTAssertEqual(hidden["target"], .string("screen:audio.profileplayer"))
        XCTAssertEqual(hidden["screen"], .string("audio.profileplayer"))
        XCTAssertNil(hidden["payload"], "screen data needs messages.read")
        guard case let .record(shown) = context.value({ $0 == "messages.read" }) else { return XCTFail() }
        XCTAssertEqual(shown["payload"], payload)

        let peer = LoomPluginPeer(namespace: 2, id: 42)
        guard case let .record(chat) = LoomPluginContext.overlay(.chat, peer: peer).value({ $0 == "chats.read" }) else { return XCTFail() }
        XCTAssertEqual(chat["peerId"], .string(peer.id))
        XCTAssertNil(chat["screen"])
    }

    func testPayloadUpdatesReinvokeTheOverlay() throws {
        let source = """
        state context = [:]
        Text(context.payload?.title ?? "none").id("title")
        """
        let (_, _, overlays) = try harness(source, grants: ["ui.overlay", "messages.read"])
        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), payload: .record(["title": .string("Winter")]), to: container))
        let plugin = try XCTUnwrap(overlay.pluginViews.first)
        XCTAssertEqual(plugin.element(id: "title")?.style.text, "Winter")
        overlays.update(payload: .record(["title": .string("Spring")]), for: container)
        XCTAssertEqual(plugin.element(id: "title")?.style.text, "Spring")
        XCTAssertTrue(overlay.pluginViews.first === plugin, "a payload change keeps the same view")
    }

    func testOverlayIsTransparentOutsideWhatItDraws() throws {
        let source = """
        state context = [:]
        ZStack(alignment: .topLeading) {
            Rectangle().frame(width: 20, height: 20).background("#ff0000").id("mark")
        }.fillWidth().fillHeight().background(.background).id("root")
        """
        let (_, _, overlays) = try harness(source)
        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        let plugin = try XCTUnwrap(overlay.pluginViews.first)
        plugin.updateNow()
        XCTAssertEqual(plugin.backgroundToken, "clear")
        let width = Int(overlay.bounds.width), height = Int(overlay.bounds.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertNil(overlay.layer?.backgroundColor)
        try XCTUnwrap(plugin.layer).render(in: context)
        let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: width * height * 4)
        var painted = 0
        var red = 0
        for index in 0..<(width * height) {
            let alpha = pixels[index * 4 + 3]
            guard alpha > 0 else { continue }
            painted += 1
            if pixels[index * 4] > 200, pixels[index * 4 + 1] < 60, alpha > 200 { red += 1 }
        }
        XCTAssertGreaterThan(red, 300, "the drawn mark renders")
        XCTAssertLessThan(painted, 20 * 20 + 200, "everything outside the drawn mark stays transparent")
    }

    func testOverlayAttachesReloadsAndDetachesLiveWhileTheScreenIsOpen() throws {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let (window, container, _) = screen()
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        defer { interface.overlays.detachAll() }
        interface.overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        interface.overlays.visibleTargets = { [LoomPluginOverlayPlacement(target: .screen("audio.profileplayer"), container: container)] }
        interface.refreshOverlays()
        XCTAssertNil(interface.overlays.overlay(in: container)?.superview)

        let first = "state context = [:]\nText(\"one\").id(\"label\")"
        try registry.install(registry.prepare(LoomPluginPackage(files: files(first))), consent: ["ui.overlay"])
        let overlay = try XCTUnwrap(interface.overlays.overlay(in: container))
        XCTAssertTrue(overlay.superview === container, "installing attaches over the open screen at once")
        XCTAssertEqual(overlay.pluginViews.first?.element(id: "label")?.style.text, "one")

        let second = "state context = [:]\nText(\"two\").id(\"label\")"
        try registry.install(registry.prepare(LoomPluginPackage(files: files(second, version: "1.0.1"))), consent: ["ui.overlay"])
        XCTAssertTrue(interface.overlays.overlay(in: container) === overlay, "an update reloads inside the same overlay")
        XCTAssertTrue(overlay.superview === container)
        XCTAssertEqual(overlay.pluginViews.count, 1)
        XCTAssertEqual(overlay.pluginViews.first?.element(id: "label")?.style.text, "two")
        XCTAssertEqual(runtime.sessions(plugin: pluginID).count, 1)

        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertNil(overlay.superview, "disabling detaches at once")
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        try registry.setEnabled(true, plugin: pluginID)
        XCTAssertTrue(overlay.superview === container, "enabling attaches again")
        try registry.revoke("ui.overlay", plugin: pluginID)
        XCTAssertNil(overlay.superview, "revoking the permission detaches")
        try runtime.grantFromSettings("ui.overlay", record: try XCTUnwrap(registry.record(pluginID)))
        try registry.setEnabled(true, plugin: pluginID)
        XCTAssertTrue(overlay.superview === container, "granting it again and switching it on attaches")
        try registry.remove(pluginID)
        XCTAssertNil(overlay.superview, "removing detaches")
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
    }

    func testChatOverlayInstalledWhileTheChatIsOpenAttachesWithoutNavigatingAgain() throws {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let (window, container, _) = screen()
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        defer { interface.overlays.detachAll() }
        interface.overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        interface.overlays.showContext(.chat, peer: LoomPluginPeer(namespace: 0, id: 42), in: container)
        XCTAssertNil(interface.overlays.overlay(in: container)?.superview)

        let source = "state context = [:]\nText(\"chat\").id(\"label\")"
        let entries: [JSON] = [["id": "chat", "point": "overlay", "document": "main", "title": "Chat", "target": "chat"]]
        try registry.install(registry.prepare(LoomPluginPackage(files: files(source, entries: entries))), consent: ["ui.overlay"])
        let overlay = try XCTUnwrap(interface.overlays.overlay(in: container))
        XCTAssertTrue(overlay.superview === container, "installing attaches over the open chat at once")
        XCTAssertTrue(container.subviews.last === overlay)
        XCTAssertEqual(overlay.pluginViews.first?.element(id: "label")?.style.text, "chat")

        container.addSubview(NSView(frame: container.bounds))
        interface.refreshOverlays()
        XCTAssertTrue(container.subviews.last === overlay, "a refresh lifts the overlay above views the chat added later")

        interface.overlays.showContext(nil, peer: nil, in: nil)
        XCTAssertNil(overlay.superview, "leaving the chat detaches")
        try registry.setEnabled(false, plugin: pluginID)
        try registry.setEnabled(true, plugin: pluginID)
        XCTAssertNil(interface.overlays.overlay(in: container)?.superview, "a closed chat is not attached again")
    }

    func testRefreshDropsScreensThatLeftTheWindow() throws {
        let (_, runtime, overlays) = try harness()
        let (_, container, _) = screen()
        XCTAssertNotNil(overlays.attach(.screen("audio.profileplayer"), to: container))
        container.removeFromSuperview()
        overlays.refresh()
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertTrue(overlays.attachedTargets.isEmpty)
    }

    func testColumnOverlaysFollowTheColumnAndSurviveNavigation() throws {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        root.autoresizesSubviews = false
        window.contentView = root
        let left = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 700))
        let right = NSView(frame: NSRect(x: 320, y: 0, width: 680, height: 700))
        let rightContent = NSView(frame: right.bounds)
        root.addSubview(left)
        root.addSubview(right)
        right.addSubview(rightContent)
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        defer { interface.overlays.detachAll() }
        interface.overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        interface.overlays.visibleTargets = {
            [LoomPluginOverlayPlacement(target: .leftColumn, container: left), LoomPluginOverlayPlacement(target: .rightColumn, container: right)]
        }
        let entries: [JSON] = [
            ["id": "left", "point": "overlay", "document": "main", "title": "Left", "target": "leftColumn"],
            ["id": "right", "point": "overlay", "document": "main", "title": "Right", "target": "rightColumn"],
            ["id": "window", "point": "overlay", "document": "main", "title": "Window", "target": "window"]
        ]
        try registry.install(registry.prepare(LoomPluginPackage(files: files("state context = [:]\nText(context.target).id(\"label\")", entries: entries))), consent: ["ui.overlay"])
        let leftOverlay = try XCTUnwrap(interface.overlays.overlay(in: left))
        let rightOverlay = try XCTUnwrap(interface.overlays.overlay(in: right))
        let windowOverlay = try XCTUnwrap(interface.overlays.overlay(in: root))
        XCTAssertTrue(leftOverlay.superview === left && rightOverlay.superview === right && windowOverlay.superview === root)
        XCTAssertEqual(leftOverlay.pluginViews.first?.element(id: "label")?.style.text, "leftColumn")
        XCTAssertEqual(rightOverlay.pluginViews.first?.element(id: "label")?.style.text, "rightColumn")
        XCTAssertEqual(windowOverlay.frame, root.bounds, "the window overlay covers the whole content, title area included")

        let pushed = NSView(frame: rightContent.bounds)
        rightContent.addSubview(pushed)
        interface.refreshOverlays()
        XCTAssertTrue(interface.overlays.overlay(in: right) === rightOverlay, "navigation inside the column keeps the overlay")
        XCTAssertTrue(right.subviews.last === rightOverlay)
        XCTAssertEqual(runtime.sessions(plugin: pluginID).count, 3)

        right.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(rightOverlay.frame, right.bounds, "the overlay follows the column through resizes")
        left.frame = NSRect(x: 0, y: 0, width: 0, height: 700)
        XCTAssertEqual(leftOverlay.frame.width, 0)

        try registry.install(registry.prepare(LoomPluginPackage(files: files("state context = [:]\nText(\"v2 \\(context.target)\").id(\"label\")", entries: entries, version: "1.0.1"))), consent: ["ui.overlay"])
        XCTAssertTrue(interface.overlays.overlay(in: right) === rightOverlay)
        XCTAssertEqual(rightOverlay.pluginViews.first?.element(id: "label")?.style.text, "v2 rightColumn")
        try registry.remove(pluginID)
        XCTAssertNil(leftOverlay.superview)
        XCTAssertNil(rightOverlay.superview)
        XCTAssertNil(windowOverlay.superview)
    }

    private func signalPackage(handler: String, withOverlay: Bool = true) throws -> LoomPluginPackage {
        let overlay = """
        state context = [:]
        state runs = 0
        state last = ""
        on overlay(name, payload) {
            if name == "run" {
                runs += 1
                last = payload.peerId
            }
        }
        ZStack {
            Text("\\(runs) \\(last)").id("label")
            Text("✦").font(size: 32).keyframes(x: [-40, 600], y: [0, -20, 0], opacity: [1, 1, 0], times: [0, 0.9, 1], duration: 3, restart: runs).id("runner")
        }
        """
        var entries: [JSON] = [["id": "events", "point": "newMessage", "document": "handler", "title": "Events"]]
        if withOverlay { entries.append(["id": "runner", "point": "overlay", "document": "main", "title": "Runner", "target": "window"]) }
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Overlay", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom", "handler": "documents/handler.loom"],
            "permissions": (withOverlay ? ["ui.overlay", "messages.read"] : ["messages.read"]).map { ["id": $0, "required": true, "reason": "Needed for the test"] },
            "extensions": entries
        ]
        return try LoomPluginPackage(files: ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                                             "documents/main.loom": Data(overlay.utf8), "documents/handler.loom": Data(handler.utf8)])
    }

    func testBackgroundHandlerSignalsItsOverlay() throws {
        _ = NSApplication.shared
        let handler = """
        import plugin
        state context = [:]
        on invoke(input) {
            plugin.overlay("run", ["peerId": input.peerId])
            plugin.overlay("ignored")
        }
        Text("")
        """
        let package = try signalPackage(handler: handler)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: ["ui.overlay", "messages.read"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
        overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        defer { overlays.detachAll() }
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let message = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        let item = try XCTUnwrap(runtime.contributions(.newMessage(message)).first)

        XCTAssertFalse(runtime.hasOpenOverlay(plugin: pluginID))
        try runtime.open(item, context: .newMessage(message)).run {}
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))

        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.window, to: container))
        let label = { overlay.pluginViews.first?.element(id: "label")?.style.text }
        XCTAssertEqual(label(), "0 ", "a signal sent while no overlay was open is dropped")
        XCTAssertTrue(runtime.hasOpenOverlay(plugin: pluginID))

        try runtime.open(item, context: .newMessage(message)).run {}
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(label(), "1 \(peer.id)", "the newMessage handler reaches its overlay")

        for _ in 0..<5 { try runtime.open(item, context: .newMessage(message)).run {} }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(label(), "2 \(peer.id)", "signals are capped at \(LoomPluginLimits.overlaySignalsPerSecond) a second")
    }

    func testOverlaySignalNeedsAnOverlayEntryAndABoundedPayload() throws {
        let handler = "import plugin\nstate context = [:]\non invoke(input) { plugin.overlay(\"run\") }\nText(\"\")"
        XCTAssertThrowsError(try signalPackage(handler: handler, withOverlay: false)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Declare an overlay extension"), "\(error)")
        }
        XCTAssertNoThrow(try signalPackage(handler: handler))
    }

    private func mouse(_ view: NSView, _ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func center(_ id: String, _ plugin: LoomView, in container: NSView) throws -> NSPoint {
        let element = try XCTUnwrap(plugin.element(id: id), id)
        let frame = plugin.convert(plugin.renderedFrame(element), to: container)
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    func testInteractivePartsTakeTheMouseOnlyWhereTheyArePaintedAndSmall() throws {
        let source = """
        state context = [:]
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rectangle().frame(width: 120, height: 80).background("#ff8800").onTap { taps += 1 }.id("solid")
            Rectangle().frame(width: 120, height: 80).margin(top: 100).onTap { taps += 1 }.id("clear")
            Rectangle().frame(width: 120, height: 80).margin(top: 200).background("#ff8800").opacity(0.3).onTap { taps += 1 }.id("faint")
        }.fillWidth().fillHeight()
        """
        let (_, _, overlays) = try harness(source)
        let (_, container, below) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        let plugin = try XCTUnwrap(overlay.pluginViews.first)
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container))?.isDescendant(of: overlay) == true, "a painted tap target takes the click")
        XCTAssertTrue(container.hitTest(try center("clear", plugin, in: container)) === below, "a transparent tap target passes the click through")
        XCTAssertTrue(container.hitTest(try center("faint", plugin, in: container)) === below, "a faint tap target passes the click through")
        XCTAssertTrue(container.hitTest(NSPoint(x: 300, y: 300)) === below)
        XCTAssertFalse(plugin.acceptsFocus)
        let solid = try XCTUnwrap(plugin.element(id: "solid")?.renderObject as? CALayer)
        let slide = CABasicAnimation(keyPath: "position")
        slide.duration = 60
        solid.add(slide, forKey: "slide")
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container)) === below, "a moving element doesn't take a click meant for Telegram")
        solid.removeAnimation(forKey: "slide")
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container))?.isDescendant(of: overlay) == true)

        let oversized = """
        state context = [:]
        Rectangle().frame(width: 380, height: 120).background("#ff8800").onTap { }.id("wide")
        """
        let (_, _, wideOverlays) = try harness(oversized)
        let (_, wideContainer, wideBelow) = screen()
        let wide = try XCTUnwrap(wideOverlays.attach(.screen("audio.profileplayer"), to: wideContainer))
        XCTAssertTrue(wideContainer.hitTest(try center("wide", try XCTUnwrap(wide.pluginViews.first), in: wideContainer)) === wideBelow, "an element over 360 pt passes through")

        let crowded = """
        state context = [:]
        VStack(spacing: 0) {
            Rectangle().frame(width: 300, height: 300).background("#ff8800").onTap { }.id("a")
            Rectangle().frame(width: 300, height: 300).background("#ff8800").onTap { }.id("b")
        }
        """
        let (_, _, crowdedOverlays) = try harness(crowded)
        let (_, crowdedContainer, crowdedBelow) = screen()
        let busy = try XCTUnwrap(crowdedOverlays.attach(.screen("audio.profileplayer"), to: crowdedContainer))
        XCTAssertTrue(crowdedContainer.hitTest(try center("a", try XCTUnwrap(busy.pluginViews.first), in: crowdedContainer)) === crowdedBelow,
                      "interactive parts covering more than a quarter of the target pass through")
    }

    private func modelX(_ id: String, _ plugin: LoomView) throws -> CGFloat {
        let layer = try XCTUnwrap(plugin.element(id: id)?.renderObject as? CALayer, id)
        return layer.convert(layer.bounds, to: try XCTUnwrap(plugin.layer)).minX
    }

    func testDraggedPositionPersistsAcrossARelaunch() throws {
        let source = """
        import plugin
        state context = [:]
        state pos = ["x": 20, "y": 20] from plugin.recall("pos", ["x": 20, "y": 20])
        state drag = nil
        ZStack(alignment: .topLeading) {
            Rectangle().frame(width: 60, height: 60).background("#ff8800")
                .offset(x: (drag ?? pos).x, y: (drag ?? pos).y)
                .onDrag {
                    drag = ["x": pos.x + dx, "y": pos.y + dy]
                    if ended {
                        plugin.remember("pos", drag)
                        drag = nil
                    }
                }.id("handle")
        }.fillWidth().fillHeight()
        """
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(source))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: try scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: ["ui.overlay"])
        func start() throws -> (LoomPluginOverlays, NSView, LoomPluginOverlayView) {
            let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
            let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
            overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
            let (_, container, _) = screen()
            let deadline = Date(timeIntervalSinceNow: 5)
            while runtime.overlays(.screen("audio.profileplayer")).isEmpty, Date() < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            return (overlays, container, overlay)
        }
        var (overlays, container, overlay) = try start()
        var plugin = try XCTUnwrap(overlay.pluginViews.first)
        plugin.updateNow()
        let begin = try center("handle", plugin, in: plugin)
        let startX = try modelX("handle", plugin)
        XCTAssertTrue(container.hitTest(plugin.convert(begin, to: container))?.isDescendant(of: overlay) == true, "the drag handle takes the mouse")
        plugin.mouseDown(with: mouse(plugin, .leftMouseDown, begin))
        plugin.mouseDragged(with: mouse(plugin, .leftMouseDragged, CGPoint(x: begin.x + 60, y: begin.y + 30)))
        plugin.mouseDragged(with: mouse(plugin, .leftMouseDragged, CGPoint(x: begin.x + 120, y: begin.y + 60)))
        plugin.updateNow()
        XCTAssertEqual(try modelX("handle", plugin) - startX, 120, accuracy: 1, "the element follows the drag")
        plugin.mouseUp(with: mouse(plugin, .leftMouseUp, CGPoint(x: begin.x + 120, y: begin.y + 60)))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        plugin.updateNow()
        XCTAssertEqual(try modelX("handle", plugin) - startX, 120, accuracy: 1, "the element stays where it was dropped")
        guard case let .record(saved)? = plugin.runtime.value(of: "pos") else { return XCTFail("pos is a record") }
        XCTAssertEqual(saved["x"]?.asDouble, 140)
        overlays.detachAll()

        (overlays, container, overlay) = try start()
        defer { overlays.detachAll() }
        plugin = try XCTUnwrap(overlay.pluginViews.first)
        plugin.updateNow()
        XCTAssertEqual(try modelX("handle", plugin) - startX, 120, accuracy: 1, "the saved position survives a relaunch")
    }

    func testOverlayOpensAMessageOnAClickWithMessagesRead() throws {
        let source = """
        import plugin
        state context = [:]
        state target = ["peerId": "peer:2:42", "messageId": "message:2:42:0:7"]
        state opened = "none"
        on overlay(name, payload) { target = payload }
        Rectangle().frame(width: 80, height: 80).background("#ff8800")
            .onTap {
                let ok = await plugin.openChat(target.peerId, target.messageId)
                opened = ok ? "yes" : "no"
            }.id("card")
        """
        _ = NSApplication.shared
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let message = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        for granted in [true, false] {
            let grants = granted ? ["ui.overlay", "messages.read"] : ["ui.overlay", "chats.read"]
            let package = try LoomPluginPackage(files: files(source, grants: grants))
            let store = LoomStore(backend: LoomStoreMemoryBackend())
            let registry = try LoomPluginRegistry(root: scratch(), store: { store })
            try registry.install(registry.prepare(package), consent: Set(grants))
            let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
            var openedAt: (LoomPluginPeer, LoomPluginMessage?)?
            runtime.openChatAction = { peer, message in openedAt = (peer, message); return true }
            let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
            overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
            defer { overlays.detachAll() }
            let (_, container, _) = screen()
            let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
            let plugin = try XCTUnwrap(overlay.pluginViews.first)
            plugin.handle("overlay", [.string("arrived"), .record(["peerId": .string(peer.id), "messageId": .string(message.id)])])
            plugin.updateNow()
            XCTAssertNil(openedAt, "a signal alone never opens anything")
            let point = try center("card", plugin, in: plugin)
            plugin.mouseDown(with: mouse(plugin, .leftMouseDown, point))
            plugin.mouseUp(with: mouse(plugin, .leftMouseUp, point))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            if granted {
                XCTAssertEqual(openedAt?.0, peer)
                XCTAssertEqual(openedAt?.1, message, "a click opens the chat at the message")
                XCTAssertEqual(plugin.runtime.value(of: "opened"), .string("yes"))
            } else {
                XCTAssertNil(openedAt, "opening at a message needs messages.read")
                XCTAssertEqual(plugin.runtime.value(of: "opened"), .string("no"))
            }
        }
    }

    func testRememberedValuesAreSmallAndBounded() throws {
        let source = """
        import plugin
        state context = [:]
        state first = "none" from plugin.recall("k0", "none")
        on save(key, value) { plugin.remember(key, value) }
        Text(first).id("first")
        """
        let (registry, _, overlays) = try harness(source)
        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        let plugin = try XCTUnwrap(overlay.pluginViews.first)
        for index in 0..<(LoomPluginLimits.rememberedKeys + 2) {
            plugin.handle("save", [.string("k\(index)"), .string("v\(index)")])
        }
        plugin.handle("save", [.string("k1"), .string(String(repeating: "x", count: LoomPluginLimits.rememberedValueBytes + 1))])
        plugin.handle("save", [.string("../escape"), .string("x")])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        plugin.updateNow()
        let space = registry.storeSession(pluginID)
        XCTAssertEqual(space.keys(prefix: LoomPluginSession.rememberedPrefix).count, LoomPluginLimits.rememberedKeys)
        XCTAssertEqual(space.get(LoomPluginSession.rememberedPrefix + "k1"), .string("v1"), "an oversized value is refused")
        XCTAssertEqual(plugin.element(id: "first")?.style.text, "v0", "plugin.recall is live")
        plugin.handle("save", [.string("k0"), .null])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        plugin.updateNow()
        XCTAssertEqual(plugin.element(id: "first")?.style.text, "none", "nil forgets the key")
    }
}

