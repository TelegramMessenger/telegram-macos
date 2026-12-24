#if !canImport(Darwin)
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

private enum OldConverter {
    static func rgba(_ frame: CallVideoFrame, _ pixels: CallVideoFrame.Pixels) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard frame.fitsSoftwareRenderer, case let .biPlanar(size, chroma) = frame.pixelLayout, let layout = CallVideoFrame.I420Layout(width: size.width, height: size.height), layout.chroma == chroma,
              layout.acceptsI420(y: (pixels.y.count, pixels.strideY), u: (pixels.u.count, pixels.strideU), v: (pixels.v.count, pixels.strideV)) else { return nil }
        return image(frame, size) { column, row in
            let luma = Float(pixels.y[row * pixels.strideY + column])
            let uIndex: Int = row / 2 * pixels.strideU + column / 2
            let vIndex: Int = row / 2 * pixels.strideV + column / 2
            let sample = (pixels.u[uIndex], pixels.v[vIndex])
            let u = Float(sample.0) - 127.5, v = Float(sample.1) - 127.5
            func byte(_ value: Float) -> UInt8 { UInt8(clamping: Int(value.rounded())) }
            let red: Float = luma + 1.403 * v
            let green: Float = luma - 0.344 * u - 0.714 * v
            let blue: Float = luma + 1.770 * u
            return (byte(red), byte(green), byte(blue))
        }
    }

    private static func image(_ frame: CallVideoFrame, _ size: CallVideoFrame.Plane, rgb: (Int, Int) -> (UInt8, UInt8, UInt8)) -> (width: Int, height: Int, bytes: [UInt8])? {
        let w = size.width, h = size.height
        let width, height: Int
        var dx, dy: Int
        switch frame.rotationAngle {
        case 0: (width, height, dx, dy) = (w, h, 1, w)
        case Float.pi / 2: (width, height, dx, dy) = (h, w, h, -1)
        case Float.pi: (width, height, dx, dy) = (w, h, -1, -w)
        case Float.pi * 3 / 2: (width, height, dx, dy) = (h, w, -h, 1)
        default: return nil
        }
        if frame.mirrorDirection.contains(.horizontal) { dx = -dx }
        if frame.mirrorDirection.contains(.vertical) { dy = -dy }
        let start = (dx < 0 ? (1 - w) * dx : 0) + (dy < 0 ? (1 - h) * dy : 0)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0 ..< h {
            var offset = (start + y * dy) * 4
            for x in 0 ..< w {
                let (r, g, b) = rgb(x, y)
                rgba[offset] = r
                rgba[offset + 1] = g
                rgba[offset + 2] = b
                offset += dx * 4
            }
        }
        return (width, height, rgba)
    }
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

    func testEveryLumaAndChromaTripleGivesTheBytesOfTheOldConverter() throws {
        let side = 4096
        var y = [UInt8](repeating: 0, count: side * side), u = [UInt8](repeating: 0, count: side * side / 4), v = u
        let half = side / 2
        for block in 0 ..< half * half {
            let (row, column) = (block / half, block % half)
            u[block] = UInt8(block & 255)
            v[block] = UInt8(block >> 8 & 255)
            let lumaStart = UInt8((block >> 16) * 4)
            for quad in 0 ..< 4 {
                let lumaRow: Int = row * 2 + quad / 2
                let lumaColumn: Int = column * 2 + quad % 2
                y[lumaRow * side + lumaColumn] = lumaStart &+ UInt8(quad)
            }
        }
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: side, height: side), uv: .init(width: half, height: half))))
        let pixels = CallVideoFrame.Pixels(y: y, strideY: side, u: u, strideU: half, v: v, strideV: half)
        let old = try XCTUnwrap(OldConverter.rgba(frame, pixels))
        let new = try XCTUnwrap(frame.bitmap(pixels, order: .rgba))
        XCTAssertEqual([new.width, new.height], [side, side])
        XCTAssertTrue(new.bytes == old.bytes)
        var hit = [Bool](repeating: false, count: 1 << 24)
        for index in 0 ..< side * side {
            let chroma: Int = index / 2 / side * half + index % side / 2
            let key: Int = Int(y[index]) * 65536 + Int(u[chroma]) * 256 + Int(v[chroma])
            hit[key] = true
        }
        XCTAssertEqual(hit.filter { $0 }.count, 1 << 24)
    }

    func testSizesStridesTurnsAndMirrorsGiveTheBytesOfTheOldConverter() throws {
        var random = Generator(state: 0x9E37_79B9_7F4A_7C15)
        let sizes = [(1, 1), (1, 2), (2, 1), (2, 2), (3, 1), (1, 3), (3, 3), (5, 7), (8, 8), (17, 9), (33, 31), (64, 48), (127, 65), (160, 90), (641, 3), (3, 481)]
        let paddings = [(0, 0, 0), (1, 0, 0), (0, 3, 1), (16, 5, 9)]
        let mirrors: [CallVideoFrame.MirrorDirection] = [[], .horizontal, .vertical, [.horizontal, .vertical]]
        var count = 0
        for (width, height) in sizes {
            for padding in paddings {
                for turn in 0 ..< 4 {
                    for mirror in mirrors {
                        let item = try make(width, height, padding: padding, tail: turn == 1 ? 7 : 0, angle: Float.pi * Float(turn) / 2, mirror: mirror, random: &random)
                        let old = try XCTUnwrap(OldConverter.rgba(item.frame, item.pixels))
                        let new = try XCTUnwrap(item.frame.bitmap(item.pixels, order: .rgba))
                        XCTAssertEqual([new.width, new.height], [old.width, old.height])
                        XCTAssertTrue(new.bytes == old.bytes, "\(width)x\(height) \(padding) turn \(turn) \(mirror)")
                        let image = try XCTUnwrap(item.frame.render(item.pixels))
                        XCTAssertEqual([image.width, image.height], [old.width, old.height])
                        XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(old.bytes))
                        let swapped = try XCTUnwrap(item.frame.bitmap(item.pixels, order: .bgra))
                        var expected: [UInt8] = []
                        for start in stride(from: 0, to: old.bytes.count, by: 4) { expected += [old.bytes[start + 2], old.bytes[start + 1], old.bytes[start], 255] }
                        XCTAssertTrue(swapped.bytes == expected)
                        count += 1
                    }
                }
            }
        }
        XCTAssertEqual(count, 1024)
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

    func testReducedPicturesAreTheBoxAverageOfThePlanesConvertedAtTheNewSize() throws {
        var random = Generator(state: 0xC0FFEE)
        let sizes = [(1, 1), (2, 2), (5, 7), (17, 9), (33, 31), (64, 48), (65, 49), (160, 90)]
        var count = 0
        for (width, height) in sizes {
            let item = try make(width, height, padding: (3, 1, 2), random: &random)
            let targets: [(Int, Int)] = [(1, 1), (1, height), (width, 1), (width - width / 3, height - height / 4), (max(1, width / 2), max(1, height / 2)), (width, height), (max(1, width - 1), height)]
            for target in targets {
                guard target.0 >= 1, target.1 >= 1 else { continue }
                let new = try XCTUnwrap(item.frame.bitmap(item.pixels, size: .init(width: target.0, height: target.1), order: .rgba))
                XCTAssertEqual([new.width, new.height], [target.0, target.1])
                func boxed(_ plane: [UInt8], _ stride: Int, _ from: (Int, Int), _ to: (Int, Int)) -> [UInt8] {
                    (0 ..< to.1).flatMap { row in
                        (0 ..< to.0).map { column in
                            let rowStart: Int = row * from.1 / to.1, rowEnd: Int = (row + 1) * from.1 / to.1
                            let columnStart: Int = column * from.0 / to.0, columnEnd: Int = (column + 1) * from.0 / to.0
                            let rows = rowStart ..< rowEnd, columns = columnStart ..< columnEnd
                            let sum = rows.reduce(0) { total, line in total + columns.reduce(0) { $0 + Int(plane[line * stride + $1]) } }
                            let n = rows.count * columns.count
                            return UInt8((sum + n / 2) / n)
                        }
                    }
                }
                let chroma: (Int, Int) = ((width + 1) / 2, (height + 1) / 2)
                let newChroma: (Int, Int) = ((target.0 + 1) / 2, (target.1 + 1) / 2)
                let reduced = CallVideoFrame.Pixels(y: boxed(item.pixels.y, item.pixels.strideY, (width, height), target), strideY: target.0,
                                                    u: boxed(item.pixels.u, item.pixels.strideU, chroma, newChroma), strideU: newChroma.0,
                                                    v: boxed(item.pixels.v, item.pixels.strideV, chroma, newChroma), strideV: newChroma.0)
                let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: target.0, height: target.1))
                let small = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma)))
                let old = try XCTUnwrap(OldConverter.rgba(small, reduced))
                XCTAssertTrue(new.bytes == old.bytes, "\(width)x\(height) to \(target)")
                if target == (width, height) { XCTAssertEqual(new, item.frame.bitmap(item.pixels, order: .rgba)) }
                count += 1
            }
        }
        XCTAssertEqual(count, 56)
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
#endif
