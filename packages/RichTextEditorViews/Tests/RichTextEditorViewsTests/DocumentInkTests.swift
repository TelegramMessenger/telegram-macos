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

    func test_blockDecorationsDayAndNight() throws {
        let long = (1 ... 5).map { para("q\($0)", "Line \($0)") }
        let blocks: [Block] = [.blockQuote(BlockQuote(id: BlockID("q"), children: long)), codeBlock("c", "let a = 1"),
                               .pullQuote(PullQuote(id: BlockID("p"), runs: [TextRun(text: "Hi")], author: [])),
                               para("done", "Done", list: ListMembership(marker: .checklist, checked: true))]
        for dark in [false, true] {
            let canvas = makeCanvas(blocks, width: 400)
            let link = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            canvas.editorAppearance = EditorAppearance(linkColor: link, defaultForeground: .labelColor, isDark: dark)
            canvas.layoutSubtreeIfNeeded()
            let size = canvas.bounds.size
            let px = try renderRGBA(size: size, dark: dark) {
                for ink in [canvas.decorationsBelow, canvas.decorationsAbove] { ink.draw(in: $0, dirtyRect: CGRect(origin: .zero, size: size), flipped: true) }
            }
            let frames = canvas.boxes.map(\.frame)
            func alpha(_ index: Int, _ x: CGFloat) -> UInt8 { px(Int(frames[index].minX + x), Int(frames[index].midY))[3] }
            XCTAssertEqual([alpha(0, 1), alpha(0, 100), alpha(1, 100), alpha(2, 1), alpha(2, 184)], [255, 26, 64, 0, 26])
            XCTAssertEqual(px(Int(frames[1].minX) + 1, Int(frames[1].midY)), [255, 0, 0, 255])
            XCTAssertEqual(px(Int(frames[1].minX) + 100, Int(frames[1].midY))[0], dark ? 0 : 64)
            let toggle = try XCTUnwrap(canvas.decorationFrame("hit", of: canvas.boxes[0]))
            XCTAssertTrue(canvas.quoteToggle(at: CGPoint(x: toggle.midX, y: toggle.midY)) === canvas.boxes[0])
            XCTAssertGreaterThan(px(Int(toggle.midX), Int(toggle.minY) + 11)[3], 200)
            let check = try XCTUnwrap(canvas.decorationFrame("hit", of: canvas.boxes[3]))
            XCTAssertEqual(px(Int(check.minX) + 6, Int(check.midY) - 4), [255, 0, 0, 255])
        }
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
