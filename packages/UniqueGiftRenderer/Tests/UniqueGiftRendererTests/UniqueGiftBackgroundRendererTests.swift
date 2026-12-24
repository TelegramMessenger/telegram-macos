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

    func testMirroredBackdropAndAsymmetricGlyphRowsStayExact() {
        let plainGeometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 111.0, height: 114.0), giftCenterY: 57.0, cornerRadius: 16.0)
        let plain = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: plainGeometry, colors: colors, glyph: nil, scale: 2.0)!)
        for y in 0 ..< plain.height {
            for x in 0 ..< plain.width {
                XCTAssertTrue(plain.pixel(x, y) == plain.pixel(plain.width - 1 - x, y))
                XCTAssertTrue(plain.pixel(x, y) == plain.pixel(x, plain.height - 1 - y))
            }
        }
        let header = UniqueGiftBackgroundGeometry.header(size: CGSize(width: 240.0, height: 220.0), patternCenterY: 96.0)
        let headerPlain = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: header, colors: colors, glyph: nil, scale: 2.0)!)
        let headerGlyph = Bitmap(UniqueGiftBackgroundRenderer.render(geometry: header, colors: colors, glyph: makeCircleGlyph(asymmetric: true), scale: 2.0)!)
        for row in 0 ..< 192 {
            let mirrorRow = 383 - row
            for x in stride(from: 0, to: headerPlain.width, by: 5) {
                XCTAssertTrue(headerPlain.pixel(x, row) == headerPlain.pixel(x, mirrorRow))
            }
        }
        var mirroredPairDiffs = 0
        for row in 0 ..< 192 {
            let mirrorRow = 383 - row
            for x in stride(from: 0, to: headerGlyph.width, by: 7) where headerGlyph.pixel(x, row) != headerGlyph.pixel(x, mirrorRow) {
                mirroredPairDiffs += 1
            }
        }
        XCTAssertGreaterThan(mirroredPairDiffs, 0)
    }

    func testNonSymmetricAndExtremeGradientEllipsesRenderSafely() {
        let fractional = UniqueGiftBackgroundGeometry.profile(
            size: CGSize(width: 123.5, height: 97.25),
            avatarCenter: CGPoint(x: 61.3, y: 48.7),
            avatarSize: 44.0,
            defaultHeight: 110.5,
            gradientCenter: CGPoint(x: 0.37, y: 0.61)
        )
        let fracPixels = UniqueGiftBackgroundRenderer.render(geometry: fractional, colors: colors, glyph: makeCircleGlyph(), scale: 2.0)
        XCTAssertNotNil(fracPixels)
        let huge = UniqueGiftBackgroundGeometry.profile(
            size: CGSize(width: 64.0, height: 48.0),
            avatarCenter: CGPoint(x: 32.0, y: 24.0),
            avatarSize: 20.0,
            defaultHeight: 1e20,
            gradientCenter: CGPoint(x: 0.5, y: 0.5)
        )
        let hugePixels = UniqueGiftBackgroundRenderer.render(geometry: huge, colors: colors, glyph: makeCircleGlyph(), scale: 1.0)
        XCTAssertNotNil(hugePixels)
    }

    func testEmptyGlyphMaskLeavesBackdropUnchangedAndPatternOnlyTransparent() {
        let empty = UniqueGiftGlyphMask(width: 96, height: 96, alpha: [UInt8](repeating: 0, count: 96 * 96))!
        let geometry = UniqueGiftBackgroundGeometry.header(size: CGSize(width: 160.0, height: 120.0))
        let plain = UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: nil, scale: 2.0)!
        let withEmpty = UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: empty, scale: 2.0)!
        XCTAssertEqual(withEmpty, plain)
        var patternOnly = geometry
        patternOnly.patternOnly = true
        let transparent = UniqueGiftBackgroundRenderer.render(geometry: patternOnly, colors: colors, glyph: empty, scale: 2.0)!
        XCTAssertTrue(transparent.bgra.allSatisfy { $0 == 0 })
    }

    func testGlyphMaskWhitePixelsPreservesValuesAndZeroRowPadding() {
        for width in [1, 3, 4, 5, 17, 33] {
            let height = 5
            let alpha = (0 ..< width * height).map { UInt8(($0 * 37 + 13) & 0xff) }
            let mask = UniqueGiftGlyphMask(width: width, height: height, alpha: alpha)!
            let pixels = mask.whitePixels
            XCTAssertEqual(pixels.width, width)
            XCTAssertEqual(pixels.height, height)
            XCTAssertEqual(pixels.bytesPerRow % 64, 0)
            for y in 0 ..< height {
                let rowBase = y * pixels.bytesPerRow
                for x in 0 ..< width {
                    let v = alpha[y * width + x]
                    let o = rowBase + x * 4
                    XCTAssertEqual(pixels.bgra[o], v)
                    XCTAssertEqual(pixels.bgra[o + 1], v)
                    XCTAssertEqual(pixels.bgra[o + 2], v)
                    XCTAssertEqual(pixels.bgra[o + 3], v)
                }
                for pad in (rowBase + width * 4) ..< (rowBase + pixels.bytesPerRow) {
                    XCTAssertEqual(pixels.bgra[pad], 0)
                }
            }
        }
    }
}
