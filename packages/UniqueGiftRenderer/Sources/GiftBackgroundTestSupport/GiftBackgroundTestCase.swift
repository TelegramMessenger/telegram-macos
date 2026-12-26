import Foundation
import UniqueGiftRenderer
import XCTest

public struct Bitmap {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init(_ pixels: UniqueGiftPixels) {
        (width, height) = (pixels.width, pixels.height)
        bytes = (0 ..< pixels.width * pixels.height).flatMap { index -> [UInt8] in
            let offset = index / pixels.width * pixels.bytesPerRow + index % pixels.width * 4
            return [pixels.bgra[offset + 2], pixels.bgra[offset + 1], pixels.bgra[offset], pixels.bgra[offset + 3]]
        }
    }

    public init(width: Int, height: Int, bytes: [UInt8]) {
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    public func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let offset = (y * self.width + x) * 4
        return (Int(self.bytes[offset]), Int(self.bytes[offset + 1]), Int(self.bytes[offset + 2]), Int(self.bytes[offset + 3]))
    }
}

public func channels(_ rgb: UInt32) -> (Int, Int, Int) {
    return (Int((rgb >> 16) & 0xff), Int((rgb >> 8) & 0xff), Int(rgb & 0xff))
}

open class GiftBackgroundTestCase: XCTestCase {
    public let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)

    public func assertColor(_ pixel: (r: Int, g: Int, b: Int, a: Int), _ expected: (Int, Int, Int), tolerance: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(pixel.r - expected.0), tolerance, "r \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.g - expected.1), tolerance, "g \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(pixel.b - expected.2), tolerance, "b \(pixel) vs \(expected)", file: file, line: line)
        XCTAssertEqual(pixel.a, 255, file: file, line: line)
    }

    public func checkGradientRunsFromCenterToEdgeColor(_ draw: (UniqueGiftBackgroundGeometry, CGFloat) -> Bitmap) {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 0.0)
        let bitmap = draw(geometry, 2.0)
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

    public func checkPatternRepeatsWithTheTintFormulaAtEveryScale(_ draw: (UniqueGiftBackgroundGeometry, _ hasGlyph: Bool, CGFloat) -> Bitmap) {
        for (size, scale) in [(CGSize(width: 114.0, height: 114.0), 2.0), (CGSize(width: 90.0, height: 140.0), 1.0), (CGSize(width: 90.0, height: 140.0), 2.0), (CGSize(width: 600.0, height: 240.0), 1.0), (CGSize(width: 600.0, height: 240.0), 2.0)] as [(CGSize, CGFloat)] {
            let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
            func render(hasGlyph: Bool = true, patternOnly: Bool = false) -> Bitmap {
                draw(.item(size: size, giftCenterY: center.y, cornerRadius: 16.0, patternOnly: patternOnly), hasGlyph, scale)
            }
            let plain = render(hasGlyph: false)
            let patterned = render()
            let transparent = render(patternOnly: true)
            XCTAssertEqual([plain.width, plain.height], [Int(size.width * scale), Int(size.height * scale)])
            XCTAssertTrue(render(hasGlyph: false, patternOnly: true).bytes.allSatisfy { $0 == 0 })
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

    public func checkGlyphsAreDrawnUpright(_ draw: (UniqueGiftBackgroundGeometry, _ hasGlyph: Bool) -> Bitmap) {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 200.0, height: 200.0), giftCenterY: 100.0, cornerRadius: 0.0)
        let plain = draw(geometry, false)
        let patterned = draw(geometry, true)
        let item = geometry.patternItems()[0].frame
        let top = (Int(item.midX), Int(item.minY + item.height * 0.25))
        let bottom = (Int(item.midX), Int(item.minY + item.height * 0.75))
        XCTAssertNotEqual(patterned.pixel(top.0, top.1).r, plain.pixel(top.0, top.1).r)
        XCTAssertEqual(patterned.pixel(bottom.0, bottom.1).r, plain.pixel(bottom.0, bottom.1).r)
    }
}
