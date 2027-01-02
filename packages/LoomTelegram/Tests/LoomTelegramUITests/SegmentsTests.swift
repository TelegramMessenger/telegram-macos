import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

extension SegmentsTests {
    func testFallbackSegmentsSelectByClickAndReportTheIndex() throws {
        let (v, window) = try hosted("""
        state picked = 1
        state log = -1
        VStack { Segments(titles: ["Allow", "Ask", "Never"], selected: picked, compact: true).onChange { picked = newValue; log = newValue }.id("s") }
        """)
        let e = try XCTUnwrap(v.element(withId: "s"))
        XCTAssertEqual(e.frame.size, CGSize(width: 210, height: 30))
        let labels = paintLayers(v, "s").filter { $0.contents != nil }
        XCTAssertEqual(labels.count, 3)
        let slots = v.segmentFrames(id: "s"), strip = try strip(v, e)
        XCTAssertEqual(slots.count, 3)
        for (label, slot) in zip(labels, slots) {
            XCTAssertEqual(label.convert(label.bounds, to: v.layer).midX, strip.minX + slot.midX, accuracy: 1)
        }
        XCTAssertTrue(v.isInteractive(e))
        try click(v, e, CGPoint(x: 190, y: 15), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "log"), .int(2))
        XCTAssertEqual(v.visualStyle(ofElement: "s")?.value, 2)
    }

    func testPaddingInsetsTheDrawnControlAndItsClicks() throws {
        let (v, window) = try hosted("""
        state picked = 0
        VStack(spacing: 0) { Segments(titles: ["Transactions", "Collectibles"], selected: picked).padding(h: 20).fillWidth().onChange { picked = newValue }.id("s") }
        """, width: 400)
        let e = try XCTUnwrap(v.element(withId: "s"))
        let bounds = try strip(v, e)
        XCTAssertEqual(e.frame.width, 400)
        XCTAssertEqual(bounds.minX, 20)
        XCTAssertEqual(bounds.width, 360)
        try click(v, e, CGPoint(x: 350, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(1))
        try click(v, e, CGPoint(x: 10, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(0))
    }

    private func strip(_ v: any LoomPageView, _ e: Element) throws -> CGRect {
        let layer = try XCTUnwrap(paintLayers(v, e.style.id).first { $0 is LoomGlassLayer })
        return layer.convert(layer.bounds, to: v.layer)
    }

    private func interaction(_ v: any LoomPageView) throws -> (tracking: Bool, lifted: Bool, offset: Double, limit: Double) {
        v.updateNow()
        var r = try XCTUnwrap(v.runtime.handle?.observe([.string("segmentInteraction"), .string("s")]))
        return try (XCTUnwrap(r.byte()) != 0, XCTUnwrap(r.byte()) != 0, XCTUnwrap(r.double()), XCTUnwrap(r.double()))
    }

    private func selection(_ v: any LoomPageView) throws -> (index: Int?, moving: Bool) {
        var state = try XCTUnwrap(v.runtime.handle?.observe([.string("segmentSelection"), .string("s")]))
        let index = try XCTUnwrap(state.count())
        return (index == 0 ? nil : index - 1, try XCTUnwrap(state.byte()) != 0)
    }

    private func pill(_ v: any LoomPageView) -> CALayer? { paintLayers(v, "s").first { $0.backgroundColor != nil && $0.cornerRadius > 0 && $0.bounds.height < 40 } }

    private func selectionFrame(_ v: any LoomPageView, _ e: Element) throws -> CGRect {
        let layer = try XCTUnwrap(pill(v)), bounds = try strip(v, e)
        return layer.convert(layer.bounds, to: v.layer).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    private func click(_ v: any LoomPageView, _ e: Element, _ point: CGPoint, window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
        for type in [TestMouse.leftMouseDown, .leftMouseUp] { try mouse(v, type, e, point, window: window, modifiers: modifiers) }
    }

    func mouse(_ v: any LoomPageView, _ type: NSEvent.EventType, _ e: Element, _ local: CGPoint, window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
        let frame = try strip(v, e), p = CGPoint(x: frame.minX + local.x, y: frame.minY + local.y)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: v.mouseDown(with: event)
        case .leftMouseDragged: v.mouseDragged(with: event)
        default: v.mouseUp(with: event)
        }
    }

    func hosted(_ source: String, width: CGFloat = 640) throws -> (any LoomPageView, NSWindow) {
        let v = try view(source, width: width), window = makeTestWindow(showing: v)
        addTeardownBlock { window.close() }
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
            let element = try XCTUnwrap(view.element(withId: "tabs"))
            let point = CGPoint(x: try XCTUnwrap(view.segmentFrames(id: "tabs").dropFirst().first).midX, y: 20)
            for _ in 0..<2 {
                try click(view, element, point, window: window, modifiers: .control)
                view.updateNow()
            }
            XCTAssertEqual(view.value(of: "selected"), .int(overlapping ? 1 : 0))
            XCTAssertEqual(view.value(of: "taps"), .int(overlapping ? 2 : 0))
        }
    }

    func testDragMovesTheSelectionAndReleaseSelectsTheNearest() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(withId: "s")), slots = v.segmentFrames(id: "s")
        try mouse(v, .leftMouseDown, e, CGPoint(x: slots[0].midX, y: 20), window: window)
        XCTAssertTrue(try interaction(v).tracking)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: slots[0].midX + 60, y: 20), window: window)
        XCTAssertEqual(try selectionFrame(v, e).minX, slots[0].minX + 60, accuracy: 0.5)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: (slots[1].midX + slots[2].midX) / 2, y: 20), window: window)
        XCTAssertEqual(try selectionFrame(v, e), CGRect(x: 150, y: 3, width: 98, height: 34))
        try mouse(v, .leftMouseDragged, e, CGPoint(x: slots[2].midX + 10, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: slots[2].midX + 10, y: 60), window: window)
        v.updateNow()
        XCTAssertFalse(try interaction(v).tracking)
        XCTAssertEqual(v.value(of: "picked"), .int(2))
        XCTAssertEqual(v.value(of: "changes"), .int(1))
        XCTAssertEqual(v.value(of: "taps"), .int(1))
        XCTAssertEqual(try selection(v).index, 2)
    }

    func testReleaseOutsideWithoutADragKeepsTheSelection() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(withId: "s"))
        let slot = try XCTUnwrap(v.segmentFrames(id: "s").dropFirst().first)
        try mouse(v, .leftMouseDown, e, CGPoint(x: slot.midX, y: 20), window: window)
        try mouse(v, .leftMouseUp, e, CGPoint(x: slot.midX + 1, y: 80), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(0))
        XCTAssertEqual(v.value(of: "taps"), .int(0))
        XCTAssertEqual(try selection(v).index, 0)
    }

    func testTapOnTheSelectedSegmentRunsOnTapButNotOnChange() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(withId: "s"))
        let slot = try XCTUnwrap(v.segmentFrames(id: "s").first)
        try click(v, e, CGPoint(x: slot.midX, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "changes"), .int(0))
        XCTAssertEqual(v.value(of: "taps"), .int(1))
    }

    func testOverflowScrollsInsteadOfMovingTheSelection() throws {
        let (v, window) = try hosted("""
        state picked = 0
        VStack { Segments(titles: ["Photos", "Videos", "Files", "Music", "Voice", "Links", "GIFs"], selected: picked).frame(width: 260).onChange { picked = newValue }.id("s") }
        """)
        let e = try XCTUnwrap(v.element(withId: "s")), page = try XCTUnwrap(v.rustPage)
        let limit = try interaction(v).limit
        XCTAssertGreaterThan(limit, 0)
        let point = CGPoint(x: v.rect(of: e).midX, y: v.rect(of: e).midY)
        let horizontal = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -40, wheel3: 0))
        XCTAssertTrue(page.segmentsWheel(try XCTUnwrap(NSEvent(cgEvent: horizontal)), at: point).consumed)
        XCTAssertEqual(try interaction(v).offset, 40)
        let vertical = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -10, wheel2: 0, wheel3: 0))
        XCTAssertFalse(page.segmentsWheel(try XCTUnwrap(NSEvent(cgEvent: vertical)), at: point).consumed)
        vertical.flags = .maskShift
        XCTAssertTrue(page.segmentsWheel(try XCTUnwrap(NSEvent(cgEvent: vertical)), at: point).consumed)
        XCTAssertEqual(try interaction(v).offset, 50)
        try mouse(v, .leftMouseDown, e, CGPoint(x: 100, y: 20), window: window)
        try mouse(v, .leftMouseDragged, e, CGPoint(x: 70, y: 20), window: window)
        XCTAssertEqual(try interaction(v).offset, 80)
        try mouse(v, .leftMouseUp, e, CGPoint(x: 70, y: 20), window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(0))
        v.setAndUpdate("picked", .int(6))
        XCTAssertEqual(try interaction(v).offset, limit)
    }

    func testLensLiftTravelAndDropFollowGlassSelectionLens() throws {
        let (v, window) = try hosted(Self.three)
        let e = try XCTUnwrap(v.element(withId: "s")), slots = v.segmentFrames(id: "s")
        XCTAssertFalse(try interaction(v).lifted)
        let target = CGPoint(x: slots[2].midX, y: 20)
        try mouse(v, .leftMouseDown, e, target, window: window)
        XCTAssertTrue(try interaction(v).lifted)
        XCTAssertEqual(try selectionFrame(v, e).midX, slots[0].midX, accuracy: 0.01)
        try mouse(v, .leftMouseUp, e, target, window: window)
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(2))
        XCTAssertEqual(try selection(v).index, 2)
        XCTAssertFalse(try interaction(v).tracking)
    }

    func testSegmentsAreARadioGroupWithAnActionPerTitle() throws {
        let (v, _) = try hosted(Self.three)
        let elements = v.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
        let group = try XCTUnwrap(elements.first { $0.accessibilityRole() == .radioGroup })
        XCTAssertEqual(group.accessibilityValue() as? String, "Overview")
        let buttons = (group.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(buttons.map { $0.accessibilityLabel() }, ["Overview", "Members", "Messages"])
        XCTAssertEqual(buttons.filter { $0.isAccessibilitySelected() }.map { $0.accessibilityLabel() }, ["Overview"])
        XCTAssertTrue(try XCTUnwrap(buttons.dropFirst().first).accessibilityPerformPress())
        v.updateNow()
        XCTAssertEqual(v.value(of: "picked"), .int(1))
    }

    func testOverlappingSegmentsMatchStorageUsageCapsuleAndSelectedSlot() throws {
        let (v, window) = try hosted("""
        state selected = 0
        VStack { Segments(titles: ["Chats", "Media", "Files", "Music", "Voice"], selected: selected, overlapping: true).id("s") }
        """, width: 540)
        let control = try XCTUnwrap(v.element(withId: "s")), bounds = try strip(v, control)
        let frames = v.segmentFrames(id: "s")
        XCTAssertEqual(frames.map(\.minX), [0, 55, 112, 159, 215])
        XCTAssertEqual(frames.map(\.width), [63, 65, 55, 64, 61])
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(radios.map { v.convert(window.convertFromScreen($0.accessibilityFrame()), from: nil).offsetBy(dx: -bounds.minX, dy: -bounds.minY) }, frames)
        XCTAssertEqual(bounds.size, CGSize(width: 276, height: 40))
        XCTAssertEqual(try selectionFrame(v, control), CGRect(x: 3, y: 3, width: 57, height: 34))
        XCTAssertEqual(try interaction(v).limit, 0)

        v.setAndUpdate("selected", .int(-1))
        XCTAssertNil(try selection(v).index)
        XCTAssertNil(pill(v))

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
        let control = try XCTUnwrap(v.element(withId: "s"))
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(radios.map { $0.accessibilityRole()?.rawValue }, Array(repeating: NSAccessibility.Role.radioButton.rawValue, count: 3))
        XCTAssertEqual(radios.map { $0.accessibilityLabel() }, ["Chats", "Media", "Files"])
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [true, false, false])

        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        try click(v, control, CGPoint(x: 60, y: 20), window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(try selection(v).index, 0)
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])

        try mouse(v, .leftMouseDown, control, CGPoint(x: 30, y: 20), window: window)
        try mouse(v, .leftMouseDragged, control, CGPoint(x: 37, y: 20), window: window)
        try mouse(v, .leftMouseUp, control, CGPoint(x: 37, y: 20), window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertTrue(radios[0].accessibilityPerformPress())
        XCTAssertEqual(picks, [1, 0])

        v.setAndUpdate("selected", .int(1))
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])
        let media = Value.record(["id": .string("media"), "title": .string("Media")])
        let files = Value.record(["id": .string("files"), "title": .string("Files")])
        v.runtime.set("titles", .list([media, files]))
        v.setAndUpdate("selected", .int(0))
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
        let control = try XCTUnwrap(v.element(withId: "s"))
        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        let held = CGPoint(x: v.segmentFrames(id: "s")[1].midX, y: 20)
        try mouse(v, .leftMouseDown, control, held, window: window)
        XCTAssertTrue(try interaction(v).tracking)

        let media = Value.record(["id": .string("media"), "title": .string("Media")])
        let files = Value.record(["id": .string("files"), "title": .string("Files")])
        v.setAndUpdate("titles", .list([media, files]))
        XCTAssertFalse(try interaction(v).tracking)
        XCTAssertFalse(try interaction(v).lifted)
        XCTAssertFalse(try selection(v).moving)
        try mouse(v, .leftMouseUp, control, held, window: window)
        XCTAssertTrue(picks.isEmpty)

        XCTAssertEqual(try selection(v).index, 0)
        try click(v, control, CGPoint(x: v.segmentFrames(id: "s")[0].midX, y: 20), window: window)
        XCTAssertEqual(picks, [0])
    }

    func testOverlappingSegmentsFollowAReadyPageDuringAnotherPress() throws {
        let (v, window) = try hosted("""
        state selected = 0
        VStack { Segments(titles: ["Chats", "Media", "Files"], selected: selected, overlapping: true).id("s") }
        """)
        let control = try XCTUnwrap(v.element(withId: "s"))
        let radios = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        var picks: [Int] = []
        v.onSegmentPick = { _, index in picks.append(index) }
        XCTAssertTrue(radios[1].accessibilityPerformPress())
        XCTAssertEqual(try selection(v).index, 0)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(radios.map { $0.isAccessibilitySelected() }, [false, true, false])

        let held = CGPoint(x: v.segmentFrames(id: "s")[0].midX, y: 20)
        try mouse(v, .leftMouseDown, control, held, window: window)
        try mouse(v, .leftMouseDragged, control, CGPoint(x: held.x + 7, y: held.y), window: window)
        v.setAndUpdate("selected", .int(1))
        XCTAssertFalse(try interaction(v).tracking)
        XCTAssertEqual(try selection(v).index, 1)
        try mouse(v, .leftMouseUp, control, held, window: window)
        XCTAssertEqual(picks, [1])
        XCTAssertEqual(try selectionFrame(v, control).midX, v.segmentFrames(id: "s")[1].midX)

        let shown = CGPoint(x: v.segmentFrames(id: "s")[1].midX, y: 20)
        try click(v, control, shown, window: window)
        XCTAssertEqual(picks, [1, 1])
    }

    func testOverlappingSegmentsKeepTheExternalAccessibilityParentOnHitTest() throws {
        let (v, _) = try hosted("""
        VStack { Segments(titles: ["Chats", "Media"], selected: 0, overlapping: true).id("s") }
        """)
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
        XCTAssertNotNil(v.element(withId: "s"))
        let tint = try XCTUnwrap(pill(v)?.backgroundColor?.components)
        XCTAssertEqual(tint[0], 1, accuracy: 0.001)
        XCTAssertEqual(tint[3], 0.1, accuracy: 0.001)
    }

    func testViewThatFitsPicksTheFirstChildThatFits() throws {
        let source = """
        ViewThatFits { HStack { Text("wide").frame(minWidth: 300); Rect().frame(width: 100, height: 10) }; Text("narrow").id("n") }
        """
        let wide = try view(source, width: 640)
        XCTAssertEqual(wide.runtime.root.fitsChoice, 0)
        XCTAssertNil(wide.attachmentLayer(id: "n"))
        let narrow = try view(source, width: 300)
        XCTAssertEqual(narrow.runtime.root.fitsChoice, 1)
        XCTAssertNotNil(narrow.attachmentLayer(id: "n"))
    }
}
