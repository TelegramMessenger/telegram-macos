import Foundation
@testable import PlatformServices
import XCTest

final class PictureReductionTests: XCTestCase {
    private let pictures = Platform.headless().pictures

    private func picture(_ width: Int, _ height: Int, _ pixel: (Int, Int) -> [UInt8]) throws -> PlatformPicture {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for y in 0 ..< height { for x in 0 ..< width { bytes += pixel(x, y) } }
        return pictures.picture(try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))))
    }

    private func stripes(_ width: Int, _ height: Int, across: Bool = true) throws -> PlatformPicture {
        try picture(width, height) { x, y in (across ? x : y) % 2 == 0 ? [0, 0, 0, 255] : [255, 255, 255, 255] }
    }

    private func bytes(_ picture: PlatformPicture, _ width: Int, _ height: Int, managesColor: Bool = false) throws -> [UInt8] {
        let image = try XCTUnwrap(pictures.renderer(managesColor: managesColor).image(picture, in: CGRect(x: 0, y: 0, width: width, height: height)))
        XCTAssertEqual([image.width, image.height], [width, height])
        return [UInt8](try XCTUnwrap(image.pixels).premultipliedRGBA)
    }

    private func check(_ bytes: [UInt8], _ width: Int, _ height: Int, _ expected: ClosedRange<UInt8> = 126 ... 129, edge: Int = 4, file: StaticString = #filePath, line: UInt = #line) {
        var values = Set<UInt8>()
        for y in edge ..< height - edge { for x in edge ..< width - edge { values.formUnion(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 3]) } }
        XCTAssertTrue(expected.contains(values.min() ?? 0) && expected.contains(values.max() ?? 255), "\(values.sorted())", file: file, line: line)
        XCTAssertTrue(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 }, file: file, line: line)
    }

    func testStripesBecomeGrayAtEachWidth() throws {
        for across in [true, false] {
            let source = try stripes(400, 300, across: across)
            for (width, height) in [(128, 96), (100, 75), (80, 60)] {
                check(try bytes(source.resized(to: CGSize(width: width, height: height)), width, height), width, height)
                let scale = AffineTransform(scaleByX: CGFloat(width) / 400, byY: CGFloat(height) / 300)
                check(try bytes(source.transformed(by: scale), width, height), width, height)
            }
        }
    }

    func testASlightReductionKeepsTheDirectSamples() throws {
        let kept = try bytes(try stripes(400, 30).resized(to: CGSize(width: 380, height: 30)), 380, 30)
        for x in 0 ..< 380 {
            let at = (Double(x) + 0.5) * 400 / 380 - 0.5, left = Int(at.rounded(.down)), part = at - Double(left)
            let value = { (i: Int) in i % 2 == 0 ? 0.0 : 255.0 }
            XCTAssertEqual(Double(kept[(15 * 380 + x) * 4]), value(left) + (value(left + 1) - value(left)) * part, accuracy: 1.5)
        }
    }

    func testOnlyTheReducedAxisIsFiltered() throws {
        let across = try stripes(400, 30), down = try stripes(30, 400, across: false)
        check(try bytes(across.resized(to: CGSize(width: 128, height: 30)), 128, 30), 128, 30)
        check(try bytes(down.resized(to: CGSize(width: 30, height: 128)), 30, 128), 30, 128)
        let kept = try bytes(down.resized(to: CGSize(width: 10, height: 400)), 10, 400)
        for y in 0 ..< 400 { XCTAssertEqual(kept[y * 40 + 20], y % 2 == 0 ? 0 : 255) }
    }

    func testAReductionWithARotationOrAMirrorIsFiltered() throws {
        let source = try stripes(400, 300)
        check(try bytes(source.transformed(by: AffineTransform(m11: 0, m12: 0.32, m21: -0.32, m22: 0, tX: 96, tY: 0)), 96, 128), 96, 128)
        check(try bytes(source.transformed(by: AffineTransform(m11: -0.32, m12: 0, m21: 0, m22: 0.32, tX: 128, tY: 0)), 128, 96), 128, 96)
        let c = 0.32 * cos(0.5), s = 0.32 * sin(0.5)
        let turned = source.transformed(by: AffineTransform(translationByX: -200, byY: -150)).transformed(by: AffineTransform(m11: c, m12: s, m21: -s, m22: c, tX: 20, tY: 20))
        check(try bytes(turned, 40, 40), 40, 40, edge: 0)
    }

    func testARotationInRadiansKeepsTheEdges() throws {
        let source = try picture(16, 8) { _, _ in [255, 255, 255, 255] }
        for angle in [CGFloat.pi / 2, .pi, -.pi / 2] {
            let turned = source.transformed(by: AffineTransform(rotationByRadians: angle))
            XCTAssertEqual(Set(try bytes(turned.resized(to: CGSize(width: 4, height: 8)), 4, 8)), [255], "\(angle)")
            XCTAssertEqual(Set(try bytes(turned.resized(to: CGSize(width: 4, height: 4)), 4, 4)), [255], "\(angle)")
        }
    }

    func testAPartOfAPixelAtTheEdgeStaysOpaque() throws {
        for scale in [AffineTransform(m11: 1.5, m12: 0, m21: 0, m22: 1, tX: -4.5, tY: 0), AffineTransform(m11: 1.1, m12: 0, m21: 0, m22: 1.1, tX: -3.3, tY: -3.3)] {
            let source = try picture(3, 3) { _, _ in [255, 255, 255, 255] }.transformed(by: scale)
            for (width, height) in [(4, 3), (2, 3), (3, 2), (2, 2)] {
                XCTAssertEqual(Set(try bytes(source.resized(to: CGSize(width: width, height: height)), width, height)), [255], "\(scale.m11) \(width) \(height)")
            }
        }
    }

    func testAShearAfterAMoveKeepsTheRowsSharp() throws {
        let rows = try stripes(40, 12, across: false)
        let direct = rows.transformed(by: AffineTransform(m11: 0.5, m12: 0, m21: 0.25, m22: 1, tX: 0, tY: 0))
        let moved = rows.transformed(by: AffineTransform(translationByX: 0, byY: 0.5)).transformed(by: AffineTransform(m11: 0.5, m12: 0, m21: 0.25, m22: 1, tX: -0.125, tY: -0.5))
        let expected = try bytes(direct, 20, 12), found = try bytes(moved, 20, 12)
        for y in 2 ..< 10 { XCTAssertEqual(Int(found[(y * 20 + 10) * 4]), Int(expected[(y * 20 + 10) * 4]), accuracy: 1) }
        XCTAssertEqual(Set((2 ..< 10).map { expected[($0 * 20 + 10) * 4] }), [0, 255])
    }

    func testWholeRowsGiveTheSamePixelsAsSinglePixels() throws {
        let width = 120, height = 20, size = CGSize(width: 90, height: 15)
        for space in [PlatformColorSpace.sRGB, .displayP3] {
            for isOpaque in [true, false] {
                let data = Data((0 ..< width * height * 4).map { $0 % 4 == 3 && isOpaque ? 255 : UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 13) })
                let photo = pictures.picture(try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: data, colorSpace: space))))
                for managesColor in [false, true] {
                    let rows = try bytes(photo.resized(to: size), 90, 15, managesColor: managesColor)
                    let single = try bytes(photo.transformed(by: AffineTransform()).resized(to: size), 90, 15, managesColor: managesColor)
                    XCTAssertEqual(rows, single, "\(space) \(isOpaque) \(managesColor)")
                    XCTAssertGreaterThan(Set(rows).count, 50)
                }
            }
        }
    }

    func testAMoveBeforeARotationDoesNotChangeTheFilter() throws {
        let source = try picture(20, 20) { x, _ in x == 8 || x == 9 ? [255, 255, 255, 255] : [0, 0, 0, 255] }
        let direct = source.transformed(by: AffineTransform(m11: 0.3, m12: 0.4, m21: -0.4, m22: 0.3, tX: 6, tY: -1))
        for move in [CGFloat(1), 0.5] {
            let moved = source.transformed(by: AffineTransform(translationByX: move, byY: 0)).transformed(by: AffineTransform(m11: 0.3, m12: 0.4, m21: -0.4, m22: 0.3, tX: 6 - 0.3 * move, tY: -1 - 0.4 * move))
            for (a, b) in zip(try bytes(direct, 10, 10), try bytes(moved, 10, 10)) { XCTAssertEqual(Int(a), Int(b), accuracy: 1) }
        }
    }

    func testAReductionKeepsThePlaceOfEachPart() throws {
        let source = try picture(80, 40) { x, y in [x < 40 ? 200 : 40, y < 20 ? 220 : 60, 0, 255] }
        func at(_ bytes: [UInt8], _ x: Int, _ y: Int, _ width: Int) -> [UInt8] { Array(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 2]) }
        let upright = try bytes(source.resized(to: CGSize(width: 20, height: 10)), 20, 10)
        for (found, expected) in zip(at(upright, 4, 2, 20) + at(upright, 15, 7, 20), [200, 220, 40, 60]) { XCTAssertEqual(Int(found), expected, accuracy: 1) }
        let mirrored = try bytes(source.transformed(by: AffineTransform(m11: -0.25, m12: 0, m21: 0, m22: 0.25, tX: 20, tY: 0)), 20, 10)
        for y in 0 ..< 10 { for x in 0 ..< 20 { XCTAssertEqual(at(mirrored, x, y, 20), at(upright, 19 - x, y, 20)) } }
        let turned = try bytes(source.transformed(by: AffineTransform(m11: 0, m12: 0.25, m21: -0.25, m22: 0, tX: 10, tY: 0)), 10, 20)
        for y in 0 ..< 20 { for x in 0 ..< 10 { XCTAssertEqual(at(turned, x, y, 10), at(upright, 19 - y, x, 20)) } }
    }

    private func lanczos(_ center: Double, _ step: Double, _ length: Int) -> [Double] {
        var result = [Double](repeating: 0, count: length)
        for i in -4 * length ... 5 * length {
            let x = (Double(i) + 0.5 - center) / step * .pi
            if abs(x) < 3 * .pi { result[min(length - 1, max(0, i))] += x == 0 ? 1 : sin(x) / x * sin(x / 3) / (x / 3) }
        }
        let sum = result.reduce(0, +)
        return result.map { $0 / sum }
    }

    func testAShiftBetweenPixelsMatchesADirectSum() throws {
        func value(_ x: Int, _ y: Int) -> Int { (x * 37 + y * 91 + x * y * 13) % 200 + 20 }
        let source = try picture(60, 12) { x, y in [UInt8](repeating: UInt8(value(x, 11 - y)), count: 3) + [255] }
        for sign in [1.0, -1.0] {
            let across = AffineTransform(m11: 0.3 * sign, m12: 0, m21: 0, m22: 2.5, tX: sign > 0 ? 1.3 : 20.3, tY: 0.4)
            let turned = AffineTransform(m11: 0, m12: 0.3 * sign, m21: 2.5, m22: 0, tX: 0.4, tY: sign > 0 ? 1.3 : 20.3)
            let first = try bytes(source.transformed(by: across), 32, 32), second = try bytes(source.transformed(by: turned), 32, 32)
            for reduced in 5 ..< 16 {
                let weights = lanczos((Double(reduced) + 0.5 - (sign > 0 ? 1.3 : 20.3)) / (0.3 * sign), 1 / 0.3, 60)
                for grown in 5 ..< 26 {
                    let v = (Double(grown) + 0.5 - 0.4) / 2.5 - 0.5, low = Int(v), part = v - Double(low)
                    let expected = (0 ..< 60).reduce(0.0) { $0 + weights[$1] * (Double(value($1, low)) * (1 - part) + Double(value($1, low + 1)) * part) }
                    XCTAssertEqual(Double(first[((31 - grown) * 32 + reduced) * 4]), expected, accuracy: 0.51)
                    XCTAssertEqual(Double(second[((31 - reduced) * 32 + grown) * 4]), expected, accuracy: 0.51)
                }
            }
        }
    }

    func testAMoveAfterTheReductionBlendsItsPixels() throws {
        let source = try picture(8, 8) { x, y in x < 4 && y < 4 ? [200, 200, 200, 255] : [100, 100, 100, 255] }.resized(to: CGSize(width: 4, height: 4))
        let plain = try bytes(source, 4, 4), moved = try bytes(source.transformed(by: AffineTransform(translationByX: 0, byY: -0.5)), 4, 4)
        for x in 0 ..< 4 { XCTAssertEqual(Double(moved[(1 * 4 + x) * 4]), (Double(plain[x * 4]) + Double(plain[(4 + x) * 4])) / 2, accuracy: 1.1) }
        XCTAssertGreaterThan(Int(plain[4 * 4]) - Int(plain[2 * 4 * 4]), 60)
        XCTAssertEqual(Double(moved[2 * 4 * 4]), (Double(plain[4 * 4]) + Double(plain[2 * 4 * 4])) / 2, accuracy: 1.1)
    }

    func testRandomPixelsMatchADirectSum() throws {
        var state: UInt32 = 7
        func random(_ limit: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 16) % (limit + 1)
        }
        let width = 97, height = 61
        let pixels = (0 ..< width * height).flatMap { _ -> [UInt8] in
            let alpha = random(255)
            return [UInt8(random(alpha)), UInt8(random(alpha)), UInt8(random(alpha)), UInt8(alpha)]
        }
        let source = try picture(width, height) { x, y in Array(pixels[(y * width + x) * 4 ..< (y * width + x) * 4 + 4]) }
        func weights(_ index: Int, _ count: Int, _ length: Int) -> [Double] {
            let step = Double(length) / Double(count)
            return lanczos((Double(index) + 0.5) * step, step, length)
        }
        for (columns, rows) in [(70, 45), (31, 20), (9, 50)] {
            let found = try bytes(source.resized(to: CGSize(width: columns, height: rows)), columns, rows)
            let across = (0 ..< columns).map { weights($0, columns, width) }, down = (0 ..< rows).map { weights($0, rows, height) }
            for y in 0 ..< rows {
                for x in 0 ..< columns {
                    var sum = [0.0, 0, 0, 0]
                    for j in 0 ..< height where down[y][j] != 0 { for i in 0 ..< width where across[x][i] != 0 { for c in 0 ..< 4 { sum[c] += Double(pixels[(j * width + i) * 4 + c]) * across[x][i] * down[y][j] } } }
                    let alpha = min(255, max(0, sum[3])), over = max(1, sum[3] / 255)
                    for c in 0 ..< 4 { XCTAssertEqual(Double(found[(y * columns + x) * 4 + c]), min(alpha, max(0, sum[c] / over)), accuracy: 0.51) }
                }
            }
        }
    }

    func testAnEffectComesBeforeTheReduction() throws {
        let source = try picture(400, 40) { x, _ in x % 2 == 0 ? [51, 51, 51, 255] : [204, 204, 204, 255] }
        let square = source.applying(.polynomial(0, 0, 1, 0)).resized(to: CGSize(width: 128, height: 20))
        check(try bytes(square, 128, 20), 128, 20, 86 ... 88)
        let after = source.resized(to: CGSize(width: 128, height: 20)).applying(.polynomial(0, 0, 1, 0))
        check(try bytes(after, 128, 20), 128, 20, 63 ... 65)
    }

    func testADarkSideOfAnEdgeStaysAtZeroBeforeALaterEffect() throws {
        let source = try picture(400, 40) { x, _ in x < 200 ? [0, 0, 0, 255] : [255, 255, 255, 255] }
        let lifted = source.resized(to: CGSize(width: 128, height: 20)).applying(.colorControls(brightness: 0.2, contrast: 1, saturation: 1))
        let result = try bytes(lifted, 128, 20)
        for x in 0 ..< 64 { XCTAssertGreaterThanOrEqual(result[(10 * 128 + x) * 4], 51, "\(x)") }
    }

    func testAManagedRendererAveragesLight() throws {
        check(try bytes(stripes(400, 40).resized(to: CGSize(width: 128, height: 20)), 128, 20, managesColor: true), 128, 20, 187 ... 189)
    }

    func testTwoReductionsInOnePictureStayApart() throws {
        let size = CGSize(width: 10, height: 10), dark = try picture(40, 40) { _, _ in [20, 20, 20, 255] }, light = try picture(40, 40) { _, _ in [240, 240, 240, 255] }
        let layers = dark.resized(to: size).applying(.blur(sigma: 1)).applying(.dissolve(light.resized(to: size).applying(.blur(sigma: 1)), amount: 0.5))
        check(try bytes(layers, 10, 10), 10, 10, 130 ... 130, edge: 0)
    }

    func testTransparentPixelsDoNotChangeTheColor() throws {
        let source = try picture(400, 40) { x, _ in x < 200 ? [255, 0, 0, 255] : [0, 0, 0, 0] }
        let result = try bytes(source.resized(to: CGSize(width: 100, height: 10)), 100, 10)
        for i in stride(from: 0, to: result.count, by: 4) {
            XCTAssertEqual(result[i], result[i + 3])
            XCTAssertEqual([result[i + 1], result[i + 2]], [0, 0])
        }
        XCTAssertEqual([result[3], result[399]], [255, 0])
    }

    func testAFlatPictureStaysFlatAtTheEdges() throws {
        for (width, height) in [(1, 1), (3, 2), (77, 41), (199, 99)] {
            let source = try picture(200, 100) { _, _ in [90, 140, 30, 200] }
            XCTAssertEqual(try bytes(source.resized(to: CGSize(width: width, height: height)), width, height), [[UInt8]](repeating: [90, 140, 30, 200], count: width * height).flatMap { $0 })
        }
    }

    func testAPictureThatIsNotReducedKeepsItsPixels() throws {
        let source = try picture(16, 8) { x, y in [UInt8(x * 15), UInt8(y * 30), UInt8((x * y) % 255), 255] }, plain = try bytes(source, 16, 8)
        let turned = try bytes(source.transformed(by: AffineTransform(rotationByRadians: .pi / 2)).transformed(by: AffineTransform(translationByX: 8, byY: 0)), 8, 16)
        for y in 0 ..< 16 { for x in 0 ..< 8 { XCTAssertEqual(Array(turned[(y * 8 + x) * 4 ..< (y * 8 + x) * 4 + 4]), Array(plain[(x * 16 + 15 - y) * 4 ..< (x * 16 + 15 - y) * 4 + 4])) } }
        let grown = try bytes(source.resized(to: CGSize(width: 32, height: 16)), 32, 16)
        XCTAssertEqual(Array(grown[(8 * 32 + 1) * 4 ..< (8 * 32 + 3) * 4]), [4, 113, 1, 255, 11, 113, 3, 255])
    }

    func testAPictureLargerThanTheTilesHasNoSeams() throws {
        let source = try picture(700, 420) { x, y in [UInt8(x * 255 / 699), UInt8(y * 255 / 419), 0, 255] }
        let result = try bytes(source.resized(to: CGSize(width: 350, height: 210)), 350, 210)
        for y in 2 ..< 208 {
            for x in 2 ..< 348 {
                XCTAssertEqual(Double(result[(y * 350 + x) * 4]), (Double(x) * 2 + 0.5) * 255 / 699 - 0.25, accuracy: 1.1)
                XCTAssertEqual(Double(result[(y * 350 + x) * 4 + 1]), (Double(y) * 2 + 0.5) * 255 / 419 - 0.25, accuracy: 1.1)
            }
        }
    }

    func testALineLongerThanOneTileIsReduced() throws {
        let source = try picture(98_304, 1) { _, _ in [90, 140, 30, 255] }
        XCTAssertEqual(try bytes(source.resized(to: CGSize(width: 128, height: 1)), 128, 1), [[UInt8]](repeating: [90, 140, 30, 255], count: 128).flatMap { $0 })
    }

    func testThreeTallLayersStayInTheCache() throws {
        let tiles = PictureTiles(), x = try XCTUnwrap(PictureReductionAxis(lower: 0, upper: 2, scale: 0.5, offset: 0, filters: true))
        let y = try XCTUnwrap(PictureReductionAxis(lower: 0, upper: 4_096, scale: 0.5, offset: 0, filters: true))
        var reads = 0
        let layers = (0 ..< 3).map { _ in
            PictureReduction(x: x, y: y, linear: false, cost: 1, tiles: tiles, reserve: { _ in true }, source: { _, _ in reads += 1; return SIMD4(repeating: 1) }, readRow: nil)
        }
        func pass() { for layer in layers { for row in stride(from: 1, to: 4_096, by: 16) { XCTAssertEqual(layer.sample(1, CGFloat(row)).w, 1, accuracy: 1e-5) } } }
        pass()
        let first = reads
        pass()
        XCTAssertEqual(reads, first)
    }

    func testAPhotoOf24MegapixelsIsReduced() throws {
        let pixels = Data(repeating: 255, count: 6000 * 4000 * 4)
        let photo = pictures.picture(try XCTUnwrap(PlatformImage(width: 6000, height: 4000, pixels: PlatformPixels(premultipliedRGBA: pixels))))
        #if DEBUG
        let height = 16
        #else
        let height = 853
        #endif
        XCTAssertEqual(Set(try bytes(photo.resized(to: CGSize(width: 1280, height: 853)), 1280, height)), [255])
        #if canImport(Darwin) || canImport(Glibc)
        var usage = rusage()
        #if canImport(Darwin)
        XCTAssertEqual(getrusage(RUSAGE_SELF, &usage), 0)
        let peak = usage.ru_maxrss / 1_000_000
        #else
        XCTAssertEqual(getrusage(RUSAGE_SELF.rawValue, &usage), 0)
        let peak = usage.ru_maxrss * 1024 / 1_000_000
        #endif
        print("Peak memory of the test process: \(peak) MB for \(height) rows")
        #endif
    }

    func testAShearIsFiltered() throws {
        let source = try stripes(400, 400, across: false).transformed(by: AffineTransform(m11: 1, m12: 0, m21: 1, m22: 0.25, tX: -250, tY: 0.125))
        check(try bytes(source, 100, 60), 100, 60, edge: 10)
    }

    func testAnUnevenScaleAfterARotationIsFiltered() throws {
        let once = AffineTransform(m11: 0.1 * cos(.pi / 4), m12: sin(.pi / 4), m21: -0.1 * sin(.pi / 4), m22: cos(.pi / 4), tX: 5, tY: 20)
        let source = try stripes(400, 400).transformed(by: AffineTransform(translationByX: -200, byY: -200)).transformed(by: once)
        check(try bytes(source, 10, 40), 10, 40, edge: 0)
    }

    func testAMovedPictureIsReducedLikeTheOriginal() throws {
        let source = try picture(100, 4) { x, _ in [UInt8(x % 2 * 255), UInt8(x * 2), 0, 255] }, size = CGSize(width: 90, height: 2)
        XCTAssertEqual(try bytes(source.transformed(by: AffineTransform(translationByX: 0.5, byY: 0.5)).resized(to: size), 90, 2), try bytes(source.resized(to: size), 90, 2))
    }

    func testAnOvershootOfAlphaKeepsTheColor() throws {
        let source = try picture(10, 2) { x, _ in x < 5 ? [128, 128, 128, 255] : [0, 0, 0, 0] }
        for managesColor in [false, true] {
            let result = try bytes(source.resized(to: CGSize(width: 7, height: 2)), 7, 2, managesColor: managesColor)
            XCTAssertEqual(result[3], 255)
            for i in stride(from: 0, to: 12, by: 4) { XCTAssertEqual(Double(result[i]) * 255 / Double(result[i + 3]), 128, accuracy: 1) }
        }
    }

    func testAnEnormousValueDoesNotStopTheProgram() throws {
        let source = try picture(16, 1) { _, _ in [0, 0, 0, 255] }.applying(.colorControls(brightness: 3.3e38, contrast: 1, saturation: 1))
        let result = source.resized(to: CGSize(width: 8, height: 1)).applying(.dissolve(try picture(8, 1) { _, _ in [0, 0, 0, 255] }, amount: 0.5))
        XCTAssertEqual(Set(try bytes(result, 8, 1, managesColor: true)), [255])
    }

    func testTheAxisThatIsNotReducedIsSampledOnce() throws {
        let source = try picture(4, 2) { _, y in y == 0 ? [255, 255, 255, 255] : [0, 0, 0, 255] }
        let moved = source.transformed(by: AffineTransform(translationByX: 0, byY: 0.5)).resized(to: CGSize(width: 2, height: 2))
        XCTAssertEqual(try bytes(moved, 2, 2), [255, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 255, 0, 0, 0, 255])
    }

    func testValuesBelowBlackStayForTheNextEffect() throws {
        func light(_ brightness: CGFloat) -> PlatformPictureEffect { .colorControls(brightness: brightness, contrast: 1, saturation: 1) }
        let source = try picture(4, 4) { _, _ in [0, 0, 0, 255] }
        let result = source.applying(light(-0.25)).resized(to: CGSize(width: 2, height: 2)).applying(light(0.25))
        XCTAssertEqual(try bytes(result, 2, 2, managesColor: true), [[UInt8]](repeating: [0, 0, 0, 255], count: 4).flatMap { $0 })
    }

    func testExtremeSizesDoNotStopTheProgram() throws {
        let red = pictures.color(PlatformColor(red: 1, green: 0, blue: 0)), far = red.cropped(to: CGRect(x: CGFloat(Int.min), y: 0, width: 4096, height: 8))
        XCTAssertEqual(try bytes(far.resized(to: CGSize(width: 4, height: 4)), 4, 4).count, 64)
        let long = red.cropped(to: CGRect(x: 0, y: 0, width: 60_000, height: 1)).resized(to: CGSize(width: 1, height: 1))
        XCTAssertEqual(try bytes(long, 1, 1), [255, 0, 0, 255])
    }

    func testAReductionStopsWhenItsSourceFails() throws {
        let tiles = PictureTiles(), axis = try XCTUnwrap(PictureReductionAxis(lower: 0, upper: 100, scale: 0.1, offset: 0, filters: true))
        var asked = 0
        let reduction = PictureReduction(x: axis, y: axis, linear: false, cost: 1, tiles: tiles, reserve: { _ in true }, source: { _, _ in
            asked += 1
            tiles.failed = true
            return .zero
        }, readRow: nil)
        XCTAssertEqual(reduction.sample(5, 5), .zero)
        XCTAssertEqual(asked, 100)
    }

    func testTheTileCacheKeepsOnlyTheNewestTiles() {
        let tiles = PictureTiles()
        var made = 0
        func ask(_ column: Int) -> SIMD4<Float>? {
            tiles.tile(PictureTiles.Key(owner: 1, column: column, row: 0)) {
                made += 1
                return [SIMD4(repeating: Float(column))]
            }?.first
        }
        for column in 0 ... PictureTiles.limit { XCTAssertEqual(ask(column), SIMD4(repeating: Float(column))) }
        XCTAssertEqual(ask(1), SIMD4(repeating: 1))
        XCTAssertEqual(made, PictureTiles.limit + 1)
        XCTAssertEqual(ask(0), .zero)
        XCTAssertEqual(made, PictureTiles.limit + 2)
        XCTAssertNil(tiles.tile(PictureTiles.Key(owner: 2, column: 0, row: 0)) { nil })
        XCTAssertNil(ask(5000))
    }

    func testTooMuchWorkGivesNoPicture() throws {
        let strip = pictures.color(PlatformColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1e6, height: 1e6))
        XCTAssertNil(pictures.renderer(managesColor: false).image(strip.resized(to: CGSize(width: 10, height: 10)), in: CGRect(x: 0, y: 0, width: 10, height: 10)))
    }
}
