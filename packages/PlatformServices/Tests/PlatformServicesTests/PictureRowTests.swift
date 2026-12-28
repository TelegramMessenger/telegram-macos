import Foundation
@testable import PlatformServices
import XCTest

final class PictureRowTests: XCTestCase {
    private typealias Ink = SIMD4<Float>
    private typealias Step = (PlatformPicture) -> PlatformPicture
    private let pictures = Platform.headless().pictures
    private let keep: Step = { $0.applying(.dissolve($0, amount: 0)) }

    private func decode(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    private func encode(_ c: Float) -> Float {
        if c <= 0 { return 0 }
        if c >= 1 { return 1 }
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    private func decoded(_ ink: Ink) -> Ink {
        let c = ink / ink.w
        return Ink(decode(c.x), decode(c.y), decode(c.z), 1) * ink.w
    }

    private func rounded(_ ink: Ink) -> [UInt8] {
        let c = ink / ink.w, value = Ink(encode(c.x), encode(c.y), encode(c.z), 1) * (ink.w * 255)
        return (0 ..< 4).map { UInt8(clamping: Int(value[$0].rounded())) }
    }

    private func bytes(_ renderer: PlatformPictureRenderer, _ picture: PlatformPicture, _ frame: CGRect? = nil) throws -> [UInt8] {
        [UInt8](try XCTUnwrap(renderer.image(picture, in: frame ?? picture.extent)?.pixels).premultipliedRGBA)
    }

    private func photo(opaque: Bool, space: PlatformColorSpace = .sRGB) throws -> PlatformImage {
        let width = 41, height = 17
        let data = Data((0 ..< width * height * 4).map { $0 % 4 == 3 && opaque ? 255 : UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 13) })
        return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: data, colorSpace: space)))
    }

    private func move(_ x: CGFloat, _ y: CGFloat) -> Step {
        { $0.transformed(by: AffineTransform(translationByX: x, byY: y)) }
    }

    private func finish(_ effect: PlatformPictureEffect) -> Step {
        { $0.applying(.encodeSRGB).applying(effect).applying(.decodeSRGB) }
    }

    func testColorsAreRoundedLikeTheFormula() throws {
        let renderer = pictures.renderer(managesColor: true), white = SIMD3<Float>(1, 1, 1), dark = SIMD3<Float>(0.15, 0.09, 0.04)
        let ranges: [(Int, SIMD3<Float>, Float, Float)] = [(255, white, 1, 1), (16_384, white, 1, 1), (16_384, dark, 1, 1), (16_384, white, 0.2, 0.9), (16_384, dark, 0.9, 0.3)]
        for (width, color, first, last) in ranges {
            func end(_ color: SIMD3<Float>, _ alpha: Float) -> (Ink, PlatformColor) {
                (decoded(Ink(color, 1) * alpha), PlatformColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: CGFloat(alpha)))
            }
            let from = end(.zero, first), to = end(color, last)
            let gradient = pictures.linearGradient((from.1, to.1), from: .zero, to: CGPoint(x: width, y: 0)).cropped(to: CGRect(x: 0, y: 0, width: width, height: 1))
            let inks = (0 ..< width).map { from.0 + (to.0 - from.0) * Float((CGFloat($0) + 0.5) / CGFloat(width)) }
            let light = gradient.applying(.decodeSRGB), expected = inks.flatMap { rounded(decoded($0)) }
            XCTAssertTrue(try bytes(renderer, gradient) == inks.flatMap(rounded), "\(width) \(color) \(first)")
            XCTAssertTrue(try bytes(renderer, light) == expected, "\(width) \(color) \(first), decoded")
            XCTAssertTrue(try bytes(renderer, keep(light)) == expected, "\(width) \(color) \(first), decoded and kept")
        }
    }

    func testRowsGiveTheSamePixelsAsSinglePixels() throws {
        var values = PlatformPictureAdjustments()
        (values.shadows, values.contrast, values.saturation, values.exposure, values.warmth, values.vignette) = (0.4, 0.3, -0.5, 0.2, 0.6, 0.7)
        let gradient = pictures.linearGradient((PlatformColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1), PlatformColor(red: 0, green: 0.3, blue: 0.8, alpha: 0.4)), from: .zero, to: CGPoint(x: 41, y: 17))
        let fade = finish(.polynomial(0.2, 0.3, 0.9, -0.5)), grain = finish(.vignetteAndGrain(vignette: 0.6, grain: 1)), tone = PlatformPictureEffect.toneCurve([0.06, 0.17, 0.62, 0.92, 1])
        let quarter = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 17, tY: 0), back = AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 17)
        let steps: [(String, Step)] = [
            ("nothing", { $0 }), ("fade", fade), ("tone curve", { $0.applying(tone) }), ("tone curve and fade", { fade($0.applying(tone)) }),
            ("grain", grain), ("adjustments", { $0.applying(.adjustments(values)) }), ("adjustments of the whole picture", { $0.applying(.adjustments(values)).cropped(to: $0.extent) }),
            ("warmth and shadows", { $0.applying(.temperature(neutral: 6500, target: 5200)).applying(.highlightShadow(highlights: 0.7, shadows: 0.4)) }),
            ("moved", { [move] in fade(move(7, -4)($0)) }), ("moved between pixels", { [move] in fade(move(0.25, 0.5)($0)).cropped(to: CGRect(x: 5, y: 3, width: 20, height: 9)) }),
            ("turned", { fade($0.transformed(by: quarter)) }),
            ("cropped", { fade($0).cropped(to: CGRect(x: 5, y: 3, width: 20, height: 9)).composited(over: gradient.cropped(to: $0.extent)) }),
            ("cropped between pixels", { fade($0).cropped(to: CGRect(x: 4.5, y: 2.5, width: 20, height: 9)) }),
            ("composited", { [move] in move(9, 5)($0).composited(over: grain($0)) }),
            ("cut out over black", { [move] in move(-5, -3)($0.cropped(to: CGRect(x: 5, y: 3, width: 20, height: 9))).composited(over: move(0, 0)($0)) }),
            ("enormous contrast", { $0.applying(.colorControls(brightness: 0, contrast: 1e6, saturation: 1)) }),
        ]
        for opaque in [true, false] {
            for space in [PlatformColorSpace.sRGB, .displayP3] {
                let image = try photo(opaque: opaque, space: space)
                for (index, renderer) in [pictures.renderer(managesColor: true), pictures.renderer(managesColor: false), pictures.renderer(matching: image, blendsInLinearLight: true)].enumerated() {
                    for (name, step) in steps {
                        let rows = step(pictures.picture(image)), single = rows.transformed(by: quarter).transformed(by: back), label = "\(name) \(opaque) \(space) \(index)"
                        let frame = rows.extent, size = CGSize(width: 20, height: 9)
                        for frame in [frame, frame.insetBy(dx: -3, dy: -2), frame.offsetBy(dx: -1, dy: -1), frame.offsetBy(dx: 1, dy: 1), CGRect(x: 2, y: 1, width: 12, height: 6)].dropFirst(name == "nothing" ? 1 : 0) {
                            let result = try bytes(renderer, rows, frame)
                            XCTAssertGreaterThan(Set(result).count, 1, label)
                            XCTAssertEqual(result, try bytes(renderer, single, frame), label)
                        }
                        XCTAssertEqual(try bytes(renderer, rows.resized(to: size)), try bytes(renderer, single.resized(to: size)), "\(label), reduced")
                    }
                }
            }
        }
    }

    func testLeavingOutTheLastDecodingChangesNoPixel() throws {
        let fade = finish(.polynomial(0.2, 0.3, 0.9, -0.5))
        let colors: [(String, Step)] = [("fade", fade), ("too bright", { $0.applying(.colorControls(brightness: 0.4, contrast: 2, saturation: 1)).applying(.decodeSRGB) })]
        let places: [(String, Step)] = [
            ("in place", { $0 }), ("moved", move(3, -2)), ("moved between pixels", move(0.25, 0.5)),
            ("cropped", { $0.cropped(to: CGRect(x: 5.5, y: 3, width: 20, height: 9)) }),
            ("reduced", { $0.transformed(by: AffineTransform(scale: 0.4)) }), ("enlarged", { $0.transformed(by: AffineTransform(scale: 1.7)) }),
            ("turned", { $0.transformed(by: AffineTransform(rotationByDegrees: 30)) }),
        ]
        for opaque in [true, false] {
            let source = pictures.picture(try photo(opaque: opaque))
            for managesColor in [true, false] {
                let renderer = pictures.renderer(managesColor: managesColor)
                for (color, change) in colors {
                    for (place, put) in places {
                        XCTAssertEqual(try bytes(renderer, put(change(source))), try bytes(renderer, put(keep(change(source)))), "\(color) \(place) \(opaque) \(managesColor)")
                    }
                }
            }
        }
    }

    func testLeavingOutTheLastDecodingKeepsTheLimitOfSteps() throws {
        let renderer = pictures.renderer(managesColor: true), source = pictures.picture(try photo(opaque: true))
        let most = (0 ..< 127).reduce(source) { picture, _ in picture.applying(.encodeSRGB) }
        XCTAssertNotNil(renderer.image(most, in: most.extent))
        XCTAssertNil(renderer.image(most.applying(.decodeSRGB), in: most.extent))
    }

    func testAnOverflowingColorIsDrawnBlack() throws {
        let source = pictures.picture(try photo(opaque: true))
        func bright(_ amount: CGFloat) -> PlatformPicture { source.applying(.colorControls(brightness: amount, contrast: 1, saturation: 1)) }
        let result = try bytes(pictures.renderer(managesColor: true), bright(3e38).applying(.dissolve(bright(-3e38), amount: 0)))
        XCTAssertEqual(result, Array(repeating: [0, 0, 0, 255], count: result.count / 4).flatMap { $0 })
    }

    func testAReductionLimitsTheLightOfARow() throws {
        let source = pictures.picture(try photo(opaque: true)), renderer = pictures.renderer(managesColor: true)
        for limit in [Float(-65_504), 65_504] {
            let bright = source.applying(.colorControls(brightness: CGFloat(limit) * 1000, contrast: 1, saturation: 1)).resized(to: CGSize(width: 20, height: 9))
            let result = try bytes(renderer, bright.applying(.colorControls(brightness: 0, contrast: 4e-6, saturation: 1))), level = (limit - 0.5) * 4e-6 + 0.5
            XCTAssertEqual(result, Array(repeating: rounded(Ink(level, level, level, 1)), count: 180).flatMap { $0 }, "\(limit)")
        }
    }

    func testGrainOfARowMatchesSinglePixels() throws {
        let ink = Ink(0.5, 0.4, 0.3, 1), extent = CGRect(x: -7, y: 5, width: 90, height: 40)
        var grain = try XCTUnwrap(PicturePlacedFilter(extent: extent, vignette: 0, grain: 1)), seen = Set<Float>()
        for row in 0 ..< 40 {
            var line = [Ink](repeating: ink, count: 90)
            grain.apply(&line, extent.origin.x, extent.origin.y + CGFloat(row) + 0.5)
            for column in stride(from: row % 7, to: 90, by: 7) {
                var single = try XCTUnwrap(PicturePlacedFilter(extent: extent, vignette: 0, grain: 1))
                XCTAssertEqual(line[column], single.apply(ink, extent.origin.x + CGFloat(column) + 0.5, extent.origin.y + CGFloat(row) + 0.5), "\(column) \(row)")
                seen.insert(line[column].x)
            }
        }
        XCTAssertGreaterThan(seen.count, 100)
        var enormous = try XCTUnwrap(PicturePlacedFilter(extent: CGRect(x: 0, y: 0, width: 1e30, height: 1e30), vignette: 0, grain: 1))
        XCTAssertEqual(enormous.apply(ink, 3e29, 7e29), ink)
    }

    func testLimitedColorsMatchTheStandardLibrary() {
        var state: UInt64 = 88_172_645_463_325_252
        func next() -> Float {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Float(bitPattern: UInt32(truncatingIfNeeded: state >> 16))
        }
        let special: [Float] = [.nan, .infinity, -.infinity, 0, -0.0, 1, Float(1).nextUp, -1, 65_504, 65_505, -65_505]
        let inks = special.flatMap { a in special.map { Ink(a, $0, 0.5, a) } } + (0 ..< 5000).map { _ in Ink(next(), next(), next(), next()) }
        for (low, high) in [(0, 1), (-65_504, 65_504)] as [(Float, Float)] {
            for ink in inks {
                let result = ink.limited(from: low, to: high), expected = ink.clamped(lowerBound: Ink(repeating: low), upperBound: Ink(repeating: high))
                XCTAssertTrue((0 ..< 4).allSatisfy { result[$0].bitPattern == expected[$0].bitPattern }, "\(ink)")
            }
        }
    }
}
