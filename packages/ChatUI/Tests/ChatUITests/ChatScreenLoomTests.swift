import AppKit
import XCTest
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI
import TGUIKit
@testable import ChatUI

final class ChatScreenLoomTests: XCTestCase {
    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)
    private let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    func testColorHexFormatting() {
        XCTAssertEqual(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8).loomSRGBHex, "#FF0080CC")
        XCTAssertEqual(NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1).loomSRGBHex, "#00FF00FF")
        XCTAssertEqual(NSColor.white.loomSRGBHex, "#FFFFFFFF")
        XCTAssertEqual(NSColor.black.loomSRGBHex, "#000000FF")
        XCTAssertEqual(NSColor.clear.loomSRGBHex, "#00000000")
        XCTAssertEqual(ChatHeaderPanelContent.hex(NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)), "#336699FF")

        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        XCTAssertEqual(ChatLoomTextBubble.color(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8)), "#ff0080cc")
        XCTAssertEqual(ChatLoomTextBubble.color(NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1.2)), "#00ff00ff")
        XCTAssertEqual(ChatLoomTextBubble.color(.white), "#ffffffff")
        XCTAssertEqual(ChatLoomTextBubble.color(.black), "#000000ff")
        XCTAssertEqual(ChatLoomTextBubble.color(.clear), "#00000000")
        XCTAssertEqual(ChatLoomTextBubble.color(pattern), "text")

        let deviceColor = NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(deviceColor), "#33669980")
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(NSColor(deviceRed: -0.1, green: 1.4, blue: 0, alpha: 1)), "#00ff00ff")
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(.white), "#ffffffff")
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(.black), "#000000ff")
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(.clear), "#00000000")
        XCTAssertEqual(ChatInputAccessoryLoomContent.color(pattern), "text")

        XCTAssertEqual(ChatInputKeyboardLoomLibrary.color(deviceColor, token: "track", global: deviceColor), "track")
        XCTAssertEqual(ChatInputKeyboardLoomLibrary.color(deviceColor, token: "track", global: .black), "#33669980")
        XCTAssertEqual(ChatInputKeyboardLoomLibrary.color(deviceColor, token: "track", global: nil), "#33669980")
        XCTAssertEqual(ChatInputKeyboardLoomLibrary.color(pattern, token: "accent", global: nil), "accent")
    }

    func testSwitchHonoursTheOverride() {
        let saved = ChatScreenLoom.screenOverride
        defer { ChatScreenLoom.screenOverride = saved }
        ChatScreenLoom.screenOverride = false
        XCTAssertFalse(ChatScreenLoom.isEnabled)
        ChatScreenLoom.screenOverride = true
        XCTAssertTrue(ChatScreenLoom.isEnabled)
    }

    func testSlotsKeepLegacyZOrder() {
        XCTAssertEqual(ChatScreenSlot.allCases, [.history, .chrome, .monoforum, .input, .header, .overlay])
        XCTAssertEqual(ChatScreenSlot.allCases.map(\.media), ["screen:history", "screen:chrome", "screen:monoforum", "screen:input", "screen:header", "screen:overlay"])
    }

    func testPlainAndTiledDrawTheThemeBackground() {
        for mode in [TableBackgroundMode.plain, .tiled(image: NSImage(size: NSSize(width: 4, height: 4)))] {
            let wallpaper = ChatScreenWallpaper.make(mode, background: white, isDark: false, pattern: { _ in XCTFail(); return "" })
            XCTAssertEqual(wallpaper.colors, [white.loomSRGBHex])
            XCTAssertEqual(wallpaper.pattern, "")
            XCTAssertNil(wallpaper.patternSize)
        }
    }

    func testColorAndGradientAreOpaque() {
        let color = ChatScreenWallpaper.make(.color(color: red), background: white, isDark: false, pattern: { _ in "" })
        XCTAssertEqual(color.colors, [red.withAlphaComponent(1).loomSRGBHex])
        let gradient = ChatScreenWallpaper.make(.gradient(colors: [red, blue], rotation: 90), background: white, isDark: true, pattern: { _ in "" })
        XCTAssertEqual(gradient.colors, [red.withAlphaComponent(1).loomSRGBHex, blue.loomSRGBHex])
        XCTAssertEqual(gradient.rotation, 90)
        XCTAssertTrue(gradient.invert)
    }

    func testPatternWallpaperFollowsBackgroundView() {
        let image = NSImage(size: NSSize(width: 480, height: 640))
        var requested: NSImage?
        let tiled = ChatScreenWallpaper.make(.background(image: image, intensity: -40, colors: [red, blue, white], rotation: 30, metadata: nil), background: white, isDark: false, pattern: { requested = $0; return "chatScreenWallpaper:7" })
        XCTAssertTrue(requested === image)
        XCTAssertEqual(tiled.pattern, "chatScreenWallpaper:7")
        XCTAssertEqual(tiled.patternSize, NSSize(width: 480, height: 640))
        XCTAssertEqual(tiled.intensity, 40)
        XCTAssertEqual(tiled.rotation, 30)
        XCTAssertFalse(tiled.invert)
        let single = ChatScreenWallpaper.make(.background(image: image, intensity: nil, colors: [red], rotation: nil, metadata: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertTrue(single.invert)
        XCTAssertEqual(single.intensity, 50)
        let photo = ChatScreenWallpaper.make(.background(image: image, intensity: nil, colors: nil, rotation: nil, metadata: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertEqual(photo.colors, [])
        XCTAssertFalse(photo.invert)
    }

    func testWallpaperValueCarriesGeometryAndPatternSize() {
        let plain = ChatScreenWallpaper.make(.plain, background: white, isDark: false, pattern: { _ in "" })
        let value = plain.value(NSRect(x: -280, y: -60, width: 1080, height: 760))
        XCTAssertEqual(field(value, "x")?.asDouble, -280)
        XCTAssertEqual(field(value, "y")?.asDouble, -60)
        XCTAssertEqual(field(value, "w")?.asDouble, 1080)
        XCTAssertEqual(field(value, "h")?.asDouble, 760)
        XCTAssertEqual(field(value, "patternSize"), .null)
        let image = NSImage(size: NSSize(width: 100, height: 200))
        let patterned = ChatScreenWallpaper.make(.background(image: image, intensity: 50, colors: [red, blue], rotation: nil, metadata: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertEqual(field(patterned.value(.zero), "patternSize"), .list([.double(100), .double(200)]))
    }

    func testWallpaperImagesNameEachImageOnce() {
        let images = ChatScreenWallpaperImages()
        let first = NSImage(size: NSSize(width: 2, height: 2))
        let name = images.name(for: first)
        XCTAssertTrue(images.handles(name))
        XCTAssertEqual(images.name(for: first), name)
        XCTAssertNotEqual(images.name(for: NSImage(size: NSSize(width: 2, height: 2))), name)
        XCTAssertFalse(images.handles("chatHeaderCluster:1"))
    }

    func testRootGeometryCoversScreenAndWallpaper() {
        let geometry = ChatScreenLoomHost.Geometry(screen: NSRect(x: 0, y: 0, width: 800, height: 700), wallpaper: NSRect(x: -280, y: -60, width: 1080, height: 760))
        XCTAssertEqual(geometry.root, NSRect(x: -280, y: -60, width: 1080, height: 760))
        let value = ChatScreenLoomHost.layoutValue(geometry)
        XCTAssertEqual(field(value, "x")?.asDouble, 280)
        XCTAssertEqual(field(value, "y")?.asDouble, 60)
        XCTAssertEqual(field(value, "sw")?.asDouble, 800)
        XCTAssertEqual(field(value, "sh")?.asDouble, 700)
    }

    func testSlotViewPassesEmptyPointsThrough() {
        let root = ChatScreenLoomRootView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let slot = ChatScreenSlotView(slot: .overlay)
        slot.frame = NSRect(x: 0, y: 0, width: 200, height: 200)
        root.addSubview(slot)
        XCTAssertFalse(slot.layer?.masksToBounds ?? true)
        XCTAssertNil(slot.hitTest(NSPoint(x: 50, y: 50)))
        let child = NSView(frame: NSRect(x: 10, y: 10, width: 40, height: 40))
        slot.addSubview(child)
        XCTAssertTrue(slot.hitTest(NSPoint(x: 20, y: 20)) === child)
        XCTAssertNil(slot.hitTest(NSPoint(x: 150, y: 150)))
    }

    func testChromeMountsDirectlyAndKeepsItsResponderAndPaintOrder() {
        let owner = View(frame: NSMakeRect(0, 0, 200, 200))
        let root = ChatScreenLoomRootView(frame: owner.bounds)
        let loom = NSView(frame: root.bounds)
        let chrome = ChatScreenChromeView()
        let slots = ChatScreenSlots(chrome: chrome)
        owner.addSubview(root)
        root.addSubview(loom)

        slots.ensure(in: loom, rect: loom.bounds)

        XCTAssertTrue(chrome.superview === loom)
        XCTAssertTrue(chrome.nextResponder === owner)
        XCTAssertTrue(loom.subviews[1] === chrome)
        XCTAssertTrue(loom.subviews[0] === slots.view(.history))
        XCTAssertTrue(loom.subviews[2] === slots.view(.monoforum))
        XCTAssertNil(chrome.hitTest(NSMakePoint(45, 45)))
    }

    func testEnsurePreservesRenderedSlotAcrossResizeAndReattachment() throws {
        let slots = ChatScreenSlots(chrome: nil)
        let document = try LoomCompiler.compile("""
            state width = 300
            ZStack(alignment: .topLeading) { Media("screen:input").frame(width: width - 16, height: 360).margin(leading: 8, top: 6) }
            """)
        let input = try XCTUnwrap(slots.view(.input))
        for width: CGFloat in [300, 420] {
            let frame = NSMakeRect(0, 0, width, 400)
            let loom = LoomView(document: document, frame: frame, media: { element, _ in
                slots.byMedia[element.style.image]
            }, trust: .app)
            loom.runtime.set("width", .double(Double(width)))
            loom.updateNow()
            XCTAssertTrue(input.isDescendant(of: loom))
            let rendered = NSMakeRect(8, 6, width - 16, 360)
            XCTAssertEqual(input.frame, rendered)
            slots.ensure(in: loom, rect: frame)
            XCTAssertEqual(input.frame, rendered)
        }
    }

    func testLayoutUsesEnvironmentOverrideAndFallsBackAfterRemoval() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let compiler = LoomCompilation.compile
        defer { LoomCompilation.compile = compiler }
        LoomCompilation.compile = { text, prelude, libraries, trust in
            try LoomCompiler.compileWithSourceMap(text, prelude: prelude, libraries: libraries, trust: trust)
        }
        let environment = LoomUIEnvironment(overrides: directory) { LoomUIContext(theme: .light, localize: { $0 }) }
        let id = "chat.screen.layout"
        let source = """
            state g = nil
            on update(value) { g = value }
            ZStack(alignment: .topLeading) { Rect().frame(width: g.w, height: 7).id("history") }
            """
        try environment.resolver.writeOverride(id: id, source: source)
        let layout = try XCTUnwrap(ChatLoomSlotLayout(screenID: id, environment: environment))
        func history() throws -> NSRect {
            return try XCTUnwrap(layout.resolve(input: .record(["w": .int(80), "h": .int(40), "tolerance": .int(0)]), size: CGSize(width: 80, height: 40)) { $0["history"] })
        }
        XCTAssertEqual(try history().height, 7)
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.flush()
        let removed = expectation(description: "Layout reloads the bundled document")
        layout.onChange = { removed.fulfill() }
        try environment.resolver.removeOverride(id: id)
        watcher.flush()
        wait(for: [removed], timeout: 3)
        XCTAssertEqual(try history().height, 40)
    }

    func testHistoryInsetTracksRenderedComposerTop() {
        for (height, expected): (CGFloat, CGFloat) in [(12 + 40, 60), (8 + 36, 52), (8 + 96, 112)] {
            XCTAssertEqual(ChatHistoryBottomRowItem.bottomInset(showsInput: true, inputTop: height), expected)
        }
        XCTAssertEqual(ChatHistoryBottomRowItem.bottomInset(showsInput: false, inputTop: 44), 12)
    }

    func testLayoutRuntimeMatchesLegacyFormulas() throws {
        let layout = try XCTUnwrap(ChatScreenLoomLayout())
        let input = ChatScreenLoomLayout.Input(width: 800, height: 700, tolerance: 0, inputHeight: 52, themeSelector: false, overflow: 0, barHeight: 62, headerHeight: 44, inset: 0, windowHeight: 760, shadowX: -280, shadowWidth: 1080, selection: 0, navInputHeight: 52, scrollerHidden: false, scrollerBadge: true, mentions: .init(on: true, badge: false), reactions: .init(on: false, badge: false), pollVotes: .init(on: false, badge: false), progress: true, progressDx: 0)
        let frames = try XCTUnwrap(layout.frames(input))
        XCTAssertEqual(frames.history, NSRect(x: 0, y: 0, width: 800, height: 700))
        XCTAssertEqual(frames.input, NSRect(x: 0, y: 648, width: 800, height: 52))
        XCTAssertEqual(frames.wallpaper, NSRect(x: -280, y: -60, width: 1080, height: 760))
        XCTAssertEqual(frames.scroller, NSRect(x: 736, y: 578, width: 64, height: 64))
        XCTAssertEqual(frames.mentions, NSRect(x: 736, y: 522, width: 64, height: 64))
        XCTAssertNil(frames.reactions)
        XCTAssertEqual(frames.progress, NSRect(x: 385, y: 309, width: 30, height: 30))
        XCTAssertEqual(frames.edgeTop, NSRect(x: -280, y: -100, width: 1080, height: 62 + 44 + 24 + 100))
        XCTAssertEqual(frames.edgeBottom, NSRect(x: -280, y: 624, width: 1080, height: 960))
    }

    func testScreenLayoutCachesRepeatedInputAndUpdatesOnChange() throws {
        let layout = try XCTUnwrap(ChatScreenLoomLayout())
        let base = ChatScreenLoomLayout.Input(width: 800, height: 700, tolerance: 0, inputHeight: 52, themeSelector: false, overflow: 0, barHeight: 62, headerHeight: 44, inset: 0, windowHeight: 760, shadowX: -280, shadowWidth: 1080, selection: 0, navInputHeight: 52, scrollerHidden: false, scrollerBadge: true, mentions: .init(on: true, badge: false), reactions: .init(on: false, badge: false), pollVotes: .init(on: false, badge: false), progress: true, progressDx: 0)
        guard case let .record(record) = base.value else {
            return XCTFail("Expected a LoomRecord")
        }
        XCTAssertEqual(record.count, 24)
        XCTAssertEqual(record["w"], .double(800))
        XCTAssertEqual(record["h"], .double(700))
        XCTAssertEqual(record["mentions"], .bool(true))
        XCTAssertEqual(record["reactions"], .bool(false))
        XCTAssertEqual(record["progress"], .bool(true))

        let first = try XCTUnwrap(layout.frames(base))
        let cached = try XCTUnwrap(layout.frames(base))
        XCTAssertEqual(first, cached)

        var updated = base
        updated.width = 920
        updated.reactions = .init(on: true, badge: true)
        updated.pollVotes = .init(on: true, badge: false)
        updated.progress = false
        let next = try XCTUnwrap(layout.frames(updated))
        XCTAssertNotEqual(first, next)
        XCTAssertEqual(next.history.width, 920)
        XCTAssertNotNil(next.reactions)
        XCTAssertNotNil(next.pollVotes)
        XCTAssertNil(next.progress)
        XCTAssertEqual(next, try XCTUnwrap(layout.frames(updated)))
    }

    func testEdgeGradientMatchesEdgeEffectView() {
        let rect = NSRect(x: -10, y: -100, width: 820, height: 230)
        let blur = EdgeEffectView.Blur(rect: NSRect(x: -10, y: -100, width: 820, height: 216), edgeSize: 80)
        let edge = ChatScreenEdge.make(id: "top", color: white, alpha: 0.6, edge: .bottom, edgeSize: 60, rect: rect, blur: blur, horizontalFade: 0)
        XCTAssertEqual(edge.colors.count, 33)
        XCTAssertEqual(edge.stops.count, 33)
        XCTAssertEqual(edge.stops.first ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(edge.stops.last ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(edge.fadeHeight, 60, accuracy: 0.0001)
        XCTAssertEqual(edge.solid, white.withAlphaComponent(0.6).loomSRGBHex)
        XCTAssertEqual(edge.colors[0], white.withAlphaComponent(0.6).loomSRGBHex)
        XCTAssertEqual(edge.colors.last, white.withAlphaComponent(0).loomSRGBHex)
        let short = ChatScreenEdge.make(id: "top", color: white, alpha: 0.6, edge: .bottom, edgeSize: 60, rect: NSRect(x: 0, y: 0, width: 100, height: 40), blur: nil, horizontalFade: 0)
        XCTAssertEqual(short.fadeHeight, 40, accuracy: 0.0001)
        XCTAssertTrue(edge.fadesDown)
        XCTAssertEqual(edge.blur, NSRect(x: 0, y: 0, width: 820, height: 216))
        XCTAssertEqual(edge.blurEdgeSize, 80)
        XCTAssertEqual(edge.blurRadius, 1)
        XCTAssertNil(edge.horizontal)
        let bottom = ChatScreenEdge.make(id: "bottom", color: white, alpha: 0.6, edge: .top, edgeSize: 60, rect: rect, blur: nil, horizontalFade: 60 / 820)
        XCTAssertFalse(bottom.fadesDown)
        XCTAssertNil(bottom.blur)
        XCTAssertEqual(bottom.horizontal?.colors.count, 27)
        XCTAssertEqual(bottom.horizontal?.stops[13] ?? 0, Double(1 - 60.0 / 820.0), accuracy: 0.0001)
        let value = bottom.value(motion: .immediate)
        XCTAssertEqual(field(value, "sy")?.asDouble, 1)
        XCTAssertEqual(field(value, "ey")?.asDouble, 0)
        XCTAssertEqual(field(value, "fade")?.asString, "top")
    }

    func testToastSizeFollowsChatToasterView() {
        let text = ChatScreenText(text: "Copied", size: 13, weight: "regular", color: white, frame: NSRect(x: 0, y: 0, width: 50, height: 16), lines: 3, center: true)
        XCTAssertEqual(ChatScreenOverlays.toastSize(text, maxWidth: 400), NSSize(width: 86, height: 36))
        let tall = ChatScreenText(text: "Long", size: 13, weight: "regular", color: white, frame: NSRect(x: 0, y: 0, width: 500, height: 48), lines: 3, center: true)
        XCTAssertEqual(ChatScreenOverlays.toastSize(tall, maxWidth: 400), NSSize(width: 400, height: 64))
    }

    func testPressTransformScalesAboutThePanelCentre() {
        let center = CGPoint(x: 100, y: 100)
        let anchor = CGPoint(x: 90, y: 95)
        let t = ChatScreenChromeView.pressTransform(center: center, anchor: anchor, scale: 1.03)
        let apply: (CGPoint) -> CGPoint = { p in CGPoint(x: p.x * t.m11 + p.y * t.m21 + t.m41, y: p.x * t.m12 + p.y * t.m22 + t.m42) }
        let fixed = apply(CGPoint(x: center.x - anchor.x, y: center.y - anchor.y))
        XCTAssertEqual(fixed.x, 10, accuracy: 0.0001)
        XCTAssertEqual(fixed.y, 5, accuracy: 0.0001)
        let origin = apply(.zero)
        XCTAssertEqual(origin.x, 10 - 10 * 1.03, accuracy: 0.0001)
        XCTAssertEqual(origin.y, 5 - 5 * 1.03, accuracy: 0.0001)
    }
}

