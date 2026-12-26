import XCTest
@testable import UniqueGiftRenderer

final class UniqueGiftBackgroundGeometryTests: XCTestCase {
    func testEqualityDistinguishesStoredNegativeSizeFromItsStandardizedFrame() {
        let frame = CGRect(x: 12, y: 7, width: -4, height: 3)
        let item = UniqueGiftPatternItem(frame: frame, alpha: 0.8)
        XCTAssertNotEqual(item, UniqueGiftPatternItem(frame: frame.standardized, alpha: item.alpha))
        let ellipse = UniqueGiftEllipse(center: .zero, radii: CGSize(width: 4, height: 3))
        XCTAssertNotEqual(UniqueGiftGradientLayer(ellipse: ellipse, clip: frame, stops: [], glyphMask: nil),
                          UniqueGiftGradientLayer(ellipse: ellipse, clip: frame.standardized, stops: [], glyphMask: nil))
    }

    private func sizes(width: CGFloat) -> [Int] {
        let geometry = UniqueGiftBackgroundGeometry(size: CGSize(width: width, height: width), patternCenter: CGPoint(x: width / 2.0, y: width / 2.0), defaultHeight: width)
        return geometry.patternItems().map { Int($0.frame.width) }
    }

    func testGiftCellsKeepTheCompactRingAtAnyWidth() {
        let narrow = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 149.0, height: 128.0), giftCenterY: 60.0, cornerRadius: 10.0)
        let wide = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 178.0, height: 128.0), giftCenterY: 60.0, cornerRadius: 10.0)
        let huge = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 320.0, height: 128.0), giftCenterY: 60.0, cornerRadius: 10.0)
        XCTAssertEqual(narrow.patternDensity, .compact)
        XCTAssertEqual(wide.patternDensity, .compact)
        XCTAssertEqual(huge.patternDensity, .compact)
        func offsets(_ geometry: UniqueGiftBackgroundGeometry) -> [[Int]] {
            return geometry.patternItems().map { item in
                let frame = item.frame.offsetBy(dx: -geometry.patternCenter.x, dy: -geometry.patternCenter.y)
                return [frame.minX, frame.minY, frame.width, frame.height].map { Int(($0 * 1000.0).rounded()) }
            }
        }
        XCTAssertEqual(offsets(narrow), offsets(wide))
        XCTAssertEqual(offsets(narrow), offsets(huge))
        XCTAssertEqual(UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 10.0).patternDensity, .small)
        XCTAssertEqual(UniqueGiftBackgroundGeometry.message(size: CGSize(width: 212.0, height: 232.0), patternCenterY: 113.0, cornerRadius: 20.0).patternDensity, .regular)
        XCTAssertEqual(UniqueGiftBackgroundGeometry.header(size: CGSize(width: 340.0, height: 278.0)).patternDensity, .regular)
    }

    func testItemSizesMatchIOS() {
        XCTAssertEqual(sizes(width: 200.0), [24, 18, 24, 19, 25, 22, 20, 20, 20, 25, 19, 18, 18, 18, 20, 18, 22, 18, 22, 24, 21, 18, 22, 23, 20, 18, 23, 20, 19, 22])
        XCTAssertEqual(sizes(width: 114.0), [20, 15, 20, 16, 20, 18, 17, 16, 17, 20, 15, 15, 15, 15, 16, 15, 18, 15, 18, 20, 17, 15, 18, 19, 17, 15, 19, 16, 16, 18])
        XCTAssertEqual(sizes(width: 60.0), [9, 7, 9, 7, 10, 9, 8, 8, 8, 10, 7, 7, 7, 7, 8, 7, 9, 7, 9, 9, 8, 7, 8, 9, 8, 7, 9, 8, 7, 9])
    }

    func testRingDistancesAndAnglesMatchIOS() {
        let center = CGPoint(x: 100.0, y: 104.0)
        let geometry = UniqueGiftBackgroundGeometry(size: CGSize(width: 200.0, height: 240.0), patternCenter: center, defaultHeight: 300.0)
        let items = geometry.patternItems()
        XCTAssertEqual(items.count, 30)
        for (index, item) in items.enumerated() {
            let row = index / 6
            let column = index % 6
            let dx = item.frame.midX - center.x
            let dy = item.frame.midY - center.y
            XCTAssertEqual(sqrt(dx * dx + dy * dy), 72.0 + CGFloat(row) * 28.0, accuracy: 0.001)
            var angle = -90.0 + Double(column) * 60.0
            if row % 2 != 0 {
                angle += 30.0
            }
            let expected = angle * .pi / 180.0
            XCTAssertEqual(dx, 0.0 + cos(expected) * (72.0 + Double(row) * 28.0), accuracy: 0.001)
            XCTAssertEqual(dy, sin(expected) * (72.0 + Double(row) * 28.0), accuracy: 0.001)
            XCTAssertEqual(item.alpha, 0.8)
        }
    }

    func testSmallSizesScaleDistances() {
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 114.0, height: 114.0), giftCenterY: 57.0, cornerRadius: 16.0)
        let first = geometry.patternItems()[0]
        XCTAssertEqual(57.0 - first.frame.midY, 43.2, accuracy: 0.001)
        let tiny = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60.0, height: 60.0), giftCenterY: 30.0, cornerRadius: 0.0)
        XCTAssertEqual(30.0 - tiny.patternItems()[0].frame.midY, 25.2, accuracy: 0.001)
    }

    func testLayersDescribeOrderClipsAndStops() {
        let colors = UniqueGiftColors(centerRGB: 0x112233, edgeRGB: 0x445566, patternRGB: 0x778899)
        let option = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 110.0, height: 154.0), giftCenterY: 60.0, cornerRadius: 90.0)
        let header = UniqueGiftBackgroundGeometry.header(size: CGSize(width: 390.0, height: 240.0))
        let profile = UniqueGiftBackgroundGeometry.profile(size: CGSize(width: 400.0, height: 254.0), avatarCenter: CGPoint(x: 200.0, y: 110.0), avatarSize: 100.0, defaultHeight: 254.0, gradientCenter: CGPoint(x: 0.5, y: 0.5))
        let cases: [(UniqueGiftBackgroundGeometry, CGFloat, UniqueGiftEllipse, CGRect, UniqueGiftEllipse, CGRect)] = [
            (option, 55.0, UniqueGiftEllipse(center: CGPoint(x: 55.0, y: 60.0), radii: CGSize(width: 77.0, height: 94.0)), CGRect(x: 0.0, y: 0.0, width: 110.0, height: 154.0), UniqueGiftEllipse(center: CGPoint(x: 55.0, y: 60.0), radii: CGSize(width: 190.0, height: 77.0)), CGRect(x: 0.0, y: 0.0, width: 110.0, height: 137.0)),
            (header, 0.0, UniqueGiftEllipse(center: CGPoint(x: 195.0, y: 104.0), radii: CGSize(width: 150.0, height: 196.0)), CGRect(x: 45.0, y: 0.0, width: 300.0, height: 240.0), UniqueGiftEllipse(center: CGPoint(x: 195.0, y: 104.0), radii: CGSize(width: 190.0, height: 150.0)), CGRect(x: 5.0, y: 0.0, width: 380.0, height: 240.0)),
            (profile, 0.0, UniqueGiftEllipse(center: CGPoint(x: 200.0, y: 127.0), radii: CGSize(width: 200.0, height: 127.0)), CGRect(x: 0.0, y: 0.0, width: 400.0, height: 254.0), UniqueGiftEllipse(center: CGPoint(x: 200.0, y: 110.0), radii: CGSize(width: 190.0, height: 127.0)), CGRect(x: 10.0, y: 0.0, width: 380.0, height: 237.0)),
        ]
        for (geometry, radius, ellipse, clip, tintEllipse, tintClip) in cases {
            let visible = geometry.patternItems().filter { $0.frame.intersects(CGRect(origin: .zero, size: geometry.size)) }
            let backdrop = UniqueGiftGradientLayer(ellipse: ellipse, clip: clip, stops: [UniqueGiftGradientStop(rgb: 0x112233, alpha: 1.0, location: 0.0), UniqueGiftGradientStop(rgb: 0x445566, alpha: 1.0, location: 1.0)], glyphMask: nil)
            let tint = UniqueGiftGradientLayer(ellipse: tintEllipse, clip: tintClip, stops: [UniqueGiftGradientStop(rgb: 0x778899, alpha: 0.6, location: 0.0), UniqueGiftGradientStop(rgb: 0x778899, alpha: 0.0, location: 1.0)], glyphMask: visible.map { UniqueGiftPatternItem(frame: $0.frame, alpha: 0.8) })
            let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: true)
            XCTAssertEqual(layers.gradients, [backdrop, tint])
            XCTAssertEqual(layers.cornerRadius, radius)
            XCTAssertEqual(layers.fill, 0x445566)
            XCTAssertEqual(UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: false).gradients, [backdrop])
            var patternOnly = geometry
            patternOnly.patternOnly = true
            XCTAssertEqual(UniqueGiftBackgroundLayers(geometry: patternOnly, colors: colors, hasGlyph: true).gradients, [tint])
            patternOnly.patternCenter.x = 5000.0
            XCTAssertEqual(UniqueGiftBackgroundLayers(geometry: patternOnly, colors: colors, hasGlyph: true).gradients, [])
            XCTAssertNil(UniqueGiftBackgroundLayers(geometry: patternOnly, colors: colors, hasGlyph: true).fill)
        }
    }

    func testPlaceholderUsesOnlyTheRoundedEdgeFill() {
        let colors = UniqueGiftColors(centerRGB: 0x112233, edgeRGB: 0x445566, patternRGB: 0x778899)
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60, height: 40), giftCenterY: 20, cornerRadius: 30)
        let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: false, placeholder: true)
        XCTAssertEqual(layers.fill, colors.edge)
        XCTAssertEqual(layers.cornerRadius, 20)
        XCTAssertTrue(layers.gradients.isEmpty)
    }

    func testColorsIgnoreTheTopByte() {
        let colors = UniqueGiftColors(center: Int32(bitPattern: 0xff336699), edge: -1, pattern: 0x000102)
        XCTAssertEqual(colors.center, 0x336699)
        XCTAssertEqual(colors.edge, 0xffffff)
        XCTAssertEqual(colors.pattern, 0x000102)
    }

    func testPatternRngMatchesLokiRngBitForBit() {
        var rng = UniqueGiftPatternRng(seed0: 123, seed1: 0, seed2: 0)
        let actual = (0 ..< 8).map { _ in rng.next().bitPattern }
        let expected: [UInt32] = [
            0x3f5d562f,
            0x3d87f852,
            0x3f5891fb,
            0x3e2c0bcd,
            0x3f657493,
            0x3f159fd7,
            0x3ea692fc,
            0x3e8a78a7,
        ]
        XCTAssertEqual(actual, expected)
    }

    func testEveryGeometryFieldChangesTheCacheKey() {
        let base = UniqueGiftBackgroundGeometry.header(size: CGSize(width: 390.0, height: 300.0))
        let changes: [(inout UniqueGiftBackgroundGeometry) -> Void] = [
            { $0.size.width += 1.0 }, { $0.size.height += 1.0 },
            { $0.patternCenter.x += 1.0 }, { $0.patternCenter.y += 1.0 },
            { $0.defaultHeight += 1.0 }, { $0.avatarSize += 1.0 }, { $0.topExtension += 1.0 },
            { $0.gradientOnTop.toggle() }, { $0.patternIconScale += 1.0 }, { $0.cornerRadius += 1.0 },
            { $0.gradient = .profile(center: CGPoint(x: 0.5, y: 0.5)) },
            { $0.gradient = .profile(center: CGPoint(x: 0.5, y: 0.6)) },
            { $0.gradient = .profile(center: CGPoint(x: 0.6, y: 0.5)) },
            { $0.patternDensity = .small }, { $0.patternOnly.toggle() },
        ]
        let changed = changes.map { change -> UniqueGiftBackgroundGeometry in
            var geometry = base
            change(&geometry)
            return geometry
        }
        XCTAssertEqual(Set(changed + [base]).count, changes.count + 1)
        XCTAssertEqual(Set(changed + changed).count, changes.count)
        XCTAssertEqual(Mirror(reflecting: base).children.count, 11)
    }
}
