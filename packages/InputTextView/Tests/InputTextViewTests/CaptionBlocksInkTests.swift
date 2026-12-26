import XCTest
import LoomUI
import AppKit
import LoomAppKit; import Colors
@testable import InputTextView

final class CaptionBlocksInkTests: XCTestCase {
    private let red = PlatformColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)
    private let green = PlatformColor(red: 0.1, green: 0.7, blue: 0.2, alpha: 1)
    private let frame = CGRect(x: 4, y: 2, width: 120, height: 60)
    private let size = CGSize(width: 130, height: 70)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func canvas() throws -> CGContext {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    private func pixel(_ ctx: CGContext, _ x: Int, _ y: Int) -> [Int] {
        guard let image = ctx.makeImage(), let data = image.dataProvider?.data as Data? else { return [0, 0, 0, 0] }
        let offset = y * image.bytesPerRow + x * 4
        return (0 ..< 4).map { Int(data[offset + $0]) }
    }

    private func draw(_ data: TextViewBlockQuoteData) throws -> CGContext {
        let ink = try XCTUnwrap(CaptionBlocksInk(blocks: [(frame: frame, data: data)], size: size))
        let ctx = try canvas()
        ink.ink.draw(in: ctx, dirtyRect: ctx.boundingBoxOfClipPath, flipped: true)
        return ctx
    }

    func testTheFadeOfACollapsedQuoteKeepsTheLinesAboveTheLastOne() throws {
        let ctx = try canvas(), image = try XCTUnwrap(try XCTUnwrap(QuoteFadeInk(size: size, origin: 40.5)).ink.renderedImage(scale: 1))
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        XCTAssertEqual([1, 20, 39, 40, 41, 68].map { [pixel(ctx, 5, Int(size.height) - 1 - $0)[3], pixel(ctx, 128, Int(size.height) - 1 - $0)[3]] }, [[255, 255], [255, 255], [255, 255], [255, 255], [255, 0], [255, 0]])
    }

    func testNoBlocksPrepareNoInk() {
        XCTAssertNil(CaptionBlocksInk(blocks: [], size: size))
    }

    func testQuoteBlockFillsItsBodyAndDrawsASolidStripe() throws {
        let ctx = try draw(TextViewBlockQuoteData(id: 1, colors: .init(main: red.cgColor, secondary: nil, tertiary: nil)))
        let stripe = pixel(ctx, 5, 30)
        XCTAssertEqual(stripe[3], 255, "the stripe is opaque")
        XCTAssertGreaterThan(stripe[0], 200, "the stripe takes the main colour")
        let body = pixel(ctx, 60, 50)
        XCTAssertTrue((20 ... 32).contains(body[3]), "the body is the main colour at 10%, got \(body)")
        XCTAssertEqual(pixel(ctx, 127, 66)[3], 0, "nothing draws outside the block")
    }

    func testSecondaryColourDashesTheStripe() throws {
        let ctx = try draw(TextViewBlockQuoteData(id: 2, colors: .init(main: red.cgColor, secondary: green.cgColor, tertiary: nil)))
        let dash = pixel(ctx, 5, 2 + 11)
        XCTAssertGreaterThan(dash[1], dash[0], "a dash takes the secondary colour, got \(dash)")
        let gap = pixel(ctx, 5, 2 + 20)
        XCTAssertGreaterThan(gap[0], gap[1], "between dashes the main colour shows, got \(gap)")
    }

    func testHeaderWithoutAFontStillDrawsTheChrome() throws {
        let header = LoomCoreTextBackend.LabelLayout(.init(input: NSAttributedString(string: "swift")))
        let ctx = try draw(TextViewBlockQuoteData(id: 4, colors: .init(main: red.cgColor, secondary: nil, tertiary: nil), header: header))
        XCTAssertEqual(pixel(ctx, 5, 40)[3], 255, "the stripe still draws when the header string carries no font")
    }

    func testCodeBlockWithHeaderDrawsTheBarAndTitle() throws {
        let header = LoomCoreTextBackend.LabelLayout(.init("swift", font: .medium(.text), color: red.cgColor))
        let ctx = try draw(TextViewBlockQuoteData(id: 3, colors: .init(main: red.cgColor, secondary: nil, tertiary: green.cgColor), isCode: true, header: header))
        let bar = pixel(ctx, 80, 2 + 20)
        let body = pixel(ctx, 80, 2 + 40)
        XCTAssertGreaterThan(bar[3], body[3], "the header bar is drawn above the code body")
        let title = (12 ..< 40).map { x in (6 ..< 20).map { pixel(ctx, x, $0)[3] }.max() ?? 0 }.max() ?? 0
        XCTAssertGreaterThan(title, 200, "the header title is drawn")
    }
}
