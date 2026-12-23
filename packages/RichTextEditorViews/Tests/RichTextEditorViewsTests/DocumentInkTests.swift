import AppKit
import Colors
import LoomAppKit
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
            canvas.editorAppearance = EditorAppearance {
                ($0.linkColor, $0.isDark) = (PlatformColor(red: 1, green: 0, blue: 0), dark)
            }
            canvas.layoutSubtreeIfNeeded()
            let size = canvas.bounds.size
            let px = try renderRGBA(size: size, dark: dark) {
                for ink in [canvas.decorations.quotes, canvas.decorations.code, canvas.decorations.marks] { _ = ink.paint.draw(in: $0, dirtyRect: CGRect(origin: .zero, size: size), flipped: true) }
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
            var facts = DocumentTableFrame(border: border, columns: [100, 100], rows: [30, 30], cells: [.init(row: 1, column: 1, color: "#0000FFFF")])
            let size = CGSize(width: 220, height: 80), theme = dark ? LoomTheme.dark : LoomTheme.light
            let under = DocumentInk<DocumentTableFrame>().prepare(facts, size: size, theme: theme)
            facts.over = true
            let over = DocumentInk<DocumentTableFrame>().prepare(facts, size: size, theme: theme)
            return try renderRGBA(size: size, dark: dark) {
                _ = LoomContextPaint.group([under, over]).draw(in: $0, dirtyRect: CGRect(origin: .zero, size: size), flipped: true)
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

        var theme = LoomTheme.light
        theme.colors["editorTableSelection"] = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        theme.colors["editorTableHandleDot"] = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        theme.colors["editorTableHandleDotActive"] = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        func handlePx(_ selection: String) throws -> (Int, Int) -> [UInt8] {
            let size = CGSize(width: 80, height: 80)
            let facts = DocumentTableControls(table: .init(x: 30, y: 10, border: 0, radius: 8, columns: [40], rows: [40]), rows: .init(0...0),
                                              columns: .init(0...0), selection: selection, controls: true)
            let paint = DocumentInk<DocumentTableControls>().prepare(facts, size: size, theme: theme)
            return try renderRGBA(size: size) { _ = paint.draw(in: $0, dirtyRect: CGRect(origin: .zero, size: size), flipped: true) }
        }
        let rows = try handlePx("rows"), columns = try handlePx("columns"), idle = try handlePx("none")
        XCTAssertTrue((rows(16, 11), rows(1, 10), rows(9, 30)) == ([0, 0, 255, 255], [0, 0, 0, 0], [0, 255, 0, 255]))
        XCTAssertTrue((columns(31, 51), columns(30, 66), columns(43, 58)) == ([0, 0, 255, 255], [0, 0, 0, 0], [0, 255, 0, 255]))
        XCTAssertTrue((idle(16, 11), idle(9, 30), idle(50, 10)) == ([0, 0, 0, 0], [255, 0, 0, 255], [0, 0, 0, 0]))
        XCTAssertEqual(rows(50, 9), [0, 0, 255, 255])
    }
}
