import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginOverlayTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.overlay"

    private static let snow = """
    state context = [:]
    ZStack {
        Particles(birthRate: 6, lifetime: 12, velocity: 40, direction: 90, color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line").fillWidth().fillHeight().id("flakes")
        Rectangle().fillWidth().fillHeight().shader("shimmer", animated: true).opacity(0.2)
    }.fillWidth().fillHeight()
    """

    private func files(_ source: String, entries: [JSON]? = nil, grants: [String] = ["ui.overlay"], version: String = "1.0.0") throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Overlay", source: source, version: version,
                               permissions: pluginFixturePermissions(grants, required: true),
                               entries: entries ?? [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:audio.profileplayer"]])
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

    private func harness(_ source: String = PluginOverlayTests.snow, entries: [JSON]? = nil, grants: [String] = ["ui.overlay"]) throws -> (LoomPluginRegistry, LoomPluginRuntime, LoomPluginOverlays) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(source, entries: entries, grants: grants))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-overlays-"))
        try registry.install(registry.prepare(package), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
        overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        addTeardownBlock { overlays.detachAll() }
        return (registry, runtime, overlays)
    }

    private func screen() -> (NSWindow, NSView, NSView) {
        let window = pluginTestWindow(NSRect(x: 40, y: 40, width: 400, height: 600))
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
        XCTAssertNil(refusal(overlaySource("Particles(lifetime: 10, cells: [[\"birthRate\": 20], [\"birthRate\": 20, \"image\": \"star.fill\"]])")))
        XCTAssertNil(refusal("state context = [:]\nstate on = true\nZStack { if on { Particles(birthRate: 10) } }"))
        let five = (0..<5).map { _ in "Particles(birthRate: 1, lifetime: 1)" }.joined(separator: "\n")
        let crowd = (0..<2).map { _ in "Particles(birthRate: 60, lifetime: 12, lifetimeRange: 4)" }.joined(separator: "\n")
        let shaders = (0..<3).map { _ in "Rectangle().frame(width: 10, height: 10).shader(\"shimmer\")" }.joined(separator: "\n")
        for (src, snippet): (String, String?) in [
            (overlaySource("Particles(birthRate: 61, lifetime: 2)"), "birthRate must be a number of at most 60"),
            (overlaySource("Particles(birthRate: 10, lifetime: 13)"), nil),
            (overlaySource("Particles(birthRate: 10, size: 49)"), nil),
            (overlaySource("Particles(birthRate: 10, image: \"AppIcon\")"), nil),
            (overlaySource("Particles(engine: \"spritekit\", birthRate: 10)"), nil),
            (overlaySource("Particles(\"fire.sks\")"), nil),
            (overlaySource("Particles(birthRate: 10, style: \"spoiler\")"), nil),
            (overlaySource(five), "at most 4 particle emitters"),
            (overlaySource(crowd), "the limit is 500"),
            (overlaySource("Particles(lifetime: 2, cells: [[\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1]])"), nil),
            (overlaySource("Particles(lifetime: 12, cells: [[\"birthRate\": 30], [\"birthRate\": 30]])"), nil),
            ("state context = [:]\nstate rate = 10\nParticles(birthRate: rate)", nil),
            ("state context = [:]\nVStack { for i in [1, 2] key i { Particles(birthRate: 1) } }", nil),
            (overlaySource(shaders), nil)
        ] {
            let reason = refusal(src)
            XCTAssertNotNil(reason, src)
            if let snippet { XCTAssertTrue(reason?.contains(snippet) == true, "\(reason ?? "")") }
        }
    }

    func testAttachReloadAndDetachFollowTheTargetScreen() throws {
        _ = NSApplication.shared
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-overlays-"))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let (window, container, _) = screen()
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try pluginTestDirectory(prefix: "loom-plugin-overlays-").appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        defer { interface.overlays.detachAll() }
        interface.overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        interface.overlays.visibleTargets = { [LoomPluginOverlayPlacement(target: .screen("audio.profileplayer"), container: container)] }
        XCTAssertNil(interface.overlays.attach(.screen("settings.privacy"), to: container))

        try registry.install(registry.prepare(LoomPluginPackage(files: files("state context = [:]\nText(\"one\").id(\"label\")"))), consent: ["ui.overlay"])
        let overlay = try XCTUnwrap(interface.overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertTrue(container.subviews.last === overlay.host)
        XCTAssertEqual(overlay.items.first?.view.element(id: "label")?.style.text, "one")
        XCTAssertTrue(interface.overlays.attach(.screen("audio.profileplayer"), to: container) === overlay)
        container.setFrameSize(NSSize(width: 320, height: 500))
        XCTAssertEqual(overlay.host.frame.size, NSSize(width: 320, height: 500))

        try registry.install(registry.prepare(LoomPluginPackage(files: files("state context = [:]\nText(\"two\").id(\"label\")", version: "1.0.1"))), consent: ["ui.overlay"])
        XCTAssertTrue(container.subviews.last === overlay.host)
        XCTAssertEqual(overlay.items.first?.view.element(id: "label")?.style.text, "two")
        XCTAssertEqual(runtime.sessions(plugin: pluginID).count, 1)

        try registry.setEnabled(false, plugin: pluginID)
        XCTAssertNil(overlay.host.superview)
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        try registry.setEnabled(true, plugin: pluginID)
        XCTAssertTrue(overlay.host.superview === container)
        try registry.revoke("ui.overlay", plugin: pluginID)
        XCTAssertNil(overlay.host.superview)
        try runtime.grantFromSettings("ui.overlay", record: try XCTUnwrap(registry.record(pluginID)))
        try registry.setEnabled(true, plugin: pluginID)
        XCTAssertTrue(overlay.host.superview === container)
        interface.overlays.visibleTargets = { [] }
        container.removeFromSuperview()
        interface.overlays.refresh()
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertNil(overlay.host.superview)
        try registry.remove(pluginID)
    }

    func testClosedScreenReleasesAndActivityPausesOverlay() throws {
        let (_, runtime, overlays) = try harness()
        var reduced = false, visible = true
        overlays.configure = { $0.reducesMotion = { reduced }; $0.windowVisible = { _ in visible } }
        let (window, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container))
        XCTAssertTrue(overlay.host.window === window && !overlay.paused && !overlay.host.isHidden && overlay.host.layer?.speed == 1)
        visible = false; overlay.updateActivity()
        XCTAssertTrue(overlay.paused && !overlay.host.isHidden && overlay.host.layer?.speed == 0)
        visible = true; overlay.updateActivity()
        XCTAssertTrue(!overlay.paused && overlay.host.layer?.speed == 1)
        reduced = true; overlay.updateActivity()
        XCTAssertTrue(overlay.paused && overlay.host.isHidden && overlay.host.hitTest(NSPoint(x: 10, y: 10)) == nil)
        overlays.detach(from: container)

        weak var released: NSView?
        weak var releasedOverlay: LoomPluginOverlayView?
        autoreleasepool {
            let temp = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
            released = temp
            releasedOverlay = overlays.attach(.screen("audio.profileplayer"), to: temp)
            XCTAssertNotNil(releasedOverlay)
        }
        XCTAssertNil(released)
        overlays.refresh()
        XCTAssertTrue(runtime.sessions(plugin: pluginID).isEmpty)
        XCTAssertNil(releasedOverlay)
    }

    func testContextPayloadUpdatesAndScreenDataGating() throws {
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
        guard case let .record(hidden) = context.value({ _ in false }) else { return XCTFail() }
        XCTAssertEqual(hidden["screen"], .string("audio.profileplayer"))
        XCTAssertNil(hidden["payload"])
        guard case let .record(shown) = context.value({ $0 == "messages.read" }) else { return XCTFail() }
        XCTAssertEqual(shown["payload"], payload)

        let peer = LoomPluginPeer(namespace: 2, id: 42)
        guard case let .record(chat) = LoomPluginContext.overlay(.chat, peer: peer).value({ $0 == "chats.read" }) else { return XCTFail() }
        XCTAssertEqual(chat["peerId"], .string(peer.id))
        XCTAssertNil(chat["screen"])

        let (_, _, overlays) = try harness("state context = [:]\nText(context.payload?.title ?? \"none\").id(\"title\")", grants: ["ui.overlay", "messages.read"])
        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), payload: .record(["title": .string("Winter")]), to: container))
        let plugin = try XCTUnwrap(overlay.items.first?.view)
        XCTAssertEqual(plugin.element(id: "title")?.style.text, "Winter")
        overlays.update(payload: .record(["title": .string("Spring")]), for: container)
        XCTAssertEqual(plugin.element(id: "title")?.style.text, "Spring")
        XCTAssertTrue(overlay.items.first?.view === plugin)
        XCTAssertNil(overlays.attach(.screen("settings.privacy"), to: container))
        XCTAssertNil(overlay.host.superview)
    }

    private func signalPackage(handler: String, withOverlay: Bool = true) throws -> LoomPluginPackage {
        let overlay = """
        state context = [:]
        state runs = 0; state last = ""
        on overlay(name, payload) { if name == "run" { runs += 1; last = payload.peerId } }
        ZStack { Text("\\(runs) \\(last)").id("label") }
        """
        var entries: [JSON] = [["id": "events", "point": "newMessage", "document": "handler", "title": "Events"]]
        if withOverlay { entries.append(["id": "runner", "point": "overlay", "document": "main", "title": "Runner", "target": "window"]) }
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Overlay", "version": "1.0.0", "author": "Tests", "minimumEngineVersion": "1.0.0",
            "documents": ["main": "documents/main.loom", "handler": "documents/handler.loom"],
            "permissions": pluginFixturePermissions(withOverlay ? ["ui.overlay", "messages.read"] : ["messages.read"], required: true),
            "extensions": entries
        ]
        return try LoomPluginPackage(files: ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                                             "documents/main.loom": Data(overlay.utf8), "documents/handler.loom": Data(handler.utf8)])
    }

    func testBackgroundHandlerSignalsItsOverlay() throws {
        _ = NSApplication.shared
        let handler = "import plugin\nstate context = [:]\non invoke(input) { plugin.overlay(\"run\", [\"peerId\": input.peerId]); plugin.overlay(\"ignored\") }\nText(\"\")"
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-overlays-"))
        try registry.install(registry.prepare(signalPackage(handler: handler)), consent: ["ui.overlay", "messages.read"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let overlays = LoomPluginOverlays(runtime: runtime, theme: { .light })
        overlays.configure = { $0.windowVisible = { _ in true }; $0.reducesMotion = { false } }
        defer { overlays.detachAll() }
        let peer = LoomPluginPeer(namespace: 2, id: 42), message = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        let item = try XCTUnwrap(runtime.contributions(.newMessage(message)).first)
        try runtime.open(item, context: .newMessage(message)).run {}
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        let (_, container, _) = screen()
        let overlay = try XCTUnwrap(overlays.attach(.window, to: container))
        let label = { overlay.items.first?.view.element(id: "label")?.style.text }
        XCTAssertEqual(label(), "0 ")
        try runtime.open(item, context: .newMessage(message)).run {}
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(label(), "1 \(peer.id)")
        for _ in 0..<5 { try runtime.open(item, context: .newMessage(message)).run {} }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(label(), "2 \(peer.id)")
        XCTAssertThrowsError(try signalPackage(handler: handler, withOverlay: false)) {
            XCTAssertTrue($0.localizedDescription.contains("Declare an overlay extension"))
        }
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

    func testAnExcludedAreaIsClearAndUntouchableWhereTheUserSeesIt() throws {
        let source = """
        state context = [:]
        ZStack(alignment: .topLeading) {
            Rectangle().frame(width: 120, height: 80).background("#ff8800").onTap { }.id("top")
            Rectangle().frame(width: 120, height: 80).margin(top: 520).background("#ff8800").onTap { }.id("bottom")
        }.fillWidth().fillHeight()
        """
        for isFlipped in [false, true] {
            let (_, _, overlays) = try harness(source)
            let (window, plain, _) = screen()
            let frame = try XCTUnwrap(window.contentView?.superview)
            frame.wantsLayer = true
            var container = plain
            if isFlipped {
                container = LoomPluginInterface.overlay(theme: .light)
                container.frame = plain.frame
                window.contentView?.addSubview(container)
            }
            XCTAssertEqual(container.isFlipped, isFlipped)
            let overlay = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container)), host = overlay.host
            let hole = CGRect(x: 20, y: 10, width: 60, height: 40)
            let inside = CGPoint(x: hole.midX, y: hole.midY), mirror = CGPoint(x: hole.midX, y: host.bounds.height - hole.midY)
            func hit(_ point: CGPoint) -> Bool { host.hitTest(host.convert(point, to: container)) != nil }
            func painted(_ point: CGPoint) throws -> Bool {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                XCTAssertNotNil(host.layer?.superlayer)
                let width = Int(frame.bounds.width), height = Int(frame.bounds.height)
                let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                try XCTUnwrap(frame.layer).render(in: context)
                let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
                let seen = host.convert(point, to: nil), start = ((height - 1 - Int(seen.y)) * width + Int(seen.x)) * 4
                return pixels[start] > 200 && pixels[start + 2] < 90
            }
            XCTAssertEqual([hit(inside), hit(mirror)], [true, true])
            XCTAssertEqual([try painted(inside), try painted(mirror)], [true, true])
            overlay.exclude([hole])
            XCTAssertGreaterThan(host.convert(inside, to: nil).y, host.convert(mirror, to: nil).y)
            XCTAssertEqual([hit(inside), hit(mirror)], [false, true])
            XCTAssertEqual([try painted(inside), try painted(mirror)], [false, true])
            XCTAssertTrue(hit(CGPoint(x: 100, y: hole.midY)))
            XCTAssertTrue(try painted(CGPoint(x: 100, y: hole.midY)))
        }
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
        XCTAssertFalse(overlay.host.isAccessibilityElement() || overlay.host.acceptsFirstResponder)
        XCTAssertEqual(overlay.host.accessibilityChildren()?.count, 0)
        let plugin = try XCTUnwrap(overlay.items.first?.view)
        XCTAssertFalse(plugin.acceptsFocus)
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container))?.isDescendant(of: overlay.host) == true)
        XCTAssertTrue(container.hitTest(try center("clear", plugin, in: container)) === below)
        XCTAssertTrue(container.hitTest(try center("faint", plugin, in: container)) === below)
        XCTAssertTrue(container.hitTest(NSPoint(x: 300, y: 300)) === below)
        let solid = try XCTUnwrap(plugin.element(id: "solid")?.renderObject as? CALayer)
        let slide = CABasicAnimation(keyPath: "position")
        slide.duration = 60
        solid.add(slide, forKey: "slide")
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container)) === below, "a moving element doesn't take a click meant for Telegram")
        solid.removeAnimation(forKey: "slide")
        XCTAssertTrue(container.hitTest(try center("solid", plugin, in: container))?.isDescendant(of: overlay.host) == true)

        for (src, id) in [
            ("state context = [:]\nRectangle().frame(width: 380, height: 120).background(\"#ff8800\").onTap { }.id(\"wide\")", "wide"),
            ("state context = [:]\nVStack(spacing: 0) { Rectangle().frame(width: 300, height: 300).background(\"#ff8800\").onTap { }.id(\"a\"); Rectangle().frame(width: 300, height: 300).background(\"#ff8800\").onTap { }.id(\"b\") }", "a")
        ] {
            let (_, _, testOverlays) = try harness(src)
            let (_, testContainer, testBelow) = screen()
            let attached = try XCTUnwrap(testOverlays.attach(.screen("audio.profileplayer"), to: testContainer))
            XCTAssertTrue(testContainer.hitTest(try center(id, try XCTUnwrap(attached.items.first?.view), in: testContainer)) === testBelow, id)
        }
    }

    func testOverlayOpensAMessageOnAClickWithMessagesRead() throws {
        let source = """
        import plugin
        state context = [:]
        state target = ["peerId": "peer:2:42", "messageId": "message:2:42:0:7"]
        state opened = "none"
        on overlay(name, payload) { target = payload }
        Rectangle().frame(width: 80, height: 80).background("#ff8800").onTap { opened = (await plugin.openChat(target.peerId, target.messageId)) ? "yes" : "no" }.id("card")
        """
        let peer = LoomPluginPeer(namespace: 2, id: 42), message = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        for granted in [true, false] {
            let (_, runtime, overlays) = try harness(source, grants: granted ? ["ui.overlay", "messages.read"] : ["ui.overlay", "chats.read"])
            var openedAt: (LoomPluginPeer, LoomPluginMessage?)?
            runtime.openChatAction = { openedAt = ($0, $1); return true }
            let (_, container, _) = screen()
            let plugin = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container)?.items.first?.view)
            plugin.handle("overlay", [.string("arrived"), .record(["peerId": .string(peer.id), "messageId": .string(message.id)])])
            plugin.updateNow()
            XCTAssertNil(openedAt)
            let point = try center("card", plugin, in: plugin)
            plugin.mouseDown(with: mouse(plugin, .leftMouseDown, point))
            plugin.mouseUp(with: mouse(plugin, .leftMouseUp, point))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertEqual(openedAt?.0, granted ? peer : nil)
            XCTAssertEqual(openedAt?.1, granted ? message : nil)
            XCTAssertEqual(plugin.runtime.value(of: "opened"), .string(granted ? "yes" : "no"))
        }
    }

    func testRememberedValuesAreSmallAndBounded() throws {
        let source = "import plugin\nstate context = [:]\nstate first = \"none\" from plugin.recall(\"k0\", \"none\")\non save(key, value) { plugin.remember(key, value) }\nText(first).id(\"first\")"
        let (registry, _, overlays) = try harness(source)
        let (_, container, _) = screen()
        let plugin = try XCTUnwrap(overlays.attach(.screen("audio.profileplayer"), to: container)?.items.first?.view)
        for i in 0..<(LoomPluginLimits.rememberedKeys + 2) { plugin.handle("save", [.string("k\(i)"), .string("v\(i)")]) }
        plugin.handle("save", [.string("k1"), .string(String(repeating: "x", count: LoomPluginLimits.rememberedValueBytes + 1))])
        plugin.handle("save", [.string("../escape"), .string("x")])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)); plugin.updateNow()
        let space = registry.storeSession(pluginID)
        XCTAssertEqual(space.keys(prefix: LoomPluginSession.rememberedPrefix).count, LoomPluginLimits.rememberedKeys)
        XCTAssertEqual(space.get(LoomPluginSession.rememberedPrefix + "k1"), .string("v1"))
        XCTAssertEqual(plugin.element(id: "first")?.style.text, "v0")
        plugin.handle("save", [.string("k0"), .null])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)); plugin.updateNow()
        XCTAssertEqual(plugin.element(id: "first")?.style.text, "none")
    }
}

