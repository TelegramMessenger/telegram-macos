import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SegmentsTests: XCTestCase {
    func view(_ source: String, width: CGFloat = 640) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: width, height: 300))
        view.updateNow()
        return view
    }

    func testFallbackSegmentsSelectByClickAndReportTheIndex() throws {
        let v = try view("""
        state picked = 1
        state log = -1
        VStack { Segments(titles: ["Allow", "Ask", "Never"], selected: picked, compact: true).onChange { picked = newValue; log = newValue }.id("s") }
        """)
        let e = try XCTUnwrap(v.element(id: "s"))
        XCTAssertEqual(e.frame.size, CGSize(width: 210, height: 30))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        XCTAssertEqual(l.labelLayers.count, 3)
        XCTAssertTrue(v.isInteractive(e))
        let p = l.convert(CGPoint(x: 190, y: 15), to: v.layer)
        let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = v
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? v.mouseDown(with: event) : v.mouseUp(with: event)
        }
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "log"), .int(2))
        XCTAssertEqual(e.style.value, 2)
    }

    func testPaddingInsetsTheDrawnControlAndItsClicks() throws {
        let (v, window) = try hosted("""
        state picked = 0
        VStack(spacing: 0) { Segments(titles: ["Transactions", "Collectibles"], selected: picked).padding(h: 20).fillWidth().onChange { picked = newValue }.id("s") }
        """, width: 400)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        XCTAssertEqual(e.frame.width, 400)
        XCTAssertEqual(l.convert(l.bounds, to: v.layer).minX, 20)
        XCTAssertEqual(l.bounds.width, 360)
        try mouse(v, .leftMouseDown, e, CGPoint(x: 350, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: 350, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(1))
        try mouse(v, .leftMouseDown, e, CGPoint(x: 10, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: 10, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(0))
    }

    func mouse(_ v: LoomView, _ type: NSEvent.EventType, _ e: Element, _ local: CGPoint, window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
        let l = try XCTUnwrap(e.renderObject as? CALayer)
        let p = l.convert(local, to: v.layer)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: v.mouseDown(with: event)
        case .leftMouseDragged: v.mouseDragged(with: event)
        default: v.mouseUp(with: event)
        }
    }

    func hosted(_ source: String, width: CGFloat = 640) throws -> (LoomView, NSWindow) {
        let v = try view(source, width: width)
        let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = v
        return (v, window)
    }

    static let three = """
    state picked = 0
    state changes = 0
    state taps = 0
    VStack { Segments(titles: ["Overview", "Members", "Messages"], selected: picked).frame(width: 300).onChange { picked = newValue; changes = changes + 1 }.onTap { taps = taps + 1 }.id("s") }
    """

    func testControlClickTracksOnlyOverlappingSegments() throws {
        for overlapping in [false, true] {
            let (view, window) = try hosted("""
            state selected = 0
            state taps = 0
            Segments(titles: ["Chats", "Media"], selected: selected, overlapping: \(overlapping))
                .onChange { selected = newValue }.onTap { taps = taps + 1 }.id("tabs")
            """)
            defer { window.close() }
            let element = try XCTUnwrap(view.element(id: "tabs"))
            let layer = try XCTUnwrap(element.renderObject as? SegmentsLayer)
            let point = CGPoint(x: layer.slotFrames[1].midX, y: 20)
            for _ in 0..<2 {
                try mouse(view, .leftMouseDown, element, point, window: window, modifiers: .control)
                try mouse(view, .leftMouseUp, element, point, window: window, modifiers: .control)
                view.updateNow()
            }
            XCTAssertEqual(view.runtime.value(of: "selected"), .int(overlapping ? 1 : 0))
            XCTAssertEqual(view.runtime.value(of: "taps"), .int(overlapping ? 2 : 0))
        }
    }

    func testSlotWidthsFollowFilledGlassSegmentView() {
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [94, 94, 99], availableWidth: 294, paddingAllowance: 6), [98, 97, 99])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [90, 90, 90], availableWidth: 294, paddingAllowance: 6), [98, 98, 98])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [200, 40, 60], availableWidth: 294, paddingAllowance: 6), [198, 38, 58])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [150, 40, 60], availableWidth: 294, paddingAllowance: 6), [150, 72, 72])
        XCTAssertNil(LoomSegmentsGeometry.slotWidths(itemWidths: [150, 100, 60], availableWidth: 294, paddingAllowance: 6))
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [], availableWidth: 294, paddingAllowance: 6), [])
        let slots = [CGRect(x: 3, y: 3, width: 98, height: 34), CGRect(x: 101, y: 3, width: 98, height: 34), CGRect(x: 199, y: 3, width: 98, height: 34)]
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 1.5, slots: slots), CGRect(x: 150, y: 3, width: 98, height: 34))
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 101, slots: slots), 0.5)
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 400, slots: slots), 2)
    }

    func testDragMovesTheSelectionAndReleaseSelectsTheNearest() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        let slots = l.slotFrames
        try mouse(v, .leftMouseDown, e, CGPoint(x: slots[0].midX, y: 20), window: window)
        XCTAssertTrue(l.isTracking)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: slots[0].midX + 60, y: 20), window: window)
        XCTAssertEqual(l.selectionLayer.frame.minX, slots[0].minX + 60, accuracy: 0.5)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: slots[2].midX + 10, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: slots[2].midX + 10, y: 60), window: window)
        v.updateNow()
        XCTAssertFalse(l.isTracking)
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(2))
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(1))
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(1))
        XCTAssertEqual(l.selectedIndex, 2)
        window.close()
    }

    func testReleaseOutsideWithoutADragKeepsTheSelection() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        let slots = l.slotFrames
        try mouse(v, .leftMouseDown, e, CGPoint(x: slots[1].midX, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: slots[1].midX + 1, y: 80), window: window)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(0))
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(0))
        XCTAssertEqual(l.selectedIndex, 0)
        window.close()
    }

    func testTapOnTheSelectedSegmentRunsOnTapButNotOnChange() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        try mouse(v, .leftMouseDown, e, CGPoint(x: l.slotFrames[0].midX, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: l.slotFrames[0].midX, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(0))
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(1))
        window.close()
    }

    func testOverflowScrollsInsteadOfMovingTheSelection() throws {
        let (v, window) = try hosted("""
        state picked = 0
        VStack { Segments(titles: ["Photos", "Videos", "Files", "Music", "Voice", "Links", "GIFs"], selected: picked).frame(width: 260).onChange { picked = newValue }.id("s") }
        """)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        XCTAssertGreaterThan(l.maximumScrollOffset, 0)
        XCTAssertTrue(l.scrollWheel(deltaX: -40, deltaY: 0, shift: false))
        XCTAssertEqual(l.scrollOffset, 40)
        XCTAssertFalse(l.scrollWheel(deltaX: 0, deltaY: -10, shift: false))
        XCTAssertTrue(l.scrollWheel(deltaX: 0, deltaY: -10, shift: true))
        XCTAssertEqual(l.scrollOffset, 50)
        try mouse(v, .leftMouseDown, e, CGPoint(x: 100, y: 20), window: window)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: 70, y: 20), window: window)
        XCTAssertEqual(l.scrollOffset, 80)
        try mouse(v, .leftMouseUp, e, CGPoint(x: 70, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(0))
        v.runtime.set("picked", .int(6))
        v.updateNow()
        XCTAssertEqual(l.scrollOffset, l.maximumScrollOffset)
        window.close()
    }

    func testLensLiftTravelAndDropFollowGlassSelectionLens() throws {
        try XCTSkipIf(LoomLensRuntime.shared == nil, "no liquid glass lens on this system")
        LoomSegmentsLens.enabled = { true }
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        var clock: CFTimeInterval = 100
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        l.lens.now = { clock }
        l.lens.schedule = { pending.append(($0, $1)) }
        let layers = try XCTUnwrap(l.lens.layers)
        XCTAssertEqual(layers.currentProgress, 0)
        try mouse(v, .leftMouseDown, e, CGPoint(x: l.slotFrames[2].midX, y: 20), window: window)
        XCTAssertTrue(l.lens.isLifted)
        XCTAssertEqual(layers.currentProgress, 1)
        XCTAssertEqual(layers.currentFrame?.midX ?? 0, l.slotFrames[0].midX, accuracy: 0.01)
        XCTAssertEqual(pending.map { $0.0 }, [LoomSelectionLensPlan.travelDelay])
        pending.removeFirst().1.perform()
        XCTAssertEqual(layers.currentFrame?.midX ?? 0, l.slotFrames[2].midX, accuracy: 0.01)
        clock += 0.1
        try mouse(v, .leftMouseUp, e, CGPoint(x: l.slotFrames[2].midX, y: 20), window: window)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending[0].0, LoomSelectionLensPlan.minimumLift - 0.1, accuracy: 0.0001)
        XCTAssertEqual(layers.currentProgress, 1)
        pending.removeFirst().1.perform()
        XCTAssertFalse(l.lens.isLifted)
        XCTAssertEqual(layers.currentProgress, 0)
        XCTAssertNotNil(layers.surface)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(2))
        l.reset()
        XCTAssertNil(layers.surface)
        XCTAssertFalse(l.lens.hasPending)
        window.close()
    }

    func testSegmentsAreARadioGroupWithAnActionPerTitle() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(id: "s"))
        XCTAssertEqual(v.accessibilityRole(for: e), .radioGroup)
        XCTAssertEqual(v.accessibilityInfo(for: e, prefix: "").value as? String, "Overview")
        let actions = v.segmentActions(for: e)
        XCTAssertEqual(actions.map { $0.name }, ["Overview", "Members", "Messages"])
        XCTAssertTrue(actions[1].handler?() ?? false)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(1))
        window.close()
    }

    func testOverlappingSegmentsMatchStorageUsageCapsuleAndSelectedSlot() throws {
        let source = """
        state selected = 0
        VStack {
            Segments(titles: ["Chats", "Media", "Files", "Music", "Voice"], selected: selected, overlapping: true).id("s")
        }
        """
        let v = try view(source, width: 540)
        let control = try XCTUnwrap(v.element(id: "s"))
        let layer = try XCTUnwrap(control.renderObject as? SegmentsLayer)
        let frames = v.segmentFrames(id: "s")
        XCTAssertEqual(frames.map(\.minX), [0, 55, 112, 159, 215])
        XCTAssertEqual(frames.map(\.width), [63, 65, 55, 64, 61])
        XCTAssertEqual(layer.slotFrames, frames)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 276, height: 40))
        XCTAssertEqual(layer.selectionLayer.frame, CGRect(x: 3, y: 3, width: 57, height: 34))
        XCTAssertEqual(layer.maximumScrollOffset, 0)

        v.runtime.set("selected", .int(-1))
        v.updateNow()
        XCTAssertNil(layer.selectedIndex)
        XCTAssertTrue(layer.selectionLayer.isHidden)

        let localized = try view("""
        Segments(titles: ["Unterhaltungen", "Medien", "Dateien", "Musik", "Sprachnachrichten"], selected: 4, overlapping: true).id("s")
        """)
        XCTAssertEqual(localized.segmentFrames(id: "s").map(\.width), [128, 73, 75, 64, 150])
        XCTAssertEqual(localized.segmentFrames(id: "s").last?.maxX, 458)
    }

    func testOverlappingSegmentsReportPendingSelectionAndReselectTheShownTab() throws {
        let (v, window) = try hosted("""
        state selected = 0
        state titles = [["id": "peers", "title": "Chats"], ["id": "media", "title": "Media"], ["id": "files", "title": "Files"]]
        Segments(titles: titles, selected: selected, overlapping: true).id("s")
        """)
        defer { window.close() }
        let control = try XCTUnwrap(v.element(id: "s"))
        let layer = try XCTUnwrap(control.renderObject as? SegmentsLayer)
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(radios.map { $0.accessibilityRole()?.rawValue }, Array(repeating: NSAccessibility.Role.radioButton.rawValue, count: 3))
        XCTAssertEqual(radios.map { $0.accessibilityLabel() }, ["Chats", "Media", "Files"])
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [true, false, false])

        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        try mouse(v, .leftMouseDown, control, CGPoint(x: 60, y: 20), window: window)
        try mouse(v, .leftMouseUp, control, CGPoint(x: 60, y: 20), window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(layer.selectedIndex, 0)
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])

        try mouse(v, .leftMouseDown, control, CGPoint(x: 30, y: 20), window: window)
        try mouse(v, .leftMouseDragged, control, CGPoint(x: 37, y: 20), window: window)
        try mouse(v, .leftMouseUp, control, CGPoint(x: 37, y: 20), window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertTrue(radios[0].accessibilityPerformPress())
        XCTAssertEqual(picks, [1, 0])

        v.runtime.set("selected", .int(1))
        v.updateNow()
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])
        let media = Value.record(["id": .string("media"), "title": .string("Media")])
        let files = Value.record(["id": .string("files"), "title": .string("Files")])
        v.runtime.set("titles", .list([media, files]))
        v.runtime.set("selected", .int(0))
        v.updateNow()
        let remaining = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(remaining.count, 2)
        XCTAssertTrue(remaining.first === radios[1])
        XCTAssertFalse(radios[0].accessibilityPerformPress())
    }

    func testOverlappingSegmentsCancelAHeldPressWhenTabIdentitiesChange() throws {
        let (v, window) = try hosted("""
        state titles = [["id": "peers", "title": "Chats"], ["id": "media", "title": "Media"], ["id": "files", "title": "Files"]]
        VStack { Segments(titles: titles, selected: 0, overlapping: true).id("s") }
        """)
        defer { window.close() }
        let control = try XCTUnwrap(v.element(id: "s"))
        let layer = try XCTUnwrap(control.renderObject as? SegmentsLayer)
        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        let held = CGPoint(x: layer.slotFrames[1].midX, y: 20)
        try mouse(v, .leftMouseDown, control, held, window: window)
        XCTAssertTrue(layer.isTracking)

        let media = Value.record(["id": .string("media"), "title": .string("Media")])
        let files = Value.record(["id": .string("files"), "title": .string("Files")])
        v.runtime.set("titles", .list([media, files]))
        v.updateNow()
        XCTAssertFalse(layer.isTracking)
        XCTAssertFalse(layer.lens.isLifted)
        XCTAssertFalse(layer.lens.hasPending)
        try mouse(v, .leftMouseUp, control, held, window: window)
        XCTAssertTrue(picks.isEmpty)

        let shown = CGPoint(x: layer.slotFrames[0].midX, y: 20)
        XCTAssertEqual(layer.selectedIndex, 0)
        try mouse(v, .leftMouseDown, control, shown, window: window)
        try mouse(v, .leftMouseUp, control, shown, window: window)
        XCTAssertEqual(picks, [0])
    }

    func testOverlappingSegmentsFollowAReadyPageDuringAnotherPress() throws {
        let (v, window) = try hosted("""
        state selected = 0
        VStack { Segments(titles: ["Chats", "Media", "Files"], selected: selected, overlapping: true).id("s") }
        """)
        defer { window.close() }
        let control = try XCTUnwrap(v.element(id: "s"))
        let layer = try XCTUnwrap(control.renderObject as? SegmentsLayer)
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        XCTAssertTrue(radios[1].accessibilityPerformPress())
        XCTAssertEqual(layer.selectedIndex, 0)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])

        let held = CGPoint(x: layer.slotFrames[0].midX, y: 20)
        try mouse(v, .leftMouseDown, control, held, window: window)
        try mouse(v, .leftMouseDragged, control, CGPoint(x: held.x + 7, y: held.y), window: window)
        v.runtime.set("selected", .int(1))
        v.updateNow()
        XCTAssertFalse(layer.isTracking)
        XCTAssertEqual(layer.selectedIndex, 1)
        try mouse(v, .leftMouseUp, control, held, window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(layer.selectionLayer.frame.midX, layer.slotFrames[1].midX)

        let shown = CGPoint(x: layer.slotFrames[1].midX, y: 20)
        try mouse(v, .leftMouseDown, control, shown, window: window)
        try mouse(v, .leftMouseUp, control, shown, window: window)
        XCTAssertEqual(picks, [1, 1])
    }

    func testOverlappingSegmentsKeepTheExternalAccessibilityParentOnHitTest() throws {
        let (v, window) = try hosted("""
        VStack { Segments(titles: ["Chats", "Media"], selected: 0, overlapping: true).id("s") }
        """)
        defer { window.close() }
        let container = NSView(frame: v.frame)
        v.segmentAccessibilityParent = container
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(radios.count, 2)
        let media = try XCTUnwrap(radios.last)
        XCTAssertTrue((media.accessibilityParent() as? NSView) === container)

        let frame = media.accessibilityFrame()
        let result = v.accessibilityHitTest(CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertTrue((result as? NSAccessibilityElement) === media)
        XCTAssertTrue((media.accessibilityParent() as? NSView) === container)
    }

    func testDarkAppearanceUsesWhiteTitles() throws {
        let v = try view("""
        VStack { Segments(titles: ["Photo", "Video"], selected: 0).frame(width: 200).glass(appearance: "dark").id("s") }
        """)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
        let tint = try XCTUnwrap(l.selectionLayer.backgroundColor?.components)
        XCTAssertEqual(tint[0], 1, accuracy: 0.001)
        XCTAssertEqual(tint[3], 0.1, accuracy: 0.001)
    }

    func testViewThatFitsPicksTheFirstChildThatFits() throws {
        let source = """
        ViewThatFits { HStack { Text("wide").frame(minWidth: 300); Rect().frame(width: 100, height: 10) }; Text("narrow").id("n") }
        """
        let wide = try view(source, width: 640)
        XCTAssertEqual(wide.runtime.root.fitsChoice, 0)
        XCTAssertNil(wide.element(id: "n")?.renderObject)
        let narrow = try view(source, width: 300)
        XCTAssertEqual(narrow.runtime.root.fitsChoice, 1)
        XCTAssertNotNil(narrow.element(id: "n")?.renderObject)
    }

    func testSegmentRowStacksLikeLockdownRuleRowItem() throws {
        let source = """
        state sel = 1
        VStack(spacing: 0) { SegmentRow(title: "Bot chats", subtitle: "Opening private chats with bots", titles: ["Allow", "Ask", "Never"], selected: sel, id: "bots") }
        """
        for (width, stacked) in [(640.0, false), (420.0, true), (434.0, false), (433.0, true)] {
            let v = try view(source, width: CGFloat(width))
            let row = try XCTUnwrap(v.element(id: "bots"))
            XCTAssertEqual(row.fitsChoice, stacked ? 1 : 0, "width \(width)")
        }
    }

    func testPixelCenterCentresOnDevicePixels() throws {
        let v = try view("""
        VStack { HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("a") }.pixelCenter(); HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("b") } }
        """)
        XCTAssertEqual(v.element(id: "a")?.frame.minY, 3.5)
        XCTAssertEqual(v.element(id: "b")?.frame.minY, 3)
    }

    func testPixelCenterRoundMatchesCenterY() throws {
        let v = try view("""
        VStack {
            HStack { Rect().frame(width: 10, height: 56.5); Rect().frame(width: 10, height: 19).id("a") }.pixelCenter("round")
            HStack { Rect().frame(width: 10, height: 56.5); Rect().frame(width: 10, height: 19).id("b") }.pixelCenter()
            HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("c") }.pixelCenter("round")
        }
        """)
        let top = { (id: String) in v.element(id: id)?.frame.minY ?? -1 }
        XCTAssertEqual(top("a"), 19)
        XCTAssertEqual(top("b"), 18.5)
        XCTAssertEqual(top("c"), 4)
    }
}
