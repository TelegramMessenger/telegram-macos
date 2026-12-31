import ChatModeTypes
import Foundation
import InputDataUI
import XCTest
import ChatCore
import LoomCore
import LoomCompiler; import LoomTelegram
import LoomSignalBridge
import LoomUI
import PlatformServices
import Colors; import FoundationUtils
@testable import ChatInputPanel
@testable import ChatUI

final class ChatScreenLoomTests: XCTestCase {
    private func field(_ value: Value, _ key: String) -> Value? { if case let .record(record) = value { record[key] } else { nil } }
    private let white = PlatformColor(red: 1, green: 1, blue: 1, alpha: 1), red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 0.5), blue = PlatformColor(red: 0, green: 0, blue: 1, alpha: 1)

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
        let owner = LoomHostView(frame: NSMakeRect(0, 0, 470, 430))
        let tapDoc = try LoomCompiler.compile("Rect().frame(width: 90, height: 100).onTap { emit(\"tap\") }.accessibility(\"Item\", role: \"button\")")
        let slots = ChatScreenSlots(), root = try chatScreenSlotRoot(owner.bounds, slots: slots)
        owner.addSubview(root); slots.ensure(in: root)

        let historyFrame = NSMakeRect(0, 12, 470, 418), history = ChatLoomHistoryModel(); history.view.frame = historyFrame
        let floating = LoomHostView(frame: .zero); floating.isEventLess = true
        let avatar = LoomPlatformView(frame: NSMakeRect(12, 12, 32, 32)); floating.addSubview(avatar)
        let inputFrame = NSMakeRect(15, 270, 90, 60), headerFrame = NSMakeRect(120, 8, 80, 60), popupFrame = NSMakeRect(220, 74, 90, 60)
        let input = LoomView(document: tapDoc, frame: inputFrame)
        let header = LoomView(document: tapDoc, frame: headerFrame), popup = LoomView(document: tapDoc, frame: popupFrame)
        header.backgroundToken = "clear"; header.hitTestRegions = [NSMakeRect(0, 0, 80, 60)]; popup.backgroundToken = "clear"
        let lower = LoomView(document: tapDoc, frame: inputFrame), upper = LoomView(document: tapDoc, frame: inputFrame)

        slots.mount(LoomSplitSlot(upper), slot: .overlay)
        slots.mount(LoomSplitSlot(lower), slot: .overlay, below: true, relativeTo: ObjectIdentifier(upper))
        for view in [header, popup] { slots.mount(LoomSplitSlot(view), slot: .header) }
        slots.mount(LoomSplitSlot(input), slot: .input)
        slots.mount(LoomSplitSlot(history.view), slot: .history); slots.mount(LoomViewSlot(floating), slot: .history, placement: .fill)
        [root, input, header, popup, lower, upper].forEach { $0.updateNow() }

        let expected: [LoomPlatformView] = [history.view, floating, input, header, popup, lower, upper]
        XCTAssertEqual(root.subviews.filter(expected.contains), expected)
        let window = TestWindow.hosting(owner); defer { window.close() }
        #if canImport(AppKit)
        XCTAssertEqual((root.accessibilityChildren() ?? []).compactMap { $0 as? LoomPlatformView }, [header, popup, history.view, floating, input, lower, upper])
        #endif
        XCTAssertEqual(expected.map { $0.layer?.zPosition ?? 0 }, [-1, -1] + Array(repeating: 0, count: expected.count - 2))
        XCTAssertTrue(expected.allSatisfy { $0.nextResponder === root })
        for slot: ChatScreenSlot in [.history, .input, .header, .overlay] { XCTAssertNil(slots.control(named: slot.media)) }
        XCTAssertTrue(history.frame == historyFrame && history.view.frame == historyFrame && floating.frame == root.bounds)
        XCTAssertTrue(input.frame == inputFrame && header.frame == headerFrame && popup.frame == popupFrame)
        XCTAssertTrue(slots.covers(NSPoint(x: 150, y: 40)) && !slots.covers(NSPoint(x: 30, y: 30)) && !slots.covers(NSPoint(x: 380, y: 220)))
        let photo = LoomView(document: tapDoc, frame: NSMakeRect(340, 140, 36, 36)), onPhoto = NSPoint(x: 350, y: 150)
        root.addSubview(photo); photo.updateNow()
        XCTAssertTrue(slots.covers(onPhoto))
        Hosts.current.sink(photo)
        XCTAssertTrue(!slots.covers(onPhoto) && root.hitTest(onPhoto) === photo)
        photo.removeFromSuperview()
        XCTAssertTrue(root.hitTest(NSPoint(x: 300, y: 5)) == nil && root.hitTest(NSPoint(x: 30, y: 30)) === avatar)
        XCTAssertTrue(root.hitTest(NSPoint(x: 380, y: 220)) === history.view)
        XCTAssertTrue(root.hitTest(NSPoint(x: 150, y: 40)) === header && root.hitTest(NSPoint(x: 250, y: 100)) === popup && root.hitTest(NSPoint(x: 50, y: 300)) === upper)

        root.setFrameSize(NSSize(width: 500, height: 440))
        _ = root.handle("open", [.double(500), .double(440), .record(["colors": .list([])])]); root.updateNow()
        XCTAssertTrue(slots.viewportFrame == NSMakeRect(0, 0, 500, 440) && floating.frame == slots.viewportFrame)
        XCTAssertTrue(history.frame == historyFrame && header.frame == headerFrame && upper.frame == inputFrame)

        popup.removeFromSuperview(); upper.removeFromSuperview()
        XCTAssertTrue(!slots.contains(ObjectIdentifier(upper)) && root.hitTest(NSPoint(x: 50, y: 300)) === lower)
        lower.removeFromSuperview(); XCTAssertTrue(root.hitTest(NSPoint(x: 50, y: 300)) === input)
    }

    func testTheDocumentPlacesTopicsAndTheThemeSelectorAndReportsTheirSizes() throws {
        let slots = ChatScreenSlots(), bounds = NSMakeRect(0, 0, 600, 700), root = try chatScreenSlotRoot(bounds, slots: slots)
        slots.ensure(in: root)
        let layout = try XCTUnwrap(ChatScreenLoomLayout(view: root)), document = try LoomCompiler.compile("Rect().fillWidth().fillHeight()")
        var facts = screenFacts; facts.w = 600
        func place(_ duration: Double = 0) throws {
            _ = try XCTUnwrap(layout.request("place", [facts.loomValue, .record([:]), ["duration": .double(duration), "curve": "easeOut"]])); root.updateNow()
        }
        func column() -> NSRect? { root.element(id: "screen.topics").map { root.rect(of: $0) } }
        let selector = LoomViewSlot(LoomView(document: document, frame: .zero))
        _ = layout.request("topics", [.record(["layout": "vertical"])])
        slots.show(selector, slot: .overlay, as: .selector); try place()
        XCTAssertEqual(column(), NSMakeRect(12, 62, 80, 628))
        XCTAssertEqual(selector.view.frame, NSMakeRect(0, 470, 600, 230))
        slots.show(nil, slot: .overlay, as: .selector); try place(0.2)
        XCTAssertEqual(column(), NSMakeRect(12, 62, 80, 576))
        _ = layout.request("topics", [.record([:])]); try place()
        XCTAssertTrue(column() == nil && !slots.contains(ObjectIdentifier(selector.view)))
    }

    private var screenFacts: ChatScreenFacts {
        ChatScreenFacts(w: 800, h: 700, windowHeight: 760, shadowX: -280, shadowWidth: 1080, overflow: 0, barHeight: 62, inset: 0, border: 1, panels: [], animated: false, inputHeight: 52, selecting: false, assistant: false, recording: false, blur: true, serviceBlur: false)
    }

    func testScreenPlanReplaysPanelsResizeAndCounters() throws {
        let layout = try XCTUnwrap(ChatScreenLoomLayout())
        var facts = screenFacts; facts.panels = [["key": "p", "kind": "pinned"]]
        func badges(_ mentions: Int32 = 0, reactions: Int32 = 0, pollVotes: Int32 = 0) {
            _ = layout.request("unread", [ChatUnreadCounts(mentions: mentions, reactions: reactions, pollVotes: pollVotes).loomValue])
        }
        badges(1)
        func plan() throws -> LoomRecord { try XCTUnwrap(layout.request("resolve", [facts.loomValue, .record([:])])) }
        func nav(_ plan: LoomRecord) -> [Value] { field(plan["chrome"] ?? .null, "nav")?.asList ?? [] }
        let first = try plan()
        XCTAssertEqual([first.number("content"), first.number("stick"), first.rect("header")?.maxY], [102, 112, 102])
        XCTAssertEqual(field(first["chrome"] ?? .null, "area"), ["w": 800.0, "top": 102.0, "overflow": 0.0])
        facts.w = 480; facts.panels = [["key": "p", "kind": "pinned"], ["key": "b", "kind": "botmanager"]]; badges(reactions: 2, pollVotes: 1)
        let narrow = try plan()
        XCTAssertEqual([narrow.number("content"), narrow.rect("input")?.width, narrow.rect("header")?.height], [142, 480, 80])
        XCTAssertEqual(nav(narrow).map { field($0, "id") }, [.string("reactions"), .string("pollVotes")])
        facts.w = 800; facts.panels = [["key": "p", "kind": "pinned"]]; badges(1)
        XCTAssertEqual(try plan(), first)
        facts.inputHeight = 112
        XCTAssertEqual(try field(XCTUnwrap(nav(plan()).first), "y")?.asDouble, try field(XCTUnwrap(nav(first).first), "y")?.asDouble.map { $0 - 60 })
        facts.inputHeight = 52; facts.overflow = 52; let shifted = try plan()
        XCTAssertTrue(shifted.rect("bar")?.minY == 52 && shifted.rect("header")?.minY == 114 && shifted.number("content") == 154 && shifted.number("stick") == 164 && shifted.rect("input") == first.rect("input") && shifted.rect("wallpaper") == first.rect("wallpaper") && nav(shifted) == nav(first))
        XCTAssertEqual(try LoomScreenSource.bundled(id: "chat.screen", bundle: ChatUIResources.bundle).bundledDocument().meta["extendsBehindNavigationHeaders"], .bool(true))
    }
}

func chatScreenSlotRoot(_ frame: NSRect, slots: ChatScreenSlots) throws -> LoomView {
    var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = LoomTelegramLibraries.registry()
    for name in context.libraries.unimplemented where context.libraries.function(name, kind: .source) != nil { context.libraries.implementSource(name) { _, _, _ in {} } }
    let root = LoomView(document: try LoomScreenSource.bundled(id: "chat.screen", bundle: ChatUIResources.bundle).bundledDocument(), context: context, frame: frame, trust: .app)
    root.backgroundToken = "clear"; root.passesThroughUnpainted = true
    root.media = { [slots] element, _ in slots.control(named: element.style.image) }
    _ = root.handle("open", [.double(frame.width), .double(frame.height), .record(["colors": .list([])])])
    return root
}
