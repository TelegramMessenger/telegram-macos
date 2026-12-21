import InputDataUI
import AppKit
import XCTest
import ChatCore
import LoomCore
import LoomCompiler
import LoomUI
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
@testable import ChatInputPanel
@testable import ChatUI

final class ChatScreenLoomTests: XCTestCase {
    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }
    private let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)
    private let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    func testColorHexAndWallpaperModesValuesAndImages() {
        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        for (c, hex) in [(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8), "#FF0080CC"), (NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1), "#00FF00FF"), (.white, "#FFFFFFFF"), (.black, "#000000FF"), (.clear, "#00000000"), (NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), "#336699FF")] {
            XCTAssertEqual(c.loomSRGBHex, hex); XCTAssertEqual(ChatLoomTextBubble.color(c), hex.lowercased())
        }
        XCTAssertEqual(ChatLoomTextBubble.color(NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1.2)), "#00ff00ff")
        XCTAssertEqual(ChatLoomTextBubble.color(pattern), "text")
        for (c, hex) in [(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.5), "#33669980"), (NSColor(deviceRed: -0.1, green: 1.4, blue: 0, alpha: 1), "#00ff00ff"), (.white, "#ffffffff"), (.black, "#000000ff"), (.clear, "#00000000"), (pattern, "text")] {
            XCTAssertEqual(ChatInputAccessoryLoomContent.color(c), hex)
        }

        for mode in [TableBackgroundMode.plain, .tiled(image: NSImage(size: NSSize(width: 4, height: 4)))] {
            let wp = ChatScreenWallpaper.make(mode, background: white, isDark: false, pattern: { _ in XCTFail(); return "" })
            XCTAssertTrue(wp.colors == [white.loomSRGBHex] && wp.pattern == "" && wp.patternSize == nil)
        }
        XCTAssertEqual(ChatScreenWallpaper.make(.color(color: red), background: white, isDark: false, pattern: { _ in "" }).colors, [red.withAlphaComponent(1).loomSRGBHex])
        let grad = ChatScreenWallpaper.make(.gradient(colors: [red, blue], rotation: 90), background: white, isDark: true, pattern: { _ in "" })
        XCTAssertTrue(grad.colors == [red.withAlphaComponent(1).loomSRGBHex, blue.loomSRGBHex] && grad.rotation == 90 && grad.invert)

        let img = NSImage(size: NSSize(width: 480, height: 640)); var requested: NSImage?
        let tiled = ChatScreenWallpaper.make(.background(image: img, intensity: -40, colors: [red, blue, white], rotation: 30), background: white, isDark: false, pattern: { requested = $0; return "chatScreenWallpaper:7" })
        XCTAssertTrue(requested === img && tiled.pattern == "chatScreenWallpaper:7" && tiled.patternSize == NSSize(width: 480, height: 640) && tiled.intensity == 40 && tiled.rotation == 30 && !tiled.invert)
        let single = ChatScreenWallpaper.make(.background(image: img, intensity: nil, colors: [red], rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertTrue(single.invert && single.intensity == 50)
        let photo = ChatScreenWallpaper.make(.background(image: img, intensity: nil, colors: nil, rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertTrue(photo.colors.isEmpty && !photo.invert)

        let plainVal = ChatScreenWallpaper.make(.plain, background: white, isDark: false, pattern: { _ in "" }).value(NSRect(x: -280, y: -60, width: 1080, height: 760))
        XCTAssertEqual(["x", "y", "w", "h"].map { field(plainVal, $0)?.asDouble }, [-280, -60, 1080, 760])
        XCTAssertEqual(field(plainVal, "patternSize"), .null)
        let pat = ChatScreenWallpaper.make(.background(image: NSImage(size: NSSize(width: 100, height: 200)), intensity: 50, colors: [red, blue], rotation: nil), background: white, isDark: false, pattern: { _ in "p" })
        XCTAssertEqual(field(pat.value(.zero), "patternSize"), .list([.double(100), .double(200)]))

        let images = ChatScreenWallpaperImages(), first = NSImage(size: NSSize(width: 2, height: 2)), name = images.name(for: first)
        XCTAssertTrue(images.handles(name) && images.name(for: first) == name && images.name(for: NSImage(size: NSSize(width: 2, height: 2))) != name && !images.handles("chatHeaderCluster:1"))
    }

    func testSlotsMountOrderHitTestingAccessibilityAndViewportTracking() throws {
        let owner = View(frame: NSMakeRect(0, 0, 470, 430))
        let chromeDoc = try LoomCompiler.compile("ZStack(alignment: .topLeading) { Rect().frame(width: 100, height: 100).background(\"#FFFFFF\")\n Rect().frame(width: 25, height: 25).onTap { emit(\"tap\") } }.frame(width: 200, height: 200)")
        let tapDoc = try LoomCompiler.compile("Rect().frame(width: 90, height: 100).onTap { emit(\"tap\") }.accessibility(\"Item\", role: \"button\")")
        let chrome = LoomView(document: chromeDoc, frame: owner.bounds)
        chrome.passesThroughNonInteractive = true; chrome.bypassesLoomParentResponder = true
        let slots = ChatScreenSlots(chrome: chrome), root = try chatScreenSlotRoot(owner.bounds, slots: slots)
        owner.addSubview(root); slots.ensure(in: root, rect: NSMakeRect(30, 20, 400, 350))

        let historyFrame = NSMakeRect(0, 12, 400, 338), history = ChatLoomHistoryModel(); history.view.frame = historyFrame
        let floating = FlippableView(frame: historyFrame); floating.isEventLess = true
        let avatar = NSView(frame: NSMakeRect(12, 12, 32, 32)); floating.addSubview(avatar)
        let colFrame = NSMakeRect(12, 120, 80, 100), inputFrame = NSMakeRect(15, 270, 90, 60), headerFrame = NSMakeRect(120, 8, 80, 60), popupFrame = NSMakeRect(220, 74, 90, 60)
        let oldCol = LoomView(document: tapDoc, frame: colFrame), col = LoomView(document: tapDoc, frame: colFrame), input = LoomView(document: tapDoc, frame: inputFrame)
        let header = LoomView(document: tapDoc, frame: headerFrame), popup = LoomView(document: tapDoc, frame: popupFrame)
        header.backgroundToken = "clear"; header.hitTestRegions = [NSMakeRect(0, 0, 80, 60)]; popup.backgroundToken = "clear"
        let lower = LoomView(document: tapDoc, frame: inputFrame), upper = LoomView(document: tapDoc, frame: inputFrame)

        slots.mount(.init(upper), slot: .overlay, positioned: .above, relativeTo: nil)
        slots.mount(.init(lower), slot: .overlay, positioned: .below, relativeTo: ObjectIdentifier(upper))
        slots.mountHeader(.init(header), frame: slots.frameInRoot(headerFrame))
        slots.mountHeader(.init(popup), frame: slots.frameInRoot(popupFrame))
        slots.mount(.init(input), slot: .input, positioned: .above, relativeTo: nil)
        slots.mount(.init(oldCol), slot: .monoforum); slots.mount(.init(col), slot: .monoforum)
        slots.mount(.init(history.view), slot: .history); slots.mount(.init(floating), slot: .history)
        [root, chrome, oldCol, col, input, header, popup, lower, upper].forEach { $0.updateNow() }

        let expected: [NSView] = [history.view, floating, chrome, oldCol, col, input, header, popup, lower, upper]
        XCTAssertEqual(root.subviews, expected)
        XCTAssertEqual(slots.accessibleControls.map(\.view), expected)
        XCTAssertTrue(expected.allSatisfy { $0.nextResponder === root } && slots.control(named: ChatScreenSlot.chrome.media)?.view === chrome)
        for slot: ChatScreenSlot in [.history, .monoforum, .input, .header, .overlay] { XCTAssertNil(slots.control(named: slot.media)) }
        XCTAssertTrue(history.frame == historyFrame && history.view.frame == historyFrame.offsetBy(dx: 30, dy: 20) && floating.frame == history.view.frame)
        XCTAssertTrue(chrome.hitTest(NSPoint(x: 10, y: 10)) === chrome && chrome.hitTest(NSPoint(x: 75, y: 65)) == nil)
        XCTAssertTrue(root.hitTest(NSPoint(x: 10, y: 10)) === chrome && root.hitTest(NSPoint(x: 5, y: 35)) == nil && root.hitTest(NSPoint(x: 60, y: 60)) === avatar)
        XCTAssertTrue(root.hitTest(NSPoint(x: 380, y: 220)) === history.view && root.hitTest(NSPoint(x: 60, y: 170)) === col)
        XCTAssertTrue(root.hitTest(NSPoint(x: 180, y: 50)) === header && root.hitTest(NSPoint(x: 280, y: 120)) === popup && root.hitTest(NSPoint(x: 70, y: 310)) === upper)

        slots.ensure(in: root, rect: NSMakeRect(50, 26, 400, 340))
        XCTAssertTrue(slots.viewportSize == NSSize(width: 400, height: 340) && history.frame == historyFrame && history.view.frame == historyFrame.offsetBy(dx: 50, dy: 26) && floating.frame == history.view.frame)
        XCTAssertTrue(oldCol.frame == col.frame && header.frame == slots.frameInRoot(headerFrame) && popup.frame == slots.frameInRoot(popupFrame))
        XCTAssertTrue(slots.headerContentFrame(of: ObjectIdentifier(popup)) == popupFrame && slots.headerContentFrame(of: ObjectIdentifier(upper)) == nil)
        XCTAssertTrue(upper.frame == slots.frameInRoot(inputFrame) && lower.frame == upper.frame && root.hitTest(NSPoint(x: 80, y: 65)) === avatar)

        oldCol.removeFromSuperview(); popup.removeFromSuperview(); upper.removeFromSuperview()
        XCTAssertTrue(!slots.contains(ObjectIdentifier(oldCol)) && slots.contains(ObjectIdentifier(col)) && !slots.contains(ObjectIdentifier(upper)) && root.hitTest(NSPoint(x: 85, y: 315)) === lower)
        lower.removeFromSuperview(); XCTAssertTrue(root.hitTest(NSPoint(x: 85, y: 315)) === input)
    }

    func testScreenLayoutCachingViewportEdgeAndToast() throws {
        let layoutVal = ChatScreenLoomHost.layoutValue(.init(screen: NSRect(x: 0, y: 0, width: 800, height: 700), wallpaper: NSRect(x: -280, y: -60, width: 1080, height: 760)))
        XCTAssertEqual(["x", "y", "w", "h", "sw", "sh"].map { field(layoutVal, $0)?.asDouble }, [0, 0, 800, 700, 800, 700])
        let edge = ChatScreenEdge.facts(id: "top", color: white, alpha: 0.6, edgeSize: 60, rect: NSRect(x: -10, y: -100, width: 820, height: 230),
                                        blur: .init(rect: NSRect(x: -10, y: -100, width: 820, height: 216), edgeSize: 80), horizontalFade: 0)
        XCTAssertEqual(field(edge, "rgb"), .string(String(white.loomSRGBHex.prefix(7))))
        XCTAssertEqual([field(edge, "alpha")?.asDouble, field(edge, "edgeSize")?.asDouble, field(field(edge, "frame") ?? .null, "y")?.asDouble,
                        field(field(edge, "blur") ?? .null, "size")?.asDouble, field(field(edge, "blur") ?? .null, "radius")?.asDouble], [0.6, 60, -100, 80, 1])

        let layout = try XCTUnwrap(ChatScreenLoomLayout())
        let placement = ChatScreenOverlayPlacement(layout: layout, width: 424, bar: 62, panels: 44, overflow: 0)
        XCTAssertEqual(placement.frame("toast", size: NSSize(width: 50, height: 16)).size, NSSize(width: 86, height: 36))
        XCTAssertEqual(placement.frame("toast", size: NSSize(width: 500, height: 48)).size, NSSize(width: 400, height: 64))

        let base = ChatScreenLoomLayout.Input(width: 800, height: 700, tolerance: 0, inputHeight: 52, themeSelector: false, overflow: 0, barHeight: 62, headerHeight: 44, inset: 0, windowHeight: 760, shadowX: -280, shadowWidth: 1080)
        let column = ChatScreenLoomLayout.FloatingInput(width: 800, height: 700, inputHeight: 52, selection: false, scrollerHidden: false, scrollerBadge: 1, mentions: 1, reactions: 0, pollVotes: 0, progress: true, progressDx: 0)
        let first = try XCTUnwrap(layout.frames(base))
        XCTAssertEqual(first, try XCTUnwrap(layout.frames(base)))
        var panels = base; panels.headerHeight = 88
        let stacked = try XCTUnwrap(layout.frames(panels))
        XCTAssertTrue(try first.header != stacked.header && first == XCTUnwrap(layout.frames(base)) && stacked == XCTUnwrap(layout.frames(panels)))
        var updated = base; updated.width = 920
        var counters = column; counters.width = 920; counters.reactions = 2; counters.pollVotes = 1; counters.progress = false
        let floating = try XCTUnwrap(layout.floating(column)), next = try XCTUnwrap(layout.frames(updated))
        XCTAssertTrue(try first != next && next.history.width == 920 && floating == XCTUnwrap(layout.floating(column)) && next == XCTUnwrap(layout.frames(updated)))
        let buttons = try XCTUnwrap(layout.floating(counters))
        XCTAssertTrue(buttons.reactions != nil && buttons.pollVotes != nil && buttons.progress == nil && buttons.scroller.minX == 856)
        counters.inputHeight = 112
        XCTAssertEqual(try XCTUnwrap(layout.floating(counters)).scroller.minY, buttons.scroller.minY - 60)
    }
}

func chatScreenSlotRoot(_ frame: NSRect, slots: ChatScreenSlots, base: String = "Rect().hitThrough()") throws -> LoomView {
    let members = ["history", "chrome", "monoforum", "input", "header", "overlay"].map {
        $0 == "chrome" ? "Media(\"screen:chrome\").frame(width: 1000, height: 1000).id(\"screen:chrome\")" : "for name in slots.\($0) key name { Member(name: name) }"
    }.joined(separator: "\n")
    let doc = try LoomCompiler.compile("state slots = [\"history\": [], \"monoforum\": [], \"input\": [], \"header\": [], \"overlay\": []]\non slots(v) { slots = v }\ncomponent Member(name) { Media(name).frame(width: 0, height: 0).id(name) }\nZStack(alignment: .topLeading) { \(base)\n\(members) }")
    let root = LoomView(document: doc, frame: frame)
    root.backgroundToken = "clear"; root.passesThroughUnpainted = true
    root.media = { [slots] element, _ in slots.control(named: element.style.image) }
    return root
}
