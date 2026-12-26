import AppKit
import ChatCore
import ChatModeTypes
import Colors
import FoundationUtils
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore
import LoomUI
import TelegramTheme
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

extension ChatLoomDrawnHostTextTests {
    private func canvas(_ size: CGSize) throws -> CGContext {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        return ctx
    }
    private func alpha(_ ctx: CGContext, _ x: Int, _ y: Int) -> UInt8 { (ctx.makeImage()?.dataProvider?.data as Data?)![y * ctx.bytesPerRow + x * 4 + 3] }

    func testQuoteBlocksFillTheFullPassOnly() throws {
        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: PlatformColor(0x0000ff).cgColor), space: 4)
        let code = TextViewBlockQuoteData(id: 2, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: PlatformColor.black.cgColor), isCode: true, space: 4, header: LoomCoreTextBackend.LabelLayout(.init("swift", font: .medium(.text), color: PlatformColor(0xff0000).cgColor)))
        let qt = "A quoted line of text\nlet value = 42"
        let qLayout = measured(string(qt, [((qt as NSString).range(of: "A quoted line of text"), [TextInputAttributes.quote: quote]), ((qt as NSString).range(of: "let value = 42"), [TextInputAttributes.quote: code, TextInputAttributes.code: "swift", TextInputAttributes.monospace: true as NSNumber])]))
        let qPainter = try XCTUnwrap(painter(qLayout)), size = CGSize(width: ceil(qLayout.layoutSize.width) + 4, height: ceil(qLayout.layoutSize.height) + 4), inside = qLayout.quotes[0].frame
        let full = try canvas(size), only = try canvas(size)
        var calls = 0
        qPainter.draw(full, .full) { calls += 1 }
        qPainter.draw(only, .glyphsOnly) { calls += 1 }
        XCTAssertTrue(calls == 2 && alpha(full, Int(inside.midX), Int(inside.maxY - 2)) > 0 && alpha(only, Int(inside.midX), Int(inside.maxY - 2)) == 0)
    }

    func testFoldArrowTurnsAndTheCollapsedTextFades() throws {
        for expanded in [false, true] {
            let view = try ChatDecorationProbe.view("QuoteFoldArrow(color: \"#ff0000\", expanded: \(expanded))")
            for scale: CGFloat in [1, 2] {
                let ink = try ChatDecorationProbe.pixels(view, scale: scale)
                func tip(_ y: CGFloat) -> UInt8 { ink.bytes[(Int((y + 0.5) * scale) * ink.width + Int(5 * scale)) * 4 + 3] }
                XCTAssertTrue(expanded ? tip(2) > 120 && tip(6) < 80 : tip(4) > 120 && tip(0) < 80)
            }
        }

        let text = (0 ..< 6).map { "Collapsed quote line \($0)" }.joined(separator: "\n")
        let layout = measured(string(text, [(NSRange(location: 0, length: (text as NSString).length), [TextInputAttributes.quote: TextViewBlockQuoteData(id: 3, colors: .init(main: PlatformColor(0x0000ff).cgColor), space: 4, collapsable: true)])]))
        let size = CGSize(width: layout.layoutSize.width, height: layout.lines[1].frame.maxY + 8), fadeOrigin = layout.lines[0].frame.maxY + 2
        let fold = ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: fadeOrigin)
        let painter = try XCTUnwrap(self.painter(layout, fold: fold))
        let layeredPainter = try XCTUnwrap(self.painter(layout, fold: ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: fadeOrigin, layered: true)))
        let canvasSize = CGSize(width: ceil(layout.layoutSize.width) + 4, height: ceil(layout.layoutSize.height) + 4), ctx = try canvas(canvasSize), layered = try canvas(canvasSize)
        for (painter, ctx) in [(painter, ctx), (layeredPainter, layered)] { painter.draw(ctx, .full) { ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: canvasSize)) } }
        func blue(_ ctx: CGContext) -> UInt8 { (ctx.makeImage()?.dataProvider?.data as Data?)![6 * ctx.bytesPerRow + 20 * 4 + 2] }
        XCTAssertTrue(blue(ctx) > 0 && blue(layered) == 0)
        let fadeY = Int(fadeOrigin + 3)
        XCTAssertTrue(alpha(ctx, Int(size.width / 2), Int(size.height - 2)) < 64 && alpha(ctx, Int(size.width / 2), Int(size.height + 4)) == 0 && alpha(ctx, 20, 6) == 255)
        XCTAssertTrue(alpha(ctx, Int(size.width * 0.5), fadeY) == 255 && alpha(ctx, Int(size.width * 0.97), fadeY) < 64 && (64 ..< 230).contains(alpha(ctx, Int(size.width * 0.84), fadeY)))
    }
}
