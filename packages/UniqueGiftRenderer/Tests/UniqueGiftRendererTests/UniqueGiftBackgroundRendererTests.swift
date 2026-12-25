import XCTest
@testable import UniqueGiftRenderer

struct Bitmap {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ pixels: UniqueGiftPixels) {
        (width, height) = (pixels.width, pixels.height)
        bytes = (0 ..< pixels.width * pixels.height).flatMap { index -> [UInt8] in
            let offset = index / pixels.width * pixels.bytesPerRow + index % pixels.width * 4
            return [pixels.bgra[offset + 2], pixels.bgra[offset + 1], pixels.bgra[offset], pixels.bgra[offset + 3]]
        }
    }

    init(width: Int, height: Int, bytes: [UInt8]) {
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let offset = (y * self.width + x) * 4
        return (Int(self.bytes[offset]), Int(self.bytes[offset + 1]), Int(self.bytes[offset + 2]), Int(self.bytes[offset + 3]))
    }
}

func makeCircleGlyph(asymmetric: Bool = false) -> UniqueGiftGlyphMask {
    let size = UniqueGiftBackgroundRenderer.glyphPixelSize, middle = Double(size) / 2
    return UniqueGiftGlyphMask(width: size, height: size, alpha: (0 ..< size * size).map { index in
        let x = Double(index % size) + 0.5, y = Double(index / size) + 0.5
        if asymmetric { return y < middle ? 255 : 0 }
        return UInt8(255 * max(0, min(1, middle - 8 - hypot(x - middle, y - middle) + 0.5)))
    })!
}

private func channels(_ rgb: UInt32) -> (Int, Int, Int) {
    return (Int((rgb >> 16) & 0xff), Int((rgb >> 8) & 0xff), Int(rgb & 0xff))
}

