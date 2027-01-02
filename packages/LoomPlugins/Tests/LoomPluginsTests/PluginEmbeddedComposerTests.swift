import Foundation
import LoomApp
import PlatformServices
import XCTest
@testable import LoomPlugins

final class PluginEmbeddedComposerTests: XCTestCase {
    private let pluginID = "org.example.embedded"
    private var now: TimeInterval = 100
    private let backend = FakeComposerBackend()

    private let source = """
    import plugin
    state context = [:]
    state shown = true
    state selected = 1
    state clipped = false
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
            Image("composer:glass").frame(width: 210, height: 40).opacity(0)
            Image("composer:" + style).frame(width: 200, height: 36).opacity(0)
            if inScroll {
                ScrollView { Composer(style: style, size: size, color: ink, placeholder: faint, accent: accent).frame(width: w, height: h) }.frame(height: 60)
            } else if selected >= 0 {
                for row in [0, 1] key row {
                    Group {
                        ZStack(alignment: .topLeading) {
                            Composer(style: style, font: font, size: size, color: ink, placeholder: faint, accent: accent)
                                .frame(width: w, height: h).offset(x: dx, y: 0).hidden(!shown).id("slot")
                        }.frame(width: w, height: clipped ? 10 : h).clip()
                    }.hidden(row != selected)
                }
            }
            if cover { Rect().background("#FF0000").frame(width: 600, height: 80).id("cover") }
        }.padding(20).opacity(alpha)
        Spacer()
    }.background("#000000").fillWidth().fillHeight()
    """

    private func harness() throws -> ComposerTestHarness {
        try makeComposerHarness(id: pluginID, source: source, grants: ["messages.compose": true, "ui.page": true],
                                consent: ["messages.compose", "ui.page"], backend: backend, now: { [unowned self] in self.now })
    }

    private func set(_ h: ComposerTestHarness, _ values: [String: Value]) {
        for (key, value) in values { h.plugin.publish(key, value) }
        h.plugin.updateNow()
        h.surface.syncEmbeddedComposer()
    }

    private func ready(_ h: ComposerTestHarness) throws {
        try tapComposer(h.plugin, "alice")
        h.surface.syncEmbeddedComposer()
        now += 1
    }

    func testEmbeddedComposerReplacesTheStripAndSitsAboveThePlugin() throws {
        let h = try harness()
        try ready(h)
        XCTAssertTrue(h.composer.isEmbedded)
        XCTAssertFalse(h.composer.isShown, "a page with a Composer never shows the strip")
        XCTAssertTrue(h.composer.view.isHidden)
        XCTAssertNil(h.composer.slotProblem)
        XCTAssertTrue(h.composer.embeddedView.superview === h.surface.composerHost)
        let order = h.surface.root.subviews
        XCTAssertGreaterThan(try XCTUnwrap(order.firstIndex(of: h.surface.composerHost)), try XCTUnwrap(order.firstIndex(of: h.surface.content)))
        XCTAssertEqual(h.composer.embeddedView.frame.width, 400, accuracy: 0.5)
        XCTAssertEqual(h.composer.embeddedView.frame.height, 28, accuracy: 0.5)
        h.composer.embeddedView.updateNow()
        XCTAssertEqual(h.composer.embeddedView.element(withId: "composer-title")?.style.text, "Alice ›", "the host draws the chat as a prompt prefix")
        XCTAssertEqual(h.runtime.composerFrames(in: h.window).count, 1, "plugin overlays are masked out of the embedded composer")
    }

    func testPluginViewsCannotCoverTheComposer() throws {
        let h = try harness()
        try ready(h)
        set(h, ["cover": .bool(true)])
        XCTAssertNil(h.composer.slotProblem)
        let center = h.composer.embeddedView.convert(NSPoint(x: 40, y: 14), to: h.surface.root.superview)
        let hit = try XCTUnwrap(h.surface.root.hitTest(center))
        XCTAssertTrue(hit === h.composer.embeddedView || hit.isDescendant(of: h.composer.embeddedView), "clicks over the composer reach Telegram's view, not the plugin's cover")
    }

