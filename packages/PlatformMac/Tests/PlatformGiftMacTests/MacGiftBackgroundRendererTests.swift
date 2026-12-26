import XCTest
import CoreGraphics
import GiftBackgroundTestSupport
import PlatformGiftMac
@testable import UniqueGiftRenderer

extension Bitmap {
    init(image: CGImage) {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        if let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: MacGiftBackgroundRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            if let data = context.makeImage()?.dataProvider?.data as Data?, data.count == bytes.count {
                bytes = [UInt8](data)
            }
        }
        self.init(width: image.width, height: image.height, bytes: bytes)
    }
}

func makeCircleGlyph(asymmetric: Bool = false) -> CGImage {
    let size = UniqueGiftBackgroundRenderer.glyphPixelSize
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: MacGiftBackgroundRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(MacGiftBackgroundRenderer.color(0x204080))
    if asymmetric {
        context.fill(CGRect(x: 0, y: size / 2, width: size, height: size / 2))
    } else {
        context.fillEllipse(in: CGRect(x: 8, y: 8, width: size - 16, height: size - 16))
    }
    return MacGiftBackgroundRenderer.makeGlyphTemplate(from: context.makeImage()!)!
}

final class MacGiftBackgroundRendererTests: GiftBackgroundTestCase {
    private func draw(_ geometry: UniqueGiftBackgroundGeometry, _ glyph: CGImage?, _ scale: CGFloat) -> Bitmap {
        Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: glyph, scale: scale)!)
    }

    func testGradientRunsFromCenterToEdgeColor() { checkGradientRunsFromCenterToEdgeColor { draw($0, nil, $1) } }

    func testPatternRepeatsWithTheTintFormulaAtEveryScale() { checkPatternRepeatsWithTheTintFormulaAtEveryScale { draw($0, $1 ? makeCircleGlyph() : nil, $2) } }

    func testGlyphsAreDrawnUpright() { checkGlyphsAreDrawnUpright { draw($0, $1 ? makeCircleGlyph(asymmetric: true) : nil, 1) } }

    func testGrayGlyphMaskRendersTheSameAsTheTemplate() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 112.0, height: 133.0), giftCenterY: 44.0, cornerRadius: 10.0)
        let template = makeCircleGlyph()
        let glyph = MacGiftGlyph(image: template)!
        XCTAssertEqual(glyph.mask.colorSpace?.model, .monochrome)
        XCTAssertEqual(glyph.mask.alphaInfo, .none)
        let fromTemplate = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: template, scale: 2.0)!)
        let fromMask = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: glyph.mask, scale: 2.0)!)
        XCTAssertEqual(fromTemplate.bytes, fromMask.bytes)
    }

    func testOverlappingGlyphsAccumulateLikeSourceOver() {
        let template = makeCircleGlyph()
        let mask = MacGiftBackgroundRenderer.makeGlyphMask(from: template)!
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setBlendMode(.screen)
        for _ in 0 ..< 2 {
            context.saveGState()
            context.setAlpha(0.5)
            context.draw(mask, in: CGRect(x: -48.0, y: -48.0, width: 96.0, height: 96.0))
            context.restoreGState()
        }
        let value = context.data!.load(as: UInt8.self)
        XCTAssertLessThanOrEqual(abs(Int(value) - 191), 1)
    }

    func testRendersIntoTheTargetColorSpace() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 0.0)
        let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let image = MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: nil, scale: 1.0, colorSpace: displayP3)!
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
        let converted = Bitmap(image: image)
        let reference = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: nil, scale: 1.0)!)
        for (x, y) in [(30, 30), (0, 0), (59, 59), (10, 45)] {
            let a = converted.pixel(x, y)
            assertColor(a, (reference.pixel(x, y).r, reference.pixel(x, y).g, reference.pixel(x, y).b), tolerance: 2)
        }
        let gray = CGColorSpaceCreateDeviceGray()
        XCTAssertEqual(MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: nil, scale: 1.0, colorSpace: gray)!.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testPortableDrawingLooksTheSame() throws {
        let glyph = try XCTUnwrap(MacGiftGlyph(image: makeCircleGlyph()))
        let portableGlyph = try XCTUnwrap(UniqueGiftGlyphMask(width: glyph.mask.width, height: glyph.mask.height, premultipliedRGBA: Data(Bitmap(image: glyph.template).bytes)))
        let shapes: [UniqueGiftBackgroundGeometry] = [
            .item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 10.0),
            .item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 8.0, patternOnly: true),
            .header(size: CGSize(width: 380.0, height: 290.0)),
            .profile(size: CGSize(width: 300.0, height: 240.0), avatarCenter: CGPoint(x: 150.0, y: 90.0), avatarSize: 90.0, defaultHeight: 240.0, gradientCenter: CGPoint(x: 0.5, y: 0.4)),
        ]
        for geometry in shapes {
            for scale in [1.0, 2.0] as [CGFloat] {
                let native = Bitmap(image: try XCTUnwrap(MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: glyph.mask, scale: scale)))
                let portable = Bitmap(try XCTUnwrap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: portableGlyph, scale: scale)))
                XCTAssertEqual([native.width, native.height], [portable.width, portable.height])
                let differences = zip(native.bytes, portable.bytes).map { abs(Int($0) - Int($1)) }
                XCTAssertLessThanOrEqual(Double(differences.reduce(0, +)) / Double(differences.count), 1.0, "\(geometry.size) \(scale)")
                XCTAssertLessThanOrEqual(Double(differences.filter { $0 > 4 }.count) / Double(differences.count), 0.02, "\(geometry.size) \(scale)")
            }
        }
    }

    func testPlaceholderKeepsOnlyTheRoundedEdgeColor() throws {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60.0, height: 40.0), giftCenterY: 20.0, cornerRadius: 10.0)
        let bitmap = Bitmap(image: try XCTUnwrap(MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: makeCircleGlyph(), scale: 2.0, placeholder: true)))
        XCTAssertEqual(bitmap.pixel(0, 0).a, 0)
        for (x, y) in [(60, 40), (60, 1), (118, 40)] { assertColor(bitmap.pixel(x, y), channels(colors.edge), tolerance: 1) }
    }
}
