import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class DatePickerTests: XCTestCase {
    func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.updateNow()
        return view
    }

    func testDatePickerIsAGlassPillThatTapsOnMouseDown() throws {
        let v = try view("""
        state taps = 0
        VStack(spacing: 0, alignment: .leading) { DatePicker(title: "Today", width: 135, label: "Date").onTap { taps += 1 }.id("day") Spacer() }
        """)
        let e = try XCTUnwrap(v.element(id: "day"))
        XCTAssertEqual(e.frame.size, CGSize(width: 135, height: 30))
        XCTAssertEqual(LoomSurfaceValues.field(e.style.backdrop, "material")?.text, "glass")
        XCTAssertTrue(e.style.tapOnPress)
        XCTAssertTrue(v.isInteractive(e))
        let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = v
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 60, y: v.bounds.height - 15), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        v.mouseDown(with: down)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(1))
        window.contentView = nil
    }

    func testPlainDatePickerHasNoGlassAndKeepsTheTitleOnOneLine() throws {
        let v = try view("""
        VStack(spacing: 0, alignment: .leading) { DatePicker(title: "Wednesday, September 30, 2026", width: 120, glass: false).id("day") Spacer() }
        """)
        let e = try XCTUnwrap(v.element(id: "day"))
        XCTAssertEqual(e.style.backdrop, .null)
        XCTAssertEqual(e.frame.size, CGSize(width: 120, height: 30))
        var texts: [Element] = []
        func visit(_ x: Element) { if x.kind == .text { texts.append(x) }; x.children.forEach(visit) }
        visit(e)
        let text = try XCTUnwrap(texts.first)
        XCTAssertLessThanOrEqual(text.frame.width, 112)
        XCTAssertEqual(text.style.lineLimit, 1)
    }
}
