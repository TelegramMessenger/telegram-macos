import XCTest
@testable import CallVideoCore

private struct Generator {
    var state: UInt64

    mutating func next() -> UInt8 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return UInt8(truncatingIfNeeded: state >> 24)
    }

    mutating func bytes(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in next() } }
}

final class CallVideoConversionTests: XCTestCase {
    private struct Case {
        let frame: CallVideoFrame
        let pixels: CallVideoFrame.Pixels
    }

    private func make(_ width: Int, _ height: Int, padding: (Int, Int, Int) = (0, 0, 0), tail: Int = 0, angle: Float = 0, mirror: CallVideoFrame.MirrorDirection = [], random: inout Generator) throws -> Case {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: width, height: height))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), rotationAngle: angle, mirrorDirection: mirror))
        let strides = (layout.luma.width + padding.0, layout.chroma.width + padding.1, layout.chroma.width + padding.2)
        let pixels = CallVideoFrame.Pixels(y: random.bytes(strides.0 * (height - 1) + width + tail), strideY: strides.0,
                                           u: random.bytes(strides.1 * (layout.chroma.height - 1) + layout.chroma.width + tail), strideU: strides.1,
                                           v: random.bytes(strides.2 * (layout.chroma.height - 1) + layout.chroma.width + tail), strideV: strides.2)
        return Case(frame: frame, pixels: pixels)
    }

    func testPaddedPlanesTurnAndMirrorWithNativeRGBAAndBGRAByteOrder() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 3, height: 2))
        let pixels = CallVideoFrame.Pixels(y: [80, 100, 120, 0, 255, 140, 160, 180, 77], strideY: 5,
                                           u: [90, 160, 3], strideU: 3, v: [150, 110, 53, 8], strideV: 4)
        let colours: [[UInt8]] = [[112, 77, 14, 255], [132, 97, 34, 255], [95, 121, 178, 255],
                                   [172, 137, 74, 255], [192, 157, 94, 255], [155, 181, 238, 255]]
        let cases: [(Int, CallVideoFrame.MirrorDirection, [Int])] = [
            (0, [], [0, 1, 2, 3, 4, 5]), (1, [], [3, 0, 4, 1, 5, 2]),
            (1, .horizontal, [5, 2, 4, 1, 3, 0]), (1, .vertical, [0, 3, 1, 4, 2, 5]),
            (1, [.horizontal, .vertical], [2, 5, 1, 4, 0, 3]),
            (2, [], [5, 4, 3, 2, 1, 0]), (3, [], [2, 5, 1, 4, 0, 3]),
        ]
        for (quarter, mirror, order) in cases {
            let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma),
                                                    rotationAngle: Float.pi * Float(quarter) / 2, mirrorDirection: mirror))
            let dimensions = quarter % 2 == 0 ? [3, 2] : [2, 3]
            let expected = order.flatMap { colours[$0] }
            let rgba = try XCTUnwrap(frame.bitmap(pixels, order: .rgba))
            XCTAssertEqual([rgba.width, rgba.height], dimensions)
            XCTAssertEqual(rgba.order, .rgba)
            XCTAssertEqual(rgba.bytes, expected)
            XCTAssertEqual(rgba, frame.bitmap(pixels, size: .init(width: 3, height: 2), order: .rgba))
            let bgra = try XCTUnwrap(frame.bitmap(pixels, order: .bgra))
            XCTAssertEqual([bgra.width, bgra.height], dimensions)
            XCTAssertEqual(bgra.order, .bgra)
            XCTAssertEqual(bgra.bytes, order.flatMap { [colours[$0][2], colours[$0][1], colours[$0][0], 255] })
            let image = try XCTUnwrap(frame.render(pixels))
            XCTAssertEqual([image.width, image.height], dimensions)
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(expected))
            if quarter == 1 && mirror == [.horizontal, .vertical] {
                let smaller = try XCTUnwrap(frame.bitmap(pixels, size: .init(width: 2, height: 1), order: .rgba))
                XCTAssertEqual([smaller.width, smaller.height], [1, 2])
                XCTAssertEqual(smaller.bytes, [144, 139, 136, 255, 114, 109, 106, 255])
            }
        }
    }

    func testAQuarterTurnSwapsTheSidesAndAnUnknownAngleIsRefused() throws {
        var random = Generator(state: 7)
        let item = try make(6, 4, random: &random)
        let upright = try XCTUnwrap(item.frame.bitmap(item.pixels))
        let turned = try XCTUnwrap(CallVideoFrame(pixelLayout: item.frame.pixelLayout, rotationAngle: .pi / 2)?.bitmap(item.pixels))
        XCTAssertEqual([upright.width, upright.height, turned.width, turned.height], [6, 4, 4, 6])
        XCTAssertNil(CallVideoFrame(pixelLayout: item.frame.pixelLayout, rotationAngle: 1)?.bitmap(item.pixels))
        XCTAssertNil(CallVideoFrame(pixelLayout: item.frame.pixelLayout, rotationAngle: .nan)?.bitmap(item.pixels))
    }

    func testFramesAreCheckedBeforeAByteIsRead() throws {
        var random = Generator(state: 11)
        let good = try make(9, 5, padding: (2, 1, 1), random: &random)
        XCTAssertNotNil(good.frame.bitmap(good.pixels))
        func with(y: [UInt8]? = nil, strideY: Int? = nil, u: [UInt8]? = nil, strideU: Int? = nil, v: [UInt8]? = nil, strideV: Int? = nil) -> CallVideoFrame.Pixels {
            .init(y: y ?? good.pixels.y, strideY: strideY ?? good.pixels.strideY, u: u ?? good.pixels.u, strideU: strideU ?? good.pixels.strideU, v: v ?? good.pixels.v, strideV: strideV ?? good.pixels.strideV)
        }
        let bad = [with(y: Array(good.pixels.y.dropLast())), with(u: Array(good.pixels.u.dropLast())), with(v: Array(good.pixels.v.dropLast())),
                   with(strideY: 8), with(strideU: 4), with(strideV: 0), with(strideY: -9), with(strideY: Int.max), with(strideU: Int.max), with(strideV: Int(Int32.max) + 1),
                   with(y: []), with(u: []), with(v: []), with(strideY: 1 << 40)]
        for pixels in bad { XCTAssertNil(good.frame.bitmap(pixels)) }
        let wide = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 4097, height: 4096), uv: .init(width: 2049, height: 2048))))
        XCTAssertNil(wide.bitmap(.init(y: [], strideY: 4097, u: [], strideU: 2049, v: [], strideV: 2049)))
        let bgra = try XCTUnwrap(CallVideoFrame(pixelLayout: .bgra(.init(width: 9, height: 5))))
        XCTAssertNil(bgra.bitmap(good.pixels))
        let lopsided = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 9, height: 5), uv: .init(width: 9, height: 5))))
        XCTAssertNil(lopsided.bitmap(good.pixels))
    }

    func testAFlatPictureStaysFlatAtEverySize() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 641, height: 359))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma)))
        let pixels = CallVideoFrame.Pixels(y: [UInt8](repeating: 200, count: 641 * 359), strideY: 641, u: [UInt8](repeating: 90, count: 321 * 180), strideU: 321, v: [UInt8](repeating: 170, count: 321 * 180), strideV: 321)
        let full = try XCTUnwrap(frame.bitmap(pixels))
        let first = Array(full.bytes[0 ..< 4])
        for size in [(641, 359), (640, 358), (320, 180), (161, 90), (7, 3), (1, 1), (3, 359), (641, 2)] {
            let picture = try XCTUnwrap(frame.bitmap(pixels, size: .init(width: size.0, height: size.1)))
            XCTAssertEqual(picture.bytes.count, size.0 * size.1 * 4)
            XCTAssertTrue(stride(from: 0, to: picture.bytes.count, by: 4).allSatisfy { Array(picture.bytes[$0 ..< $0 + 4]) == first })
        }
    }

    func testPictureSizesOutsideTheFrameAreRefused() throws {
        var random = Generator(state: 3)
        let item = try make(10, 6, random: &random)
        for size in [(0, 1), (1, 0), (-1, 3), (11, 6), (10, 7), (Int.max, 1), (1, Int.max)] {
            XCTAssertNil(item.frame.bitmap(item.pixels, size: .init(width: size.0, height: size.1)))
        }
    }

    func testSizesFollowTheRuleOfTheMacConverter() {
        func old(_ frame: CGSize, _ size: CGSize) -> CallVideoPictureSize {
            let scale = min(1, max(size.width / frame.width, size.height / frame.height))
            return CallVideoPictureSize(width: max(1, Int((frame.width * scale).rounded(.up))), height: max(1, Int((frame.height * scale).rounded(.up))))
        }
        let frames = [(1, 1), (2, 1), (640, 360), (641, 481), (1280, 720), (1920, 1080), (1080, 1920), (3, 4096), (4096, 4096)].map { CGSize(width: $0.0, height: $0.1) }
        let wanted: [CGSize] = [.zero, CGSize(width: 1, height: 1), CGSize(width: 0.4, height: 0.4), CGSize(width: 300, height: 200), CGSize(width: 320, height: 180), CGSize(width: 321, height: 181), CGSize(width: 640, height: 360),
                                CGSize(width: 1000, height: 10), CGSize(width: 10, height: 1000), CGSize(width: 5000, height: 5000), CGSize(width: -5, height: 80), CGSize(width: 1e12, height: 3), CGSize(width: 777.7, height: 444.4), CGSize(width: CGFloat.nan, height: 50), CGSize(width: 50, height: CGFloat.nan)]
        for frame in frames {
            for size in wanted {
                let fitted = CallVideoPictureSizes.fitted(frame, covering: size)
                XCTAssertEqual(fitted, old(frame, size), "\(frame) \(size)")
                XCTAssertLessThanOrEqual(fitted.width, Int(frame.width))
                XCTAssertLessThanOrEqual(fitted.height, Int(frame.height))
            }
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(CGSize(width: 640, height: 360), covering: CGSize(width: 320, height: 180)), CallVideoPictureSize(width: 320, height: 180))
        XCTAssertEqual(CallVideoPictureSizes.fitted(CGSize(width: 800, height: 400), covering: CGSize(width: 100, height: 100)), CallVideoPictureSize(width: 200, height: 100))
    }

    func testSizesNeverTrapOnFramesOrSlotsThatAreNotNumbers() {
        let one = CallVideoPictureSize(width: 1, height: 1)
        let frame = CGSize(width: 640, height: 360)
        for bad in [CGSize.zero, CGSize(width: -1, height: 5), CGSize(width: CGFloat.nan, height: 5), CGSize(width: CGFloat.infinity, height: 5), CGSize(width: -CGFloat.infinity, height: CGFloat.nan)] {
            let fitted = CallVideoPictureSizes.fitted(bad, covering: CGSize(width: 10, height: 10))
            XCTAssertTrue(fitted.width >= 1 && fitted.height >= 1)
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(.zero, covering: CGSize(width: 10, height: 10)), one)
        for bad in [CGSize(width: CGFloat.nan, height: CGFloat.nan), CGSize(width: -CGFloat.infinity, height: 3), CGSize(width: 0, height: -2), CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity), CGSize(width: CGFloat.infinity, height: 1)] {
            let fitted = CallVideoPictureSizes.fitted(frame, covering: bad)
            XCTAssertTrue((1 ... 640).contains(fitted.width) && (1 ... 360).contains(fitted.height), "\(bad)")
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(frame, covering: CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity)), one)
        XCTAssertEqual(CallVideoPictureSizes.fitted(frame, covering: CGSize(width: CGFloat.infinity, height: 1)), CallVideoPictureSize(width: 640, height: 360))
        let plan = CallVideoPictureSizes.plan(for: frame, wanted: [1: CGSize(width: 320, height: 180), 2: CGSize(width: 320, height: 100), 3: CGSize(width: 9999, height: 9999)])
        XCTAssertEqual(plan, [1: .init(width: 320, height: 180), 2: .init(width: 320, height: 180), 3: .init(width: 640, height: 360)])
    }
}
