import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class VolumePopoverFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "1. Hovering the inline player's speaker opens the volume popover under it (showPopover edge .maxY, inset -5/-50) at the saved FastSettings.volumeRate; opening saves nothing.",
        "2. The popover is 30x100 with no bar, a clear popover background, stays open when another popover opens (isAutoclosePopover false) and takes no first responder.",
        "3. HorizontalSliderControl draws a 15 pt glass (tintAlpha 0.4, no shadow) behind the track; the knob ring is accentIcon, grayIcon at 0.",
        "4. A click on the track snaps to tenths from the top (1 - round(y / h * 10) / 10), saves the volume and applies it to the player.",
        "5. Dragging the knob moves it by 1/track per point, clamped to 0...1, saving and applying every step.",
        "6. The scroll wheel over the slider moves it by scrollingDeltaY/track, clamped to 0...1, saving and applying every step.",
        "7. Clicking the speaker toggles the saved volume between 0 and 1 and pushes it into the open popover (popover.value), which moves the knob and saves and applies it again, even when unchanged.",
    ]

    private var window: NSWindow?
    private var applied: [Double] = []

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AudioPlayerUI/Sources/AudioPlayerUI/Loom/media.volume.loom"), encoding: .utf8)
    }

    private func document() throws -> (Document, LoomLibraries) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("audioVolume.apply") { [weak self] args, _ in self?.applied.append(args.first?.asDouble ?? -1) }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        return (doc, libraries)
    }

    private func view(volume: Double) throws -> LoomView {
        let (doc, libraries) = try document()
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 30, height: 100), trust: .app)
        view.runtime.libraries = libraries
        view.runtime.set("volume", .double(volume))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        self.window = window
        view.updateNow()
        return view
    }

    private func slider(_ view: LoomView) throws -> Element {
        try XCTUnwrap(view.element(id: "slider"))
    }

    private func layer(_ view: LoomView) throws -> BarLayer {
        try XCTUnwrap(try slider(view).renderObject as? BarLayer)
    }

    private func volume(_ view: LoomView) -> Double { view.runtime.value(of: "volume")?.asDouble ?? -1 }

    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ local: CGPoint) throws -> NSEvent {
        let r = view.rect(of: try slider(view))
        let p = view.convert(NSPoint(x: r.minX + local.x, y: r.minY + local.y), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func wheel(_ view: LoomView, _ delta: Int32) throws {
        let event = try XCTUnwrap(NSEvent(cgEvent: try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))))
        let r = view.rect(of: try slider(view))
        view.scrollWheel(with: event, at: CGPoint(x: r.midX, y: r.midY))
        view.updateNow()
    }

    func testLegacyBehaviorListIsComplete() {
        XCTAssertEqual(legacyBehaviors.count, 7)
    }

    func testOpensAsAClearNonAutoclosingPopoverAtTheSavedVolumeWithoutSaving() throws {
        let (doc, _) = try document()
        XCTAssertEqual(doc.meta["presentation"], .string("popover"))
        XCTAssertEqual(doc.meta["width"]?.asDouble, 30)
        XCTAssertEqual(doc.meta["height"]?.asDouble, 100)
        XCTAssertEqual(doc.meta["autoclose"], .bool(false))
        XCTAssertNil(doc.meta["popoverBackground"])
        XCTAssertNil(doc.meta["acceptsFocus"])
        XCTAssertEqual(doc.meta["background"], .string("clear"))
        let view = try view(volume: 0.8)
        XCTAssertEqual(volume(view), 0.8)
        XCTAssertEqual(try layer(view).knob.frame, CGRect(x: 6, y: 23, width: 18, height: 18))
        XCTAssertTrue(applied.isEmpty)
    }

    func testGlassAndKnobRingFollowLegacy() throws {
        let view = try view(volume: 0.8)
        let root = try XCTUnwrap(try slider(view).parent)
        XCTAssertEqual(LoomSurfaceValues.field(root.style.backdrop, "material")?.text, "glass")
        XCTAssertEqual(LoomSurfaceValues.number(root.style.backdrop, "radius", default: 0), 15)
        XCTAssertEqual(LoomSurfaceValues.number(root.style.backdrop, "tintAlpha", default: 0), 0.4, accuracy: 0.0001)
        XCTAssertEqual(LoomSurfaceValues.field(root.style.backdrop, "shadow"), .bool(false))
        XCTAssertEqual(view.rect(of: root).size, CGSize(width: 30, height: 100))
        let s = try slider(view).style
        XCTAssertEqual(s.offTint, .token("grayIcon"))
        XCTAssertEqual(s.borderColor, .token("accentIcon"))
        XCTAssertEqual(s.tint, .token("accent"))
        XCTAssertEqual(s.background, .token("surface"))
        XCTAssertEqual(s.foreground, .token("card"))
        XCTAssertTrue(s.vertical)
        XCTAssertEqual(s.step, 0.1)
        let theme = view.renderer.theme
        XCTAssertEqual(try layer(view).knob.borderColor, theme.color(.token("accentIcon"), default: "accent"))
        view.runtime.set("volume", .double(0))
        view.updateNow()
        XCTAssertEqual(try layer(view).knob.borderColor, theme.color(.token("grayIcon"), default: "accent"))
    }

    func testAClickSnapsToTenthsAndApplies() throws {
        let view = try view(volume: 0.8)
        view.mouseDown(with: try mouse(.leftMouseDown, view, CGPoint(x: 3, y: 62)))
        view.mouseUp(with: try mouse(.leftMouseUp, view, CGPoint(x: 3, y: 62)))
        view.updateNow()
        XCTAssertEqual(volume(view), 0.3, accuracy: 0.0001)
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0], 0.3, accuracy: 0.0001)
    }

    func testAKnobDragMovesByOneTrackPointAndAppliesEveryStep() throws {
        let view = try view(volume: 0.5)
        let knob = try layer(view).knob.frame
        let center = CGPoint(x: knob.midX, y: knob.midY)
        view.mouseDown(with: try mouse(.leftMouseDown, view, center))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, CGPoint(x: center.x, y: center.y - 6)))
        view.updateNow()
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, CGPoint(x: center.x, y: center.y - 200)))
        view.updateNow()
        view.mouseUp(with: try mouse(.leftMouseUp, view, CGPoint(x: center.x, y: center.y - 200)))
        view.updateNow()
        XCTAssertEqual(volume(view), 1)
        XCTAssertEqual(applied.count, 2)
        XCTAssertEqual(applied[0], 0.6, accuracy: 0.0001)
        XCTAssertEqual(applied[1], 1)
    }

    func testTheWheelMovesTheKnobClampsAndApplies() throws {
        let view = try view(volume: 0.5)
        try wheel(view, 6)
        XCTAssertEqual(volume(view), 0.6, accuracy: 0.0001)
        try wheel(view, 200)
        XCTAssertEqual(volume(view), 1)
        try wheel(view, -200)
        XCTAssertEqual(volume(view), 0)
        XCTAssertEqual(applied.count, 3)
        XCTAssertEqual(applied[0], 0.6, accuracy: 0.0001)
        XCTAssertEqual(Array(applied.dropFirst()), [1, 0])
    }

    func testTheSpeakerPushMovesTheKnobAndAppliesEveryTime() throws {
        let view = try view(volume: 0.8)
        let layer = try layer(view)
        for pushed in [0.0, 0.0, 1.0] {
            XCTAssertTrue(view.handle("setVolume", [.double(pushed)]))
            view.updateNow()
            XCTAssertEqual(volume(view), pushed)
            XCTAssertEqual(layer.knob.frame.minY, pushed == 0 ? 71 : 11)
        }
        XCTAssertEqual(applied, [0, 0, 1])
    }
}