final class UniqueGiftBackgroundRendererTests: XCTestCase {
    let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)

    func assertColor(_ pixel: (r: Int, g: Int, b: Int, a: Int), _ expected: (Int, Int, Int), tolerance: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(pixel.r - expected.0), tolerance, "r \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.g - expected.1), tolerance, "g \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.b - expected.2), tolerance, "b \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertEqual(pixel.a, 255, file: file, line: line)
    }

    func testGradientRunsFromCenterToEdgeColor() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 0.0)
        let bitmap = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 2.0)!)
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
            func render(glyph: UniqueGiftGlyphMask? = makeCircleGlyph(), patternOnly: Bool = false) -> Bitmap {
                return Bitmap(UniqueGiftBackgroundRenderer.render(geometry: .item(size: size, giftCenterY: center.y, cornerRadius: 16.0, patternOnly: patternOnly), colors: colors, glyph: glyph, scale: scale)!)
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
        let plain = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 1.0)!)
        let patterned = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: makeCircleGlyph(asymmetric: true), scale: 1.0)!)
        let item = geometry.patternItems()[0].frame
        let top = (Int(item.midX), Int(item.minY + item.height * 0.25))
        let bottom = (Int(item.midX), Int(item.minY + item.height * 0.75))
        XCTAssertNotEqual(patterned.pixel(top.0, top.1).r, plain.pixel(top.0, top.1).r)
        XCTAssertEqual(patterned.pixel(bottom.0, bottom.1).r, plain.pixel(bottom.0, bottom.1).r)
    }

    func testGlyphsAccumulateLikeSourceOverAndStopAtTheGlyphEdge() {
        let size = CGSize(width: 200.0, height: 200.0)
        var geometry = UniqueGiftBackgroundGeometry.item(size: size, giftCenterY: 100.0, cornerRadius: 0.0, patternOnly: true)
        geometry.patternIconScale = 2.0
        let solid = UniqueGiftGlyphMask(width: 96, height: 96, alpha: [UInt8](repeating: 255, count: 96 * 96))!
        let bitmap = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: solid, scale: 1.0)!)
        let items = geometry.patternItems()
        var overlaps = 0
        for index in stride(from: 0, to: 200 * 200, by: 7) {
            let (x, y) = (index % 200, index / 200)
            let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
            let covering = items.filter { $0.frame.insetBy(dx: 1.0, dy: 1.0).contains(point) }
            guard covering.count == items.filter({ $0.frame.insetBy(dx: -1.0, dy: -1.0).contains(point) }).count else { continue }
            let mask = 1.0 - covering.reduce(1.0) { $0 * (1.0 - $1.alpha) }
            let tint = 0.6 * max(0.0, 1.0 - hypot((point.x - 100.0) / 190.0, (point.y - 100.0) / 100.0))
            XCTAssertLessThanOrEqual(abs(bitmap.pixel(x, y).a - Int((255.0 * mask * tint).rounded())), 2, "\(x) \(y)")
            overlaps += covering.count > 1 ? 1 : 0
        }
        XCTAssertGreaterThan(overlaps, 0)
    }

    func testRoundedCornersCoverTheirArea() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 40.0, height: 40.0), giftCenterY: 20.0, cornerRadius: 20.0)
        let bitmap = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 2.0, placeholder: true)!)
        let covered = (0 ..< 80 * 80).reduce(0) { $0 + bitmap.pixel($1 % 80, $1 / 80).a }
        XCTAssertEqual(Double(covered) / 255.0, .pi * 1600.0, accuracy: 6.0)
        for index in 0 ..< 80 * 80 {
            let (x, y) = (index % 80, index / 80)
            XCTAssertEqual(bitmap.pixel(x, y).a, bitmap.pixel(79 - x, 79 - y).a)
        }
    }

    func testFractionalSizesKeepFaintEdgesInsideTheImage() {
        for scale in [1.0, 1.5, 2.0] as [CGFloat] {
            let size = CGSize(width: 100.3, height: 77.7)
            let pixels = UniqueGiftBackgroundRenderer.render(geometry: .item(size: size, giftCenterY: 40.0, cornerRadius: 9.4), colors: colors, glyph: makeCircleGlyph(), scale: scale)!
            XCTAssertEqual([pixels.width, pixels.height], [Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up))])
            XCTAssertEqual(pixels.bytesPerRow % 64, 0)
            let bitmap = Bitmap(pixels)
            XCTAssertEqual(bitmap.pixel(bitmap.width / 2, 0).a, 255)
            XCTAssertLessThan(bitmap.pixel(bitmap.width / 2, bitmap.height - 1).a, 255)
            for index in stride(from: 0, to: bitmap.bytes.count, by: 4) {
                XCTAssertLessThanOrEqual(bitmap.bytes[index ..< index + 3].max()!, bitmap.bytes[index + 3])
            }
        }
    }

    func testDegenerateInputs() {
        XCTAssertNil(UniqueGiftBackgroundRenderer.render(geometry: .item(size: .zero, giftCenterY: 0.0, cornerRadius: 0.0), colors: colors, glyph: nil, scale: 2.0))
        let sliver = UniqueGiftBackgroundRenderer.render(geometry: .item(size: CGSize(width: 0.4, height: 0.4), giftCenterY: 0.2, cornerRadius: 8.0), colors: colors, glyph: makeCircleGlyph(), scale: 1.0)
        XCTAssertEqual(sliver?.width, 1)
        let tiny = UniqueGiftGlyphMask(width: 1, height: 1, alpha: [255])
        XCTAssertNotNil(UniqueGiftBackgroundRenderer.render(geometry: .profile(size: CGSize(width: 300.0, height: 40.0), avatarCenter: CGPoint(x: 150.0, y: -30.0), avatarSize: 90.0, defaultHeight: 260.0, gradientCenter: CGPoint(x: 0.5, y: 0.5)), colors: colors, glyph: tiny, scale: 2.0))
    }

    func testColorsAreConvertedBeforeBlending() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 0.0)
        let plain = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 1.0)!)
        let swapped = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 1.0, convert: { SIMD3($0.z, $0.x, $0.y) })!)
        for (x, y) in [(30, 30), (0, 0), (59, 59), (10, 45)] {
            let (a, b) = (plain.pixel(x, y), swapped.pixel(x, y))
            XCTAssertTrue(b == (a.b, a.r, a.g, a.a))
        }
    }

    func testGlyphMaskReadsAlphaAndMakesAWhiteImage() {
        XCTAssertNil(UniqueGiftGlyphMask(width: 2, height: 2, alpha: [1, 2, 3]))
        XCTAssertNil(UniqueGiftGlyphMask(width: 0, height: 0, alpha: []))
        XCTAssertNil(UniqueGiftGlyphMask(width: -2, height: 2, alpha: []))
        XCTAssertNil(UniqueGiftGlyphMask(width: Int.max, height: 2, alpha: []))
        XCTAssertNil(UniqueGiftGlyphMask(width: 2, height: 1, premultipliedRGBA: Data([1, 2, 3, 4])))
        XCTAssertNil(UniqueGiftGlyphMask(width: 1, height: 1, premultipliedRGBA: Data([1, 2, 3, 4, 5])))
        XCTAssertNil(UniqueGiftGlyphMask(width: Int.max, height: 2, premultipliedRGBA: Data()))
        XCTAssertNil(UniqueGiftGlyphMask(width: Int.max / 2, height: 2, premultipliedRGBA: Data()))
        let bytes = Data([9, 9, 1, 2, 3, 4, 5, 6, 7, 200]).dropFirst(2)
        let mask = UniqueGiftGlyphMask(width: 1, height: 2, premultipliedRGBA: bytes)!
        XCTAssertEqual(mask.alpha, [4, 200])
        XCTAssertEqual(Bitmap(mask.whitePixels).bytes, [4, 4, 4, 4, 200, 200, 200, 200])
    }

    func testSolidPlaceholderFillMatchesExactColorAndCorners() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 24.0, height: 24.0), giftCenterY: 12.0, cornerRadius: 4.0)
        let bitmap = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 2.0, placeholder: true)!)
        assertColor(bitmap.pixel(24, 24), channels(colors.edge), tolerance: 0)
        assertColor(bitmap.pixel(24, 0), channels(colors.edge), tolerance: 0)
        assertColor(bitmap.pixel(24, 47), channels(colors.edge), tolerance: 0)
        XCTAssertEqual(bitmap.pixel(0, 0).a, 0)
        XCTAssertEqual(bitmap.pixel(47, 47).a, 0)
        XCTAssertEqual(bitmap.pixel(2, 2).a, bitmap.pixel(45, 45).a)
    }

    func testClippedAndOffscreenGlyphsRenderSafely() {
        var clipped = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 100.0, height: 60.0), giftCenterY: 10.0, cornerRadius: 0.0, patternOnly: true)
        clipped.patternIconScale = 2.0
        let asymmetric = makeCircleGlyph(asymmetric: true)
        let rendered = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: clipped, colors: colors, glyph: asymmetric, scale: 1.0)!)
        XCTAssertEqual(rendered.width, 100)
        XCTAssertEqual(rendered.height, 60)
        XCTAssertTrue(rendered.bytes.contains(where: { $0 != 0 }))
        var offscreen = clipped
        offscreen.patternCenter = CGPoint(x: -4000.0, y: -4000.0)
        let empty = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: offscreen, colors: colors, glyph: asymmetric, scale: 1.0)!)
        XCTAssertTrue(empty.bytes.allSatisfy { $0 == 0 })
    }

    func testZeroScaleGlyphFrameDoesNotTrap() {
        var geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 80.0, height: 80.0), giftCenterY: 40.0, cornerRadius: 0.0, patternOnly: true)
        geometry.patternIconScale = 0.0
        let bitmap = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: makeCircleGlyph(), scale: 1.0)!)
        XCTAssertEqual(bitmap.width, 80)
        XCTAssertEqual(bitmap.height, 80)
        XCTAssertTrue(bitmap.bytes.allSatisfy { $0 == 0 })
    }

    func testRendererMatchesReferenceByteForByteAcrossGeometriesAndScales() {
        let circle = makeCircleGlyph()
        let asymmetric = makeCircleGlyph(asymmetric: true)
        let emptyGlyph = UniqueGiftGlyphMask(width: 96, height: 96, alpha: [UInt8](repeating: 0, count: 96 * 96))!
        let solidGlyph = UniqueGiftGlyphMask(width: 96, height: 96, alpha: [UInt8](repeating: 255, count: 96 * 96))!
        let tinyGlyph = UniqueGiftGlyphMask(width: 1, height: 1, alpha: [255])!
        var overlapping = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 120.0, height: 120.0), giftCenterY: 60.0, cornerRadius: 12.0)
        overlapping.patternIconScale = 2.0
        var overlappingPatternOnly = overlapping
        overlappingPatternOnly.patternOnly = true
        var offscreen = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 80.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 8.0)
        offscreen.patternCenter = CGPoint(x: -4000.0, y: -4000.0)
        let cases: [(String, UniqueGiftBackgroundGeometry, UniqueGiftGlyphMask?, CGFloat, Bool)] = [
            ("odd-mirror", .item(size: CGSize(width: 35, height: 23), giftCenterY: 11.5, cornerRadius: 6), nil, 1, false),
            ("clipped-mirror", .profile(size: CGSize(width: 64, height: 32), avatarCenter: .zero, avatarSize: 12, defaultHeight: 32, gradientCenter: CGPoint(x: 0.25, y: 0.5)), nil, 1, false),
            ("off-axis", .profile(size: CGSize(width: 33, height: 25), avatarCenter: .zero, avatarSize: 12, defaultHeight: 25, gradientCenter: CGPoint(x: 0.37, y: 0.42)), nil, 1, false),
            ("item-plain", .item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 16.0), nil, 2.0, false),
            ("item-glyph", .item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 16.0), circle, 2.0, false),
            ("item-placeholder", .item(size: CGSize(width: 64.0, height: 64.0), giftCenterY: 32.0, cornerRadius: 20.0), circle, 2.0, true),
            ("item-patternOnly", .item(size: CGSize(width: 114.0, height: 114.0), giftCenterY: 57.0, cornerRadius: 16.0, patternOnly: true), asymmetric, 2.0, false),
            ("card-glyph", .item(size: CGSize(width: 240.0, height: 120.0), giftCenterY: 60.0, cornerRadius: 16.0), circle, 2.0, false),
            ("profile-glyph", .profile(size: CGSize(width: 220.0, height: 130.0), avatarCenter: CGPoint(x: 110.0, y: 45.0), avatarSize: 60.0, defaultHeight: 130.0, gradientCenter: CGPoint(x: 0.5, y: 0.5)), circle, 2.0, false),
            ("profile-offset", .profile(size: CGSize(width: 180.0, height: 90.0), avatarCenter: CGPoint(x: 87.3, y: 31.7), avatarSize: 50.0, defaultHeight: 140.0, gradientCenter: CGPoint(x: 0.42, y: 0.37)), asymmetric, 1.5, false),
            ("header-ext", .header(size: CGSize(width: 180.0, height: 110.0), patternCenterY: 52.0, topExtension: 20.0), circle, 1.0, false),
            ("message-1x", .message(size: CGSize(width: 150.0, height: 120.0), patternCenterY: 60.0, cornerRadius: 14.0), circle, 1.0, false),
            ("fractional-1.5x", .item(size: CGSize(width: 100.3, height: 77.7), giftCenterY: 40.0, cornerRadius: 9.4), circle, 1.5, false),
            ("fractional-2x", .item(size: CGSize(width: 63.7, height: 51.3), giftCenterY: 25.2, cornerRadius: 7.3), asymmetric, 2.0, false),
            ("overlapping-full", overlapping, solidGlyph, 1.0, false),
            ("overlapping-pattern", overlappingPatternOnly, circle, 1.0, false),
            ("empty-glyph", .item(size: CGSize(width: 90.0, height: 90.0), giftCenterY: 45.0, cornerRadius: 10.0), emptyGlyph, 2.0, false),
            ("tiny-glyph", .profile(size: CGSize(width: 120.0, height: 40.0), avatarCenter: CGPoint(x: 60.0, y: -15.0), avatarSize: 50.0, defaultHeight: 120.0, gradientCenter: CGPoint(x: 0.5, y: 0.5)), tinyGlyph, 2.0, false),
            ("offscreen-glyph", offscreen, circle, 1.0, false),
            ("sliver", .item(size: CGSize(width: 0.4, height: 0.4), giftCenterY: 0.2, cornerRadius: 8.0), circle, 1.0, false),
            ("zero-radius-3x", .item(size: CGSize(width: 50.0, height: 40.0), giftCenterY: 20.0, cornerRadius: 0.0), circle, 3.0, false)
        ]
        for (name, geometry, glyph, scale, placeholder) in cases {
            let actual = UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph, scale: scale, placeholder: placeholder)
            let expected = referenceRender(geometry: geometry, colors: colors, glyph: glyph, scale: scale, placeholder: placeholder)
            XCTAssertEqual(actual, expected, "mismatch in case \(name)")
        }
        let convertedActual = UniqueGiftBackgroundRenderer.render(geometry: .item(size: CGSize(width: 90.0, height: 80.0), giftCenterY: 40.0, cornerRadius: 12.0), colors: colors, glyph: circle, scale: 2.0, convert: { SIMD3($0.z, $0.x, $0.y) })
        let convertedExpected = referenceRender(geometry: .item(size: CGSize(width: 90.0, height: 80.0), giftCenterY: 40.0, cornerRadius: 12.0), colors: colors, glyph: circle, scale: 2.0, convert: { SIMD3($0.z, $0.x, $0.y) })
        XCTAssertEqual(convertedActual, convertedExpected)
    }
}

