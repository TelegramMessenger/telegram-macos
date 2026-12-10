import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginEmbeddedComposerTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.embedded"
    private var now: TimeInterval = 100
    private let backend = FakeComposerBackend()

    private let source = """
    import plugin
    state context = [:]
    state shown = true
    state w = 400
    state h = 28
    state alpha = 1
    state dx = 0
    state inScroll = false
    state style = "plain"
    state ink = "#F0F0F0"
    state faint = "#9A9A9A"
    state accent = "#5AF78E"
    state size = 13
    state font = "monospaced"
    state cover = false
    state band = false
    state left = 0
    on composerLeave() { left += 1 }
    VStack(spacing: 0) {
        Button("Alice") { plugin.composeTo("peer:0:7", true) }.id("alice")
        Button("Bob") { plugin.composeTo("peer:0:8") }.id("bob")
        Button("Fake send") { emit("send", "spoofed") }.id("fake-send")
        ZStack(alignment: .topLeading) {
            if band { Rect().background("#FFFFFF").frame(width: 600, height: 80) }
            if inScroll {
                ScrollView { Composer(style: style, size: size, color: ink, placeholder: faint, accent: accent).frame(width: w, height: h) }.frame(height: 60)
            } else {
                Composer(style: style, font: font, size: size, color: ink, placeholder: faint, accent: accent)
                    .frame(width: w, height: h).offset(x: dx, y: 0).hidden(!shown).id("slot")
            }
            if cover { Rect().background("#FF0000").frame(width: 600, height: 80).id("cover") }
        }.padding(20).opacity(alpha)
        Spacer()
    }.background("#000000").fillWidth().fillHeight()
    """

    private func files() throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Embedded Test", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "messages.compose", "required": true, "reason": "Needed for the test"],
                            ["id": "ui.page", "required": true, "reason": "Needed for the test"]],
            "extensions": [["id": "page", "point": "page", "document": "main", "title": "Page"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-embedded-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private struct Harness {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let page: LoomPluginPage
        let window: NSWindow
        var surface: LoomPluginSurfaceView { page.view }
        var plugin: LoomView { page.view.pluginView }
        var composer: LoomPluginComposer { page.view.composer! }
    }

    private func harness() throws -> Harness {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files())
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: ["messages.compose", "ui.page"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { TelegramReadPeerID($0.id)?.namespace != 3 })
        runtime.uptime = { [unowned self] in self.now }
        runtime.composerBackend = { [backend] in backend }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .dark }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.present(try XCTUnwrap(runtime.contributions(.page).first), context: .page(nil))
        let page = try XCTUnwrap(pushed)
        page.view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        let composer = try XCTUnwrap(page.view.composer)
        composer.uptime = { [unowned self] in self.now }
        composer.isFrontmost = { true }
        return Harness(registry: registry, runtime: runtime, page: page, window: window)
    }

    private func tap(_ view: LoomView, _ id: String) throws {
        let button = try XCTUnwrap(view.element(id: id))
        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        view.updateNow()
    }

    private func set(_ h: Harness, _ values: [String: Value]) {
        for (key, value) in values { h.plugin.publish(key, value) }
        h.plugin.updateNow()
        h.surface.syncEmbeddedComposer()
    }

    private func ready(_ h: Harness) throws {
        try tap(h.plugin, "alice")
        h.surface.syncEmbeddedComposer()
        now += 1
    }

    func testPlainPrefixAndTypedTextShareOneBaselineAtEveryFontSize() throws {
        let h = try harness()
        try ready(h)
        for font in ["monospaced", "default"] {
            for size in 11...18 {
                set(h, ["font": .string(font), "size": .int(size), "h": .int(size + 10)])
                XCTAssertNil(h.composer.slotProblem, "size \(size)")
                let view = h.composer.embeddedView
                view.updateNow()
                let title = try XCTUnwrap(view.element(id: "composer-title"))
                let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first)
                XCTAssertEqual(field.font?.pointSize, CGFloat(size))
                let prefixBaseline = view.absoluteFrame(title).minY + (view.textSystem.firstBaseline(title) ?? 0)
                let typedBaseline = field.frame.minY + field.firstBaselineOffsetFromTop
                XCTAssertEqual(prefixBaseline, typedBaseline, accuracy: 0.75, "\(font) \(size)")
                XCTAssertGreaterThanOrEqual(field.frame.minY, 0, "\(font) \(size)")
                XCTAssertLessThanOrEqual(field.frame.maxY, view.bounds.height, "\(font) \(size)")
            }
        }
    }

    func testEmbeddedComposerReplacesTheStripAndSitsAboveThePlugin() throws {
        let h = try harness()
        try ready(h)
        XCTAssertTrue(h.composer.isEmbedded)
        XCTAssertFalse(h.composer.isShown, "a page with a Composer never shows the strip")
        XCTAssertTrue(h.composer.view.isHidden)
        XCTAssertNil(h.composer.slotProblem)
        XCTAssertTrue(h.composer.embeddedView.superview === h.surface.composerHost)
        let order = h.surface.subviews
        XCTAssertGreaterThan(try XCTUnwrap(order.firstIndex(of: h.surface.composerHost)), try XCTUnwrap(order.firstIndex(of: h.surface.content)))
        XCTAssertEqual(h.composer.embeddedView.frame.width, 400, accuracy: 0.5)
        XCTAssertEqual(h.composer.embeddedView.frame.height, 28, accuracy: 0.5)
        h.composer.embeddedView.updateNow()
        XCTAssertEqual(h.composer.embeddedView.element(id: "composer-title")?.style.text, "Alice ›", "the host draws the chat as a prompt prefix")
        XCTAssertEqual(h.runtime.composerFrames(in: h.window).count, 1, "plugin overlays are masked out of the embedded composer")
    }

    func testPluginViewsCannotCoverTheComposer() throws {
        let h = try harness()
        try ready(h)
        set(h, ["cover": .bool(true)])
        XCTAssertNil(h.composer.slotProblem)
        let center = h.composer.embeddedView.convert(NSPoint(x: 40, y: 14), to: h.surface)
        let hit = try XCTUnwrap(h.surface.hitTest(center))
        XCTAssertTrue(hit === h.composer.embeddedView || hit.isDescendant(of: h.composer.embeddedView), "clicks over the composer reach Telegram's view, not the plugin's cover")
    }

    func testHiddenTinyTransparentMovedScrolledAndClippedComposersAreDisabled() throws {
        let cases: [([String: Value], LoomPluginComposerSlotProblem)] = [
            (["shown": .bool(false)], .hidden),
            (["w": .int(60)], .tooSmall),
            (["h": .int(8)], .tooSmall),
            (["alpha": .double(0.5)], .transparent),
            (["alpha": .int(0)], .transparent),
            (["dx": .int(12)], .transformed),
            (["inScroll": .bool(true)], .scrolled),
            (["w": .int(2000)], .clipped)
        ]
        for (values, expected) in cases {
            let h = try harness()
            try ready(h)
            set(h, values)
            XCTAssertEqual(h.composer.slotProblem, expected, "\(values)")
            now += 1
            XCTAssertFalse(h.composer.submit("hello"), "\(values)")
            XCTAssertEqual(h.composer.lastRefusal, .composerHidden, "\(values)")
            XCTAssertFalse(h.composer.isShown, "the strip doesn't come back while the page has a Composer")
        }
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testLowContrastFallsBackToReadableColors() throws {
        let h = try harness()
        try ready(h)
        let wanted = try XCTUnwrap(LoomPluginComposerSlot.color("#F0F0F0"))
        XCTAssertEqual(h.composer.slotColors?.text, wanted, "light text on the black page is kept")
        set(h, ["ink": .string("#050505")])
        XCTAssertNotEqual(h.composer.slotColors?.text, LoomPluginComposerSlot.color("#050505"), "invisible text is replaced")
        let text = try XCTUnwrap(h.composer.slotColors?.text)
        XCTAssertGreaterThanOrEqual(LoomPluginComposerContrast.worstRatio(text, against: [LoomPluginComposerContrast.RGB(red: 0, green: 0, blue: 0)]), 4.5)
        set(h, ["ink": .string("#F0F0F0"), "band": .bool(true)])
        let onBand = try XCTUnwrap(h.composer.slotColors)
        XCTAssertNotEqual(onBand.text, wanted, "the sample is taken behind the composer: light text on a white band is replaced")
        XCTAssertGreaterThanOrEqual(LoomPluginComposerContrast.worstRatio(onBand.text, against: [LoomPluginComposerContrast.RGB(red: 1, green: 1, blue: 1)]), 4.5)
    }

    func testStyleInjectionIsClamped() throws {
        let huge = try XCTUnwrap(LoomPluginComposerSlot.parse("composer:plain;monospaced;400;#FFFFFF;#AAAAAA;#00FF00"))
        XCTAssertEqual(huge.size, LoomPluginComposerSlot.sizes.upperBound)
        XCTAssertEqual(LoomPluginComposerSlot.parse("composer:plain;default;-5;;;")?.size, LoomPluginComposerSlot.sizes.lowerBound)
        XCTAssertEqual(LoomPluginComposerSlot.parse("composer:plain;default;nan;;;")?.size, LoomPluginComposerSlot.defaultSize)
        let zeroAlpha = try XCTUnwrap(LoomPluginComposerSlot.parse("composer:evil;Comic Sans;13;#FFFFFF00;#GGGGGG;red"))
        XCTAssertEqual(zeroAlpha.style, .plain)
        XCTAssertFalse(zeroAlpha.monospaced)
        XCTAssertNil(zeroAlpha.text, "a transparent text colour is ignored")
        XCTAssertNil(zeroAlpha.placeholder)
        XCTAssertNil(zeroAlpha.accent)
        XCTAssertEqual(LoomPluginComposerSlot.parse("composer:glass;;13;#FFFFFFFF;;")?.text, LoomPluginComposerSlot.color("#FFFFFF"))
        XCTAssertEqual(LoomPluginComposerSlot.parse("composer:" + String(repeating: "x", count: 400)), LoomPluginComposerSlot())
        XCTAssertNil(LoomPluginComposerSlot.parse("peer:0:7"))

        let h = try harness()
        try ready(h)
        set(h, ["size": .int(400), "ink": .string("#FFFFFF00")])
        XCTAssertEqual(h.composer.slot?.size, LoomPluginComposerSlot.sizes.upperBound)
        XCTAssertNotNil(h.composer.slotColors, "a transparent colour falls back to readable defaults")
        XCTAssertGreaterThanOrEqual(LoomPluginComposerContrast.worstRatio(h.composer.slotColors?.text, against: [LoomPluginComposerContrast.RGB(red: 0, green: 0, blue: 0)]), 4.5)
    }

    func testMovingTheComposerBetweenTypingAndSendingIsRefused() throws {
        let h = try harness()
        try ready(h)
        h.composer.embeddedView.publish("text", .string("typed for alice"))
        set(h, ["w": .int(380)])
        XCTAssertFalse(h.composer.submit("typed for alice"))
        XCTAssertEqual(h.composer.lastRefusal, .labelTooRecent, "a send needs the composer to stay put for 300 ms")
        now += LoomPluginComposer.labelDelay + 0.01
        XCTAssertTrue(h.composer.submit("typed for alice"))
        XCTAssertEqual(backend.sent.map(\.peer), ["peer:0:7"])
        now += 1
        set(h, ["style": .string("glass"), "h": .int(44)])
        XCTAssertFalse(h.composer.submit("restyled"), "a style change also restarts the wait")
        XCTAssertEqual(h.composer.lastRefusal, .labelTooRecent)
    }

    func testPluginStillCannotSendOrReadAndEscapeLeaves() throws {
        let h = try harness()
        try ready(h)
        h.composer.embeddedView.publish("text", .string("secret words"))
        try tap(h.plugin, "fake-send")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertFalse(h.plugin.runtime.slots.map { "\($0)" }.joined().contains("secret words"))
        let field = try XCTUnwrap(h.composer.embeddedView.element(id: "composer-field"))
        h.composer.embeddedView.runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field, arguments: [.string("secret words")], directInput: true)
        XCTAssertEqual(backend.sent.map(\.text), ["secret words"])
        XCTAssertTrue(h.composer.embeddedView.handleTaking("fieldKey", [.string("escape"), .string("composer-field"), .bool(false), .list([])]))
        h.plugin.updateNow()
        XCTAssertEqual(h.plugin.runtime.value(of: "left")?.asInt, 1, "Escape in the composer hands the keyboard back and tells the plugin")
        XCTAssertFalse(h.composer.embeddedView.handleTaking("fieldKey", [.string("up"), .string("composer-field"), .bool(false), .list([])]),
                       "other keys stay with Telegram's field")
    }

    func testGlassStyleDrawsChipAndSend() throws {
        let h = try harness()
        try ready(h)
        set(h, ["style": .string("glass"), "h": .int(44)])
        XCTAssertNil(h.composer.slotProblem)
        h.composer.embeddedView.updateNow()
        XCTAssertNil(h.composer.embeddedView.element(id: "composer-avatar"))
        XCTAssertEqual(h.composer.embeddedView.element(id: "composer-title")?.style.text, "Alice")
        XCTAssertNotNil(h.composer.embeddedView.element(id: "composer-send"))
        set(h, ["h": .int(28)])
        XCTAssertEqual(h.composer.slotProblem, .tooSmall, "glass needs room for the chat chip and the send button")
    }

    func testKeyboardMovesIntoTheEmbeddedComposerOnlyOnControlJ() throws {
        let h = try harness()
        var event: NSEvent?
        h.runtime.currentEvent = { event }
        try ready(h)
        func hasKeyboard() -> Bool {
            guard let field = h.composer.embeddedView.firstTextInputResponder(), let responder = h.window.firstResponder else { return false }
            if responder === field { return true }
            if let editor = responder as? NSTextView, let delegate = editor.delegate as AnyObject?, delegate === field { return true }
            return false
        }
        XCTAssertFalse(hasKeyboard())
        event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: h.window.windowNumber,
                                 context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38)
        try tap(h.plugin, "alice")
        XCTAssertTrue(hasKeyboard())
    }
}
