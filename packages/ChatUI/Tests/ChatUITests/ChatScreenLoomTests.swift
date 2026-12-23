import ChatModeTypes
import InputDataUI
import AppKit
import XCTest
import ChatCore
import LoomCore
import LoomCompiler
import LoomUI
import LoomAppKit; import Colors; import FoundationUtils
@testable import ChatInputPanel
@testable import ChatUI

final class ChatScreenLoomTests: XCTestCase {
    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }
    private let white = PlatformColor(red: 1, green: 1, blue: 1, alpha: 1)
    private let red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 0.5)
    private let blue = PlatformColor(red: 0, green: 0, blue: 1, alpha: 1)

    func testColorHexAndWallpaperModesValuesAndImages() {
        for (c, hex) in [(PlatformColor(red: 1, green: 0, blue: 0.5, alpha: 0.8), "#FF0080CC"), (PlatformColor(red: -0.2, green: 1.5, blue: 0, alpha: 1), "#00FF00FF"), (.white, "#FFFFFFFF"), (.black, "#000000FF"), (.clear, "#00000000"), (PlatformColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1), "#336699FF")] {
            XCTAssertEqual(c.loomSRGBHex, hex); XCTAssertEqual(ChatLoomTextBubble.color(c), hex.lowercased())
        }
        XCTAssertEqual(ChatLoomTextBubble.color(PlatformColor(red: -0.2, green: 1.5, blue: 0, alpha: 1.2)), "#00ff00ff")
        for (c, hex) in [(PlatformColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5), "#33669980"), (PlatformColor(red: -0.1, green: 1.4, blue: 0, alpha: 1), "#00ff00ff"), (.white, "#ffffffff"), (.black, "#000000ff"), (.clear, "#00000000")] {
            XCTAssertEqual(ChatTextSpans.loomColor(c), hex)
        }

        for mode in [TableBackgroundMode.plain, .tiled(image: LoomImage(size: NSSize(width: 4, height: 4)))] {
            let wp = ChatScreenWallpaper.make(mode, background: white, isDark: false, pattern: { _ in XCTFail(); return "" })
            XCTAssertTrue(wp.colors == [white.loomSRGBHex] && wp.pattern == "" && wp.patternSize == nil)
        }
        XCTAssertEqual(ChatScreenWallpaper.make(.color(color: red.cgColor), background: white, isDark: false, pattern: { _ in "" }).colors, [red.withAlphaComponent(1).loomSRGBHex])
        let grad = ChatScreenWallpaper.make(.gradient(colors: [red, blue].map(\.cgColor), rotation: 90), background: white, isDark: true, pattern: { _ in "" })
        XCTAssertTrue(grad.colors == [red.withAlphaComponent(1).loomSRGBHex, blue.loomSRGBHex] && grad.rotation == 90 && grad.invert)

        let img = LoomImage(size: NSSize(width: 480, height: 640)); var requested: LoomImage?
        let tiled = ChatScreenWallpaper.make(.background(image: img, intensity: -40, colors: [red, blue, white].map(\.cgColor), rotation: 30), background: white, isDark: false, pattern: { requested = $0; return "chatScreenWallpaper:7" })
        XCTAssertTrue(requested == img && tiled.pattern == "chatScreenWallpaper:7" && tiled.patternSize == NSSize(width: 480, height: 640) && tiled.intensity == 40 && tiled.rotation == 30 && !tiled.invert)
        let single = ChatScreenWallpaper.make(.background(image: img, intensity: nil, colors: [red].map(\.cgColor), rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertTrue(single.invert && single.intensity == 50)
        let photo = ChatScreenWallpaper.make(.background(image: img, intensity: nil, colors: nil, rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertTrue(photo.colors.isEmpty && !photo.invert)

        let plainVal = ChatScreenWallpaper.make(.plain, background: white, isDark: false, pattern: { _ in "" }).value(NSRect(x: -280, y: -60, width: 1080, height: 760))
        XCTAssertEqual(["x", "y", "w", "h"].map { field(plainVal, $0)?.asDouble }, [-280, -60, 1080, 760])
        XCTAssertEqual(field(plainVal, "patternSize"), .null)
        let pat = ChatScreenWallpaper.make(.background(image: LoomImage(size: NSSize(width: 100, height: 200)), intensity: 50, colors: [red, blue].map(\.cgColor), rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertEqual(field(pat.value(.zero), "patternSize"), .list([.double(100), .double(200)]))

        let images = ChatScreenWallpaperImages(), first = LoomImage(size: NSSize(width: 2, height: 2)), name = images.name(for: first)
        XCTAssertTrue(images.handles(name) && images.name(for: first) == name && images.name(for: LoomImage(size: NSSize(width: 2, height: 2))) != name && !images.handles("chatHeaderCluster:1"))
    }

    func testSlotsMountOrderHitTestingAccessibilityAndViewportTracking() throws {
        let owner = View(frame: NSMakeRect(0, 0, 470, 430))
        let chromeDoc = try LoomCompiler.compile("ZStack(alignment: .topLeading) { Rect().frame(width: 100, height: 100).background(\"#FFFFFF\")\n Rect().frame(width: 25, height: 25).onTap { emit(\"tap\") } }.frame(width: 200, height: 200)")
        let tapDoc = try LoomCompiler.compile("Rect().frame(width: 90, height: 100).onTap { emit(\"tap\") }.accessibility(\"Item\", role: \"button\")")
        let chrome = LoomView(document: chromeDoc, frame: owner.bounds)
        chrome.passesThroughNonInteractive = true
        let slots = ChatScreenSlots(chrome: chrome), root = try chatScreenSlotRoot(owner.bounds, slots: slots)
        owner.addSubview(root); slots.ensure(in: root)

        let historyFrame = NSMakeRect(0, 12, 470, 418), history = ChatLoomHistoryModel(); history.view.frame = historyFrame
        let floating = FlippableView(frame: .zero); floating.isEventLess = true
        let avatar = NSView(frame: NSMakeRect(12, 12, 32, 32)); floating.addSubview(avatar)
        let colFrame = NSMakeRect(12, 120, 80, 100), inputFrame = NSMakeRect(15, 270, 90, 60), headerFrame = NSMakeRect(120, 8, 80, 60), popupFrame = NSMakeRect(220, 74, 90, 60)
        let oldCol = LoomView(document: tapDoc, frame: colFrame), col = LoomView(document: tapDoc, frame: colFrame), input = LoomView(document: tapDoc, frame: inputFrame)
        let header = LoomView(document: tapDoc, frame: headerFrame), popup = LoomView(document: tapDoc, frame: popupFrame)
        header.backgroundToken = "clear"; header.hitTestRegions = [NSMakeRect(0, 0, 80, 60)]; popup.backgroundToken = "clear"
        let lower = LoomView(document: tapDoc, frame: inputFrame), upper = LoomView(document: tapDoc, frame: inputFrame)

        slots.mount(LoomSplitSlot(upper), slot: .overlay)
        slots.mount(LoomSplitSlot(lower), slot: .overlay, below: true, relativeTo: ObjectIdentifier(upper))
        for view in [header, popup] { slots.mount(LoomSplitSlot(view), slot: .header) }
        slots.mount(LoomSplitSlot(input), slot: .input)
        for view in [oldCol, col] { slots.mount(LoomSplitSlot(view), slot: .monoforum) }
        slots.mount(LoomSplitSlot(history.view), slot: .history); slots.mount(LoomViewSlot(floating), slot: .history, placement: .fill)
        [root, chrome, oldCol, col, input, header, popup, lower, upper].forEach { $0.updateNow() }

        let expected: [NSView] = [history.view, floating, chrome, oldCol, col, input, header, popup, lower, upper]
        XCTAssertEqual(Array(root.subviews.prefix(expected.count)), expected)
        XCTAssertEqual(slots.accessibleControls.map(\.view), expected)
        XCTAssertTrue(expected.allSatisfy { $0.nextResponder === root } && slots.control(named: ChatScreenSlot.chrome.media)?.view === chrome)
        for slot: ChatScreenSlot in [.history, .monoforum, .input, .header, .overlay] { XCTAssertNil(slots.control(named: slot.media)) }
        XCTAssertTrue(history.frame == historyFrame && history.view.frame == historyFrame && floating.frame == root.bounds && chrome.frame == root.bounds)
        XCTAssertTrue([oldCol, col].allSatisfy { $0.frame == colFrame } && input.frame == inputFrame && header.frame == headerFrame && popup.frame == popupFrame)
        XCTAssertTrue(chrome.hitTest(NSPoint(x: 10, y: 10)) === chrome && chrome.hitTest(NSPoint(x: 75, y: 65)) == nil)
        XCTAssertTrue(root.hitTest(NSPoint(x: 10, y: 10)) === chrome && root.hitTest(NSPoint(x: 300, y: 5)) == nil && root.hitTest(NSPoint(x: 30, y: 30)) === avatar)
        XCTAssertTrue(root.hitTest(NSPoint(x: 380, y: 220)) === history.view && root.hitTest(NSPoint(x: 60, y: 170)) === col)
        XCTAssertTrue(root.hitTest(NSPoint(x: 150, y: 40)) === header && root.hitTest(NSPoint(x: 250, y: 100)) === popup && root.hitTest(NSPoint(x: 50, y: 300)) === upper)

        root.setFrameSize(NSSize(width: 500, height: 440))
        _ = root.handle("open", [.double(500), .double(440), .record(["colors": .list([])])]); root.updateNow()
        XCTAssertTrue(slots.viewportFrame == NSMakeRect(0, 0, 500, 440) && floating.frame == slots.viewportFrame && chrome.frame == slots.viewportFrame)
        XCTAssertTrue(history.frame == historyFrame && header.frame == headerFrame && upper.frame == inputFrame)

        oldCol.removeFromSuperview(); popup.removeFromSuperview(); upper.removeFromSuperview()
        XCTAssertTrue(!slots.contains(ObjectIdentifier(oldCol)) && slots.contains(ObjectIdentifier(col)) && !slots.contains(ObjectIdentifier(upper)) && root.hitTest(NSPoint(x: 50, y: 300)) === lower)
        lower.removeFromSuperview(); XCTAssertTrue(root.hitTest(NSPoint(x: 50, y: 300)) === input)
    }

    func testTheDocumentPlacesTopicsAndTheThemeSelectorAndReportsTheirSizes() throws {
        let slots = ChatScreenSlots(chrome: nil), bounds = NSMakeRect(0, 0, 600, 700), root = try chatScreenSlotRoot(bounds, slots: slots)
        slots.ensure(in: root)
        let layout = try XCTUnwrap(ChatScreenLoomLayout(view: root)), document = try LoomCompiler.compile("Rect().fillWidth().fillHeight()")
        var facts = screenFacts; facts.w = 600; facts.vertical = true; facts.themeSelector = true
        func place(_ duration: Double = 0) throws {
            _ = try XCTUnwrap(layout.request("place", [facts.loomValue, .null, .double(duration), "easeOut"])); root.updateNow()
        }
        let topics = LoomViewSlot(LoomView(document: document, frame: .zero)), selector = LoomViewSlot(LoomView(document: document, frame: .zero))
        var sizes: [CGSize] = []
        topics.onUpdate = { sizes.append($0.frame.size) }
        try place()
        slots.mount(topics, slot: .monoforum, placement: .topics); slots.mount(selector, slot: .overlay, placement: .selector)
        XCTAssertTrue(topics.view.frame == NSMakeRect(12, 62, 80, 628) && sizes.last == CGSize(width: 80, height: 628))
        XCTAssertEqual(selector.view.frame, NSMakeRect(0, 470, 600, 230))
        facts.themeSelector = false; try place(0.2)
        XCTAssertTrue(topics.view.frame == NSMakeRect(12, 62, 80, 576) && sizes.last == CGSize(width: 80, height: 576))
        facts.vertical = false; try place()
        slots.unmount(topics, animated: false)
        XCTAssertTrue(topics.view.superview == nil && !slots.contains(ObjectIdentifier(topics.view)) && slots.contains(ObjectIdentifier(selector.view)))
    }

    private var screenFacts: ChatScreenFacts {
        ChatScreenFacts(w: 800, h: 700, windowHeight: 760, shadowX: -280, shadowWidth: 1080, overflow: 0, barHeight: 62, headerHeight: 0, inset: 0, pinHeight: 0, minimumSearch: 0, inputHeight: 52, chipsHeight: 0, themeSelector: false, hasHistory: true, vertical: false, pinInline: false, search: false, composer: true, selecting: false, assistant: false, recording: false, blur: true, serviceBlur: false, scrollerBadge: 0, mentions: 0, reactions: 0, pollVotes: 0)
    }

    func testScreenPlanReplaysPanelsResizeAndCounters() throws {
        let layout = try XCTUnwrap(ChatScreenLoomLayout())
        var facts = screenFacts; facts.headerHeight = 44; facts.mentions = 1
        func plan() throws -> LoomRecord { try XCTUnwrap(layout.request("resolve", [facts.loomValue, .null])) }
        func nav(_ plan: LoomRecord) -> [Value] { field(plan["chrome"] ?? .null, "nav")?.asList ?? [] }
        let first = try plan()
        XCTAssertEqual([first.number("content"), first.number("stick"), first.rect("header")?.maxY], [106, 116, 106])
        XCTAssertEqual(field(first["chrome"] ?? .null, "area"), ["w": 800.0, "top": 106.0, "overflow": 0.0])
        facts.w = 480; facts.headerHeight = 88; facts.mentions = 0; facts.reactions = 2; facts.pollVotes = 1
        let narrow = try plan()
        XCTAssertEqual([narrow.number("content"), narrow.rect("history")?.width, narrow.rect("header")?.height], [150, 480, 88])
        XCTAssertEqual(nav(narrow).map { field($0, "id") }, [.string("reactions"), .string("pollVotes")])
        facts.w = 800; facts.headerHeight = 44; facts.mentions = 1; facts.reactions = 0; facts.pollVotes = 0
        XCTAssertEqual(try plan(), first)
        facts.inputHeight = 112
        XCTAssertEqual(try field(XCTUnwrap(nav(plan()).first), "y")?.asDouble, try field(XCTUnwrap(nav(first).first), "y")?.asDouble.map { $0 - 60 })
    }
}

func chatScreenSlotRoot(_ frame: NSRect, slots: ChatScreenSlots) throws -> LoomView {
    let resources = try XCTUnwrap(Bundle(for: ChatScreenLoomTests.self).resourceURL)
    let bundle = try XCTUnwrap(Bundle(url: resources.appendingPathComponent("ChatUI_ChatUI.bundle")))
    let root = LoomView(document: try LoomScreenSource.bundled(id: "chat.screen", bundle: bundle).bundledDocument(), frame: frame)
    root.backgroundToken = "clear"; root.passesThroughUnpainted = true
    root.media = { [slots] element, _ in slots.control(named: element.style.image) }
    _ = root.handle("open", [.double(frame.width), .double(frame.height), .record(["colors": .list([])])])
    return root
}
