import AppKit
import XCTest
import LoomUI
import RichTextEditorCore
@testable import RichTextEditorViews

@available(macOS 12, *)
final class DocumentInkTests: XCTestCase {
    private func renderRGBA(size: CGSize, dark: Bool = false, draw: (CGContext) -> Void) throws -> (Int, Int) -> [UInt8] {
        let w = Int(size.width), h = Int(size.height)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance { draw(ctx) }
        let bytes = [UInt8](try XCTUnwrap(ctx.makeImage()?.dataProvider?.data) as Data)
        return { x, y in Array(bytes[(y * w + x) * 4 ..< (y * w + x) * 4 + 4]) }
    }

    func test_pullQuoteInkNarrowWideAndMarks() throws {
        let size = CGSize(width: 440, height: 110)
        func alpha(_ width: CGFloat) throws -> (Int, Int) -> UInt8 {
            let paint = try XCTUnwrap(DocumentPullQuoteInk().paint([.init(frame: CGRect(x: 20, y: 10, width: 400, height: 80), quoteHeight: 60, contentWidth: width)], size: size, dark: false))
            let px = try renderRGBA(size: size) { _ = paint.draw(in: $0, dirtyRect: CGRect(origin: .zero, size: size), flipped: true) }
            return { px($0, $1)[3] }
        }
        let narrow = try alpha(100)
        XCTAssertTrue((narrow(139, 50), narrow(141, 50), narrow(298, 50), narrow(301, 50)) == (0, 26, 26, 0))
        func inked(_ r: CGRect) -> Int {
            (Int(r.minY)..<Int(r.maxY)).reduce(0) { acc, y in acc + (Int(r.minX)..<Int(r.maxX)).filter { narrow($0, y) > 200 }.count }
        }
        XCTAssertGreaterThan(inked(CGRect(x: 146, y: 17, width: 7, height: 6)), 5)
        XCTAssertGreaterThan(inked(CGRect(x: 287, y: 58, width: 7, height: 6)), 5)
        XCTAssertTrue((inked(CGRect(x: 141, y: 13, width: 5, height: 3)), inked(CGRect(x: 146, y: 58, width: 7, height: 6))) == (0, 0))
        let wide = try alpha(395)
        XCTAssertTrue((wide(19, 50), wide(21, 50), wide(418, 50)) == (0, 26, 26))
    }

    func test_tableFrameAndHandleInk() throws {
        func tablePx(border: CGFloat, dark: Bool = false) throws -> (Int, Int) -> [UInt8] {
            let g = DocumentTableFrameInk.Geometry(
                width: 3 * border + 200, height: 3 * border + 60, border: border, headerHeight: 2 * border + 30,
                cells: [.init(rect: CGRect(x: 100 + 2 * border, y: 30 + 2 * border, width: 100, height: 30), color: RGBAColor(red: 0, green: 0, blue: 1))],
                verticals: border > 0 ? [100 + border] : [], horizontals: border > 0 ? [30 + border] : [], dark: dark)
            let p = DocumentTableFrameInk().paint(g)
            return try renderRGBA(size: CGSize(width: 220, height: 80), dark: dark) {
                _ = LoomContextPaint.group([p.under, p.over]).draw(in: $0, dirtyRect: CGRect(x: 0, y: 0, width: 220, height: 80), flipped: true)
            }
        }
        let light = try tablePx(border: 1)
        XCTAssertEqual(light(50, 15), [13, 13, 13, 26])
        XCTAssertEqual(light(50, 50), [0, 0, 0, 0])
        XCTAssertEqual(light(101, 50), [224, 224, 224, 255])
        XCTAssertEqual(light(150, 50), [0, 0, 255, 255])
        XCTAssertEqual(try tablePx(border: 1, dark: true)(101, 50), [69, 69, 69, 255])
        let borderless = try tablePx(border: 0)
        XCTAssertEqual(borderless(150, 50), [0, 0, 255, 255])
        XCTAssertEqual(borderless(99, 50), [0, 0, 0, 0])

        let accent = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), dot = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), activeDot = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        func handlePx(_ handles: [DocumentTableHandleInk.Handle]) throws -> (Int, Int) -> [UInt8] {
            let ink = DocumentTableHandleInk()
            ink.prepare(handles, size: CGSize(width: 40, height: 40), accent: accent, dot: dot, activeDot: activeDot)
            return try renderRGBA(size: CGSize(width: 40, height: 40)) { _ = ink.paint.draw(in: $0, dirtyRect: CGRect(x: 0, y: 0, width: 40, height: 40), flipped: true) }
        }
        let rowH = try handlePx([.init(rect: CGRect(x: 0, y: 0, width: 17, height: 40), active: true, column: false)])
        XCTAssertTrue((rowH(15, 1), rowH(0, 0), rowH(8, 20)) == ([0, 0, 255, 255], [0, 0, 0, 0], [0, 255, 0, 255]))
        let colH = try handlePx([.init(rect: CGRect(x: 0, y: 0, width: 40, height: 17), active: true, column: true)])
        XCTAssertTrue((colH(1, 1), colH(0, 16), colH(13, 8)) == ([0, 0, 255, 255], [0, 0, 0, 0], [0, 255, 0, 255]))
        let idleH = try handlePx([.init(rect: CGRect(x: 0, y: 0, width: 17, height: 40), active: false, column: false)])
        XCTAssertTrue((idleH(15, 1), idleH(8, 20)) == ([0, 0, 0, 0], [255, 0, 0, 255]))
    }
}