private func referenceRender(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyph: UniqueGiftGlyphMask?, scale: CGFloat, placeholder: Bool = false, convert: UniqueGiftBackgroundRenderer.ColorConversion = { $0 }) -> UniqueGiftPixels? {
    let width = Int((geometry.size.width * scale).rounded(.up)), height = Int((geometry.size.height * scale).rounded(.up))
    guard width > 0, height > 0 else { return nil }
    func scaled(_ r: CGRect) -> CGRect { CGRect(origin: CGPoint(x: r.origin.x * scale, y: r.origin.y * scale), size: CGSize(width: r.size.width * scale, height: r.size.height * scale)) }
    func components(_ rgb: UInt32) -> SIMD3<Double> { SIMD3(Double((rgb >> 16) & 0xff), Double((rgb >> 8) & 0xff), Double(rgb & 0xff)) / 255 }
    func pack(_ c: SIMD4<Float>) -> UInt32 { UInt32(c.w + 0.5) << 24 | UInt32(c.x + 0.5) << 16 | UInt32(c.y + 0.5) << 8 | UInt32(c.z + 0.5) }
    func unpack(_ p: UInt32) -> SIMD4<Float> { SIMD4(Float((p >> 16) & 0xff), Float((p >> 8) & 0xff), Float(p & 0xff), Float(p >> 24)) }
    func covering(_ s: CGFloat, _ e: CGFloat, _ limit: Int) -> Range<Int> {
        let f = min(limit, max(0, Int(s.rounded(.down))))
        return f ..< max(f, min(limit, Int(e.rounded(.up))))
    }
    func coverage1D(_ p: Int, _ s: CGFloat, _ e: CGFloat) -> Float { Float(max(0, min(e, CGFloat(p + 1)) - max(s, CGFloat(p)))) }
    func resampling(_ start: CGFloat, _ length: CGFloat, _ count: Int, _ limit: Int) -> (pixels: Range<Int>, taps: [(Int, [Float])]) {
        guard start.isFinite, length.isFinite, length > 0, count > 0, limit > 0 else { return (0 ..< 0, []) }
        let ratio = CGFloat(count) / length, reach = max(1, ratio), pixels = covering(start, start + length, limit)
        let taps: [(Int, [Float])] = pixels.map { pixel in
            let center = (CGFloat(pixel) + 0.5 - start) * ratio - 0.5
            let lo = Int((center - reach).rounded(.up)), hi = Int((center + reach).rounded(.down))
            guard lo <= hi else { return (0, []) }
            let sources = lo ... hi
            let ws = sources.map { reach - abs(CGFloat($0) - center) }
            let total = ws.reduce(0, +)
            guard total > 0 else { return (0, []) }
            let inside = sources.clamped(to: 0 ... count - 1)
            return (inside.lowerBound, inside.map { sources.contains($0) ? Float(ws[$0 - lo] / total) : 0 })
        }
        return (pixels, taps)
    }
    struct RefGlyph {
        let alpha: Float, cols: Range<Int>, rows: Range<Int>, rowTaps: [(Int, [Float])], firstRow: Int, samples: [Float]
    }
    struct RefPaint {
        let rows: Range<Int>, cols: Range<Int>, clip: CGRect, ramp: [SIMD4<Float>], center: SIMD2<Float>, slope: SIMD2<Float>, glyphs: [RefGlyph]?
    }
    let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder)
    var paints: [RefPaint] = []
    if let fill = layers.fill {
        let c = scaled(layers.bounds), color = SIMD4<Float>(SIMD4(convert(components(fill)), 1) * 255)
        paints.append(RefPaint(rows: covering(c.origin.y, c.origin.y + c.size.height, height), cols: covering(c.origin.x, c.origin.x + c.size.width, width), clip: c, ramp: [color], center: SIMD2(), slope: SIMD2(), glyphs: nil))
    }
    for layer in layers.gradients {
        let ell = scaled(CGRect(origin: layer.ellipse.center, size: layer.ellipse.radii)), c = scaled(layer.clip)
        let first = layer.stops.first!, last = layer.stops.last!
        let from = components(first.rgb), to = components(last.rgb)
        let conv = (0 ... 16).map { convert(from + (to - from) * (Double($0) / 16)) }
        let ramp = (0 ... 1024).map { step -> SIMD4<Float> in
            let pos = Double(step * 16) / 1024, idx = min(15, Int(pos))
            let col = conv[idx] + (conv[idx + 1] - conv[idx]) * (pos - Double(idx))
            let a = Double(first.alpha) + Double(last.alpha - first.alpha) * Double(step) / 1024
            return SIMD4<Float>(SIMD4(col * a, a) * 255)
        }
        let glyphs: [RefGlyph]? = layer.glyphMask.map { items in
            guard let g = glyph else { return [] }
            return items.map { item in
                let f = scaled(item.frame)
                let h = resampling(f.origin.x, f.size.width, g.width, width), v = resampling(f.origin.y, f.size.height, g.height, height)
                guard !v.pixels.isEmpty, !h.pixels.isEmpty else { return RefGlyph(alpha: Float(item.alpha), cols: h.pixels, rows: v.pixels, rowTaps: v.taps, firstRow: 0, samples: []) }
                var minR = g.height, maxR = -1
                for tap in v.taps where !tap.1.isEmpty { minR = min(minR, tap.0); maxR = max(maxR, tap.0 + tap.1.count - 1) }
                guard minR <= maxR else { return RefGlyph(alpha: Float(item.alpha), cols: h.pixels, rows: v.pixels, rowTaps: v.taps, firstRow: 0, samples: []) }
                var built: [Float] = []
                for y in minR ... maxR {
                    for tap in h.taps {
                        var sum: Float = 0
                        for (k, w) in tap.1.enumerated() { sum += Float(g.alpha[y * g.width + tap.0 + k]) * w }
                        built.append(sum / 255)
                    }
                }
                return RefGlyph(alpha: Float(item.alpha), cols: h.pixels, rows: v.pixels, rowTaps: v.taps, firstRow: minR, samples: built)
            }
        }
        paints.append(RefPaint(rows: covering(c.origin.y, c.origin.y + c.size.height, height), cols: covering(c.origin.x, c.origin.x + c.size.width, width), clip: c, ramp: ramp, center: SIMD2(Float(ell.origin.x), Float(ell.origin.y)), slope: SIMD2(1 / Float(ell.size.width), 1 / Float(ell.size.height)), glyphs: glyphs))
    }
    let bytesPerRow = (width * 4 + 63) & ~63
    var bgra = [UInt8](repeating: 0, count: bytesPerRow * height), line = [UInt32](repeating: 0, count: width), mask = [Float](repeating: 0, count: width)
    let bSize = scaled(layers.bounds).size, rad = Float(layers.cornerRadius * scale), rW = Float(bSize.width), rH = Float(bSize.height)
    let samples8: SIMD8<Float> = [0.0625, 0.1875, 0.3125, 0.4375, 0.5625, 0.6875, 0.8125, 0.9375]
    for row in 0 ..< height {
        var left = SIMD8<Float>(), right = SIMD8<Float>(), y = Float(row) + samples8
        for s in 0 ..< 8 where y[s] < rH {
            let depth = max(0, rad - min(y[s], rH - y[s]))
            left[s] = rad - (rad * rad - depth * depth).squareRoot()
            right[s] = rW - left[s]
        }
        for x in 0 ..< width { line[x] = 0 }
        for paint in paints where paint.rows.contains(row) {
            let vert = coverage1D(row, paint.clip.origin.y, paint.clip.origin.y + paint.clip.size.height)
            let isSolid = paint.slope == SIMD2(), dy = isSolid ? 0 : (Float(row) + 0.5 - paint.center.y) * paint.slope.y, sq = dy * dy
            if let gs = paint.glyphs {
                for x in paint.cols { mask[x] = 0 }
                for g in gs where !g.samples.isEmpty && g.rows.contains(row) {
                    let tap = g.rowTaps[row - g.rows.lowerBound]
                    guard !tap.1.isEmpty else { continue }
                    let cc = g.cols.count, base = (tap.0 - g.firstRow) * cc
                    for col in 0 ..< cc {
                        var sum: Float = 0, pos = base + col
                        for w in tap.1 { sum += g.samples[pos] * w; pos += cc }
                        let x = g.cols.lowerBound + col
                        mask[x] += sum * g.alpha * (1 - mask[x])
                    }
                }
            }
            for x in paint.cols {
                let start = Float(x)
                let rCov = pointwiseMax(pointwiseMin(right, SIMD8(repeating: start + 1)) - pointwiseMax(left, SIMD8(repeating: start)), SIMD8()).sum() / 8
                let m = paint.glyphs == nil ? 1 : mask[x]
                let cov = m * vert * rCov * coverage1D(x, paint.clip.origin.x, paint.clip.origin.x + paint.clip.size.width)
                let step: Int
                if isSolid { step = 0 } else {
                    let dx = (Float(x) + 0.5 - paint.center.x) * paint.slope.x
                    step = Int(min(1, (dx * dx + sq).squareRoot()) * 1024 + 0.5)
                }
                let color = paint.ramp[step] * cov
                line[x] = pack(color + unpack(line[x]) * (1 - color.w / 255))
            }
        }
        var pos = row * bytesPerRow
        for pixel in line {
            bgra[pos] = UInt8(truncatingIfNeeded: pixel)
            bgra[pos + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
            bgra[pos + 2] = UInt8(truncatingIfNeeded: pixel >> 16)
            bgra[pos + 3] = UInt8(truncatingIfNeeded: pixel >> 24)
            pos += 4
        }
    }
    return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
}
