import XCTest
import CoreGraphics
import PlatformGiftMac
@testable import UniqueGiftRenderer

struct Bitmap {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(image: CGImage) {
        self.width = image.width
        self.height = image.height
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        if let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: MacGiftBackgroundRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            if let data = context.makeImage()?.dataProvider?.data as Data?, data.count == bytes.count {
                bytes = [UInt8](data)
            }
        }
        self.bytes = bytes
    }

    init(_ pixels: UniqueGiftPixels) {
        (width, height) = (pixels.width, pixels.height)
        bytes = (0 ..< pixels.width * pixels.height).flatMap { index -> [UInt8] in
            let offset = index / pixels.width * pixels.bytesPerRow + index % pixels.width * 4
            return [pixels.bgra[offset + 2], pixels.bgra[offset + 1], pixels.bgra[offset], pixels.bgra[offset + 3]]
        }
    }

    init(width: Int, height: Int, bytes: [UInt8]) {
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let offset = (y * self.width + x) * 4
        return (Int(self.bytes[offset]), Int(self.bytes[offset + 1]), Int(self.bytes[offset + 2]), Int(self.bytes[offset + 3]))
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

private func channels(_ rgb: UInt32) -> (Int, Int, Int) {
    return (Int((rgb >> 16) & 0xff), Int((rgb >> 8) & 0xff), Int(rgb & 0xff))
}

final class MacGiftBackgroundRendererTests: XCTestCase {
    let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)

    func assertColor(_ pixel: (r: Int, g: Int, b: Int, a: Int), _ expected: (Int, Int, Int), tolerance: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(pixel.r - expected.0), tolerance, "r \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.g - expected.1), tolerance, "g \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.b - expected.2), tolerance, "b \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertEqual(pixel.a, 255, file: file, line: line)
    }

    func testGradientRunsFromCenterToEdgeColor() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 0.0)
        let bitmap = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: nil, scale: 2.0)!)
        XCTAssertEqual(bitmap.width, 220)
        XCTAssertEqual(bitmap.height, 308)
        assertColor(bitmap.pixel(110, 120), channels(colors.center), tolerance: 2)
        assertColor(bitmap.pixel(219, 307), channels(colors.edge), tolerance: 1)
        let topLeft = bitmap.pixel(0, 0)
        let rho = sqrt(pow(55.0 / 77.0, 2.0) + pow(60.0 / 94.0, 2.0))
        let centerChannels = channels(colors.center)
        let edgeChannels = channels(colors.edge)
        assertColor(topLeft, (Int((CGFloat(centerChannels.0) + CGFloat(edgeChannels.0 - centerChannels.0) * rho).rounded()), Int((CGFloat(centerChannels.1) + CGFloat(edgeChannels.1 - centerChannels.1) * rho).rounded()), Int((CGFloat(centerChannels.2) + CGFloat(edgeChannels.2 - centerChannels.2) * rho).rounded())), tolerance: 2)
        let midway = bitmap.pixel(110, 120 + 94)
        assertColor(midway, ((centerChannels.0 + edgeChannels.0) / 2, (centerChannels.1 + edgeChannels.1) / 2, (centerChannels.2 + edgeChannels.2) / 2), tolerance: 3)
    }

    func testPatternRepeatsWithTheTintFormulaAtEveryScale() {
        for (size, scale) in [(CGSize(width: 114.0, height: 114.0), 2.0), (CGSize(width: 90.0, height: 140.0), 1.0), (CGSize(width: 90.0, height: 140.0), 2.0), (CGSize(width: 600.0, height: 240.0), 1.0), (CGSize(width: 600.0, height: 240.0), 2.0)] as [(CGSize, CGFloat)] {
            let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
            func render(glyph: CGImage? = makeCircleGlyph(), patternOnly: Bool = false) -> Bitmap {
                return Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: .item(size: size, giftCenterY: center.y, cornerRadius: 16.0, patternOnly: patternOnly), colors: colors, glyph: glyph, scale: scale)!)
            }
            let plain = render(glyph: nil)
            let patterned = render()
            let transparent = render(patternOnly: true)
            XCTAssertEqual([plain.width, plain.height], [Int(size.width * scale), Int(size.height * scale)])
            XCTAssertTrue(render(glyph: nil, patternOnly: true).bytes.allSatisfy { $0 == 0 })
            XCTAssertEqual([plain, patterned, transparent].map { $0.pixel(0, 0).a + $0.pixel($0.width - 1, $0.height - 1).a }, [0, 0, 0])
            XCTAssertEqual([plain, patterned, transparent].map { $0.pixel($0.width / 2, 0).a }, [255, 255, 0])
            XCTAssertTrue(patterned.pixel(plain.width / 2, plain.height / 2) == plain.pixel(plain.width / 2, plain.height / 2))
            XCTAssertEqual(transparent.pixel(plain.width / 2, plain.height / 2).a, 0)
            let items = UniqueGiftBackgroundGeometry.item(size: size, giftCenterY: center.y, cornerRadius: 16.0).patternItems().filter { CGRect(origin: .zero, size: size).insetBy(dx: 2.0, dy: 2.0).contains($0.frame) }
            XCTAssertGreaterThan(items.count, 3)
            for item in items {
                let (x, y) = (Int(item.frame.midX * scale), Int(item.frame.midY * scale))
                let alpha = 0.6 * max(0.0, 1.0 - hypot((item.frame.midX - center.x) / 190.0, (item.frame.midY - center.y) / (size.height / 2.0))) * 0.8
                let blend = { (base: Int, tint: Int) in Int((CGFloat(base) * (1.0 - alpha) + CGFloat(tint) * alpha).rounded()) }
                let base = plain.pixel(x, y)
                let pattern = channels(colors.pattern)
                assertColor(patterned.pixel(x, y), (blend(base.r, pattern.0), blend(base.g, pattern.1), blend(base.b, pattern.2)), tolerance: 3)
                XCTAssertLessThanOrEqual(abs(transparent.pixel(x, y).a - Int(alpha * 255.0)), 3)
            }
        }
    }

    func testGlyphsAreDrawnUpright() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 200.0, height: 200.0), giftCenterY: 100.0, cornerRadius: 0.0)
        let plain = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: nil, scale: 1.0)!)
        let patterned = Bitmap(image: MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: makeCircleGlyph(asymmetric: true), scale: 1.0)!)
        let item = geometry.patternItems()[0].frame
        let top = (Int(item.midX), Int(item.minY + item.height * 0.25))
        let bottom = (Int(item.midX), Int(item.minY + item.height * 0.75))
        XCTAssertNotEqual(patterned.pixel(top.0, top.1).r, plain.pixel(top.0, top.1).r)
        XCTAssertEqual(patterned.pixel(bottom.0, bottom.1).r, plain.pixel(bottom.0, bottom.1).r)
    }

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
