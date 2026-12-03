import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LegacyStrikeTests: XCTestCase {
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ink = LoomTheme.rgb(0x202020)

    private func key(_ text: String, strike: Bool = true, legacy: Bool) -> TextKey {
        TextKey(text: text, font: FontSpec(), lineLimit: 0, align: .start, strike: strike, underline: false, legacyStrike: legacy)
    }

    private func render(_ box: TextBox, extra: ((CGContext) -> Void)? = nil) throws -> Data {
        let scale: CGFloat = 2
        let width = Int(ceil(box.size.width * scale)) + 8, height = Int(ceil(box.size.height * scale)) + 8
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: LoomBitmap.bgra))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: 2, y: 2)
        box.draw(in: ctx, color: ink, height: box.size.height, backingScale: scale)
        if let extra {
            ctx.setFillColor(ink)
            extra(ctx)
        }
        let data = try XCTUnwrap(ctx.data)
        return Data(bytes: data, count: width * height * 4)
    }

    private func texts(_ source: String) throws -> (LoomView, [Element]) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.updateNow()
        var found: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .text { found.append($0) } }
        return (view, found)
    }

    func testTheModifierCompilesIntoTheStyleAndStaysOffByDefault() throws {
        let (_, found) = try texts("VStack { Text(\"a\").strikethrough().strikeStyle(\"legacy\"); Text(\"b\").strikethrough(); Text(\"c\").strikeStyle(\"system\") }")
        XCTAssertEqual(found.map { $0.style.legacyStrike }, [true, false, false])
        XCTAssertEqual(found.map { ($0.textLayout as? TextBox)?.legacyStrikes.count }, [1, 0, 0])
    }

    func testWithoutTheOptInCoreTextKeepsTheStrikethroughAttribute() {
        let box = TextSystem(theme: .light).box(for: key("Old price", legacy: false))
        XCTAssertTrue(box.legacyStrikes.isEmpty)
        XCTAssertNotNil(box.attributed(NSRange(location: 0, length: 3))?.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
    }

    func testTheLegacyLineIsAOnePointFillAtHalfTheCapHeightAboveTheBaseline() throws {
        let system = TextSystem(theme: .light)
        let struck = system.box(for: key("Old price", legacy: true))
        let plain = system.box(for: key("Old price", strike: false, legacy: false))
        XCTAssertEqual(struck.legacyStrikes.count, 1)
        let font = LoomTheme.light.font(FontSpec())
        XCTAssertEqual(struck.legacyStrikes[0].cap, CTFontGetCapHeight(font), accuracy: 0.0001)
        let line = struck.lines[0], o = struck.origins[0]
        let lower = floor(CTLineGetOffsetForStringIndex(line, 0, nil))
        let upper = ceil(CTLineGetOffsetForStringIndex(line, 9, nil))
        let expected = try render(plain) { ctx in
            ctx.fill(CGRect(x: o.x + lower, y: o.y - CTFontGetCapHeight(font) / 2, width: upper - lower, height: 1))
        }
        XCTAssertEqual(try render(struck), expected)
        XCTAssertNotEqual(try render(struck), try render(system.box(for: key("Old price", legacy: false))))
    }

    func testSpanStrikesUseTheirRunsFontAndColourAndCopyStillCarriesTheStrike() throws {
        let (view, found) = try texts("VStack { Text { Span(\"was \").strikethrough(); Span(\"bold\").bold().color(\"#cc2233\").strikethrough(); Span(\" now\") }.strikeStyle(\"legacy\") }")
        _ = view
        let box = try XCTUnwrap(found.first?.textLayout as? TextBox)
        XCTAssertEqual(box.legacyStrikes.map { $0.range }, [NSRange(location: 0, length: 4), NSRange(location: 4, length: 4)])
        XCTAssertNotNil(box.legacyStrikes[0].ink)
        XCTAssertNotNil(box.legacyStrikes[1].ink)
        XCTAssertNotEqual(box.legacyStrikes[0].ink, box.legacyStrikes[1].ink)
        XCTAssertEqual(box.legacyStrikes[1].color, LoomTheme.rgb(0xcc2233))
        XCTAssertGreaterThan(box.legacyStrikes[1].cap, 0)
        XCTAssertEqual(box.legacyStrikes[0].cap, CTFontGetCapHeight(LoomTheme.light.font(FontSpec())), accuracy: 0.0001)
        let copied = try XCTUnwrap(box.attributed(NSRange(location: 0, length: box.string.length)))
        XCTAssertNotNil(copied.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        XCTAssertNotNil(copied.attribute(.strikethroughStyle, at: 5, effectiveRange: nil))
        XCTAssertNil(copied.attribute(.strikethroughStyle, at: 9, effectiveRange: nil))
        for line in box.lines {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                XCTAssertNil((CTRunGetAttributes(run) as NSDictionary)[NSAttributedString.Key.strikethroughStyle.rawValue], "Core Text must not draw the line")
            }
        }
    }

    func testALegacyStruckTextNeverSplitsIntoLetters() {
        let box = TextSystem(theme: .light).box(for: key("Old", legacy: true))
        XCTAssertNil(LoomLetters(box: box, color: ink, bounds: CGRect(x: 0, y: 0, width: 100, height: 20), scale: 2, inset: Insets(), align: .start, space: space))
    }
}