    func testHiddenTinyTransparentMovedScrolledAndClippedComposersAreDisabled() throws {
        let cases: [([String: Value], LoomPluginComposerSlotProblem)] = [
            (["shown": .bool(false)], .hidden),
            (["selected": .int(-1)], .hidden),
            (["selected": .int(2)], .hidden),
            (["clipped": .bool(true)], .clipped),
            (["w": .int(60)], .tooSmall),
            (["h": .int(8)], .tooSmall),
            (["style": .string("glass"), "h": .int(28)], .tooSmall),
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
            XCTAssertFalse(h.composer.isShown, "the strip doesn't come back while the page has a Composer")
        }
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testLowContrastFallsBackToReadableColors() throws {
        drawPluginTestPages()
        let h = try harness()
        try ready(h)
        let wanted = try XCTUnwrap(LoomPluginComposerSlot.color("#F0F0F0"))
        XCTAssertEqual(h.composer.slotColors?.text, wanted, "light text on the black page is kept")
        set(h, ["ink": .string("#050505")])
        XCTAssertNotEqual(h.composer.slotColors?.text, LoomPluginComposerSlot.color("#050505"), "invisible text is replaced")
        let text = try XCTUnwrap(h.composer.slotColors?.text)
        XCTAssertEqual(text, PlatformColor(red: 0.968, green: 0.968, blue: 0.968))
        set(h, ["ink": .string("#F0F0F0"), "band": .bool(true)])
        let onBand = try XCTUnwrap(h.composer.slotColors)
        XCTAssertNotEqual(onBand.text, wanted, "the sample is taken behind the composer: light text on a white band is replaced")
        XCTAssertEqual(onBand.text, PlatformColor(red: 0.0886, green: 0.0886, blue: 0.0886))
    }

    #if !canImport(AppKit)
    func testTextGetsItsOwnBackingWhereThePageCannotBeSampled() throws {
        let h = try harness()
        try ready(h)
        XCTAssertEqual(h.composer.slotColors?.backdrop, true)
        set(h, ["ink": .string("#050505")])
        XCTAssertEqual(h.composer.slotColors?.backdrop, true)
        XCTAssertNotEqual(h.composer.slotColors?.text, LoomPluginComposerSlot.color("#050505"))
    }
    #endif

    func testStyleInjectionIsClamped() throws {
        drawPluginTestPages()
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
        XCTAssertEqual(h.composer.slotColors?.text, PlatformColor(red: 0.968, green: 0.968, blue: 0.968))
    }

    func testMovingTheComposerBetweenTypingAndSendingIsRefused() throws {
        let h = try harness()
        try ready(h)
        h.composer.embeddedView.publish("text", .string("typed for alice"))
        set(h, ["w": .int(380)])
        XCTAssertFalse(h.composer.submit("typed for alice"))
        now += LoomPluginComposer.labelDelay + 0.01
        XCTAssertTrue(h.composer.submit("typed for alice"))
        XCTAssertEqual(backend.sent.map(\.peer), ["peer:0:7"])
        now += 1
        set(h, ["style": .string("glass"), "h": .int(44)])
        XCTAssertFalse(h.composer.submit("restyled"), "a style change also restarts the wait")
    }

    func testPluginStillCannotSendOrReadAndEscapeLeaves() throws {
        let h = try harness()
        try ready(h)
        h.composer.embeddedView.publish("text", .string("secret words"))
        try tapComposer(h.plugin, "fake-send")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertFalse(h.plugin.runtime.slots.map { "\($0)" }.joined().contains("secret words"))
        let field = try XCTUnwrap(h.composer.embeddedView.element(withId: "composer-field"))
        h.composer.embeddedView.runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field, arguments: [.string("secret words")], directInput: true)
        XCTAssertEqual(backend.sent.map(\.text), ["secret words"])
        XCTAssertTrue(h.composer.embeddedView.handleTaking("fieldKey", [.string("escape"), .string("composer-field"), .bool(false), .list([])]))
        h.plugin.updateNow()
        XCTAssertEqual(h.plugin.runtime.value(of: "left")?.asInt, 1, "Escape in the composer hands the keyboard back and tells the plugin")
        XCTAssertFalse(h.composer.embeddedView.handleTaking("fieldKey", [.string("up"), .string("composer-field"), .bool(false), .list([])]),
                       "other keys stay with Telegram's field")
    }
}
