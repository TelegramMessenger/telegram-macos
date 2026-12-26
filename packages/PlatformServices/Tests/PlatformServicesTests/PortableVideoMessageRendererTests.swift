import Foundation
@testable import PlatformServices
import XCTest

final class PortableVideoMessageRendererTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int, look: PlatformVideoFrame.Look = .init(), luma: (Int, Int) -> UInt8, chroma: (Int, Int) -> (UInt8, UInt8) = { _, _ in (128, 128) }) throws -> PlatformVideoFrame {
        let (columns, rows) = ((width + 1) / 2, (height + 1) / 2)
        let pairs = (0 ..< columns * rows).map { chroma($0 % columns, $0 / columns) }
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: (0 ..< width * height).map { luma($0 % width, $0 / width) } + pairs.map(\.0) + pairs.map(\.1)))
    }

    private func upright(_ frame: PlatformVideoFrame, _ column: Int, _ row: Int) -> UInt8 {
        let (x, y): (Int, Int) = switch frame.look.turn {
        case .none: (column, row)
        case .quarter: (row, frame.height - 1 - column)
        case .half: (frame.width - 1 - column, frame.height - 1 - row)
        case .threeQuarters: (frame.width - 1 - row, column)
        }
        return frame.planes[y * frame.width + x]
    }

    private func decoration() throws -> PlatformVideoMessageDecoration {
        func image(_ width: Int, _ height: Int) throws -> PlatformImage {
            let pixels = [UInt8]([255, 0, 0, 255]).repeated(width * height / 2) + [UInt8](repeating: 0, count: width * height * 2)
            return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))))
        }
        return PlatformVideoMessageDecoration(watermark: try image(60, 60), planeFrames: try image(30, 60), planeFrameCount: 2)
    }

    private func color(_ frame: PlatformVideoFrame, _ column: Int, _ row: Int) throws -> [Int] {
        let pixels = try XCTUnwrap(frame.image?.pixels).premultipliedRGBA, start = pixels.startIndex + (row * frame.width + column) * 4
        return pixels[start ..< start + 3].map(Int.init)
    }

    func testTheCircleIsTheMirroredMiddleOfTheCamera() throws {
        let renderer = try XCTUnwrap(PortableVideoMessageRenderer(try frame(200, 200) { _, _ in 100 }, side: 200, decoration: nil))
        for (width, height) in [(200, 200), (320, 200), (200, 320)] {
            for turn in [PlatformVideoFrame.Turn.none, .quarter, .half, .threeQuarters] {
                let camera = try frame(width, height, look: .init(turn: turn)) { column, row in UInt8(16 + (column * 7 + row * 13) % 200) }
                let picture = try XCTUnwrap(renderer.render(camera, decorationFrame: 0))
                XCTAssertEqual([picture.width, picture.height], [200, 200])
                XCTAssertEqual(picture.look, .init())
                let size = camera.displaySize, shift = (x: (Int(size.width) - 200) / 2, y: (Int(size.height) - 200) / 2)
                for (column, row) in [(100, 100), (99, 100), (30, 100), (170, 60), (100, 5), (100, 190), (60, 160)] {
                    XCTAssertEqual(picture.planes[row * 200 + column], upright(camera, shift.x + 199 - column, shift.y + row), "\(width)x\(height) \(turn) \(column) \(row)")
                }
            }
        }
    }

    func testEverySizeKeepsItsColorsAndHasADarkSurround() throws {
        for (width, height, isFullRange) in [(1280, 720, false), (641, 483, true), (64, 48, false), (16, 16, true)] {
            for matrix in [PlatformVideoFrame.Matrix.bt601, .bt709] {
                let look = PlatformVideoFrame.Look(matrix: matrix, isFullRange: isFullRange), camera = try frame(width, height, look: look, luma: { _, _ in 176 }, chroma: { _, _ in (88, 200) })
                let picture = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: 300, decoration: nil)?.render(camera, decorationFrame: 0))
                let black = isFullRange ? 0 : 16, middle = 150 * 300 + 150, chroma = 90_000
                XCTAssertEqual(picture.look, look)
                XCTAssertEqual([picture.planes[middle], picture.planes[chroma + 75 * 151], picture.planes[chroma + 22_500 + 75 * 151]], [176, 88, 200])
                XCTAssertEqual(Int(picture.planes[0]), black + (176 - black) / 4)
                XCTAssertEqual([picture.planes[chroma], picture.planes[chroma + 22_500]], [118, 146])
            }
        }
    }

    func testAScaledPictureIsTheAverageOfTheCamera() throws {
        let camera = try frame(600, 600) { column, row in (column + row) % 2 == 0 ? 20 : 220 }
        let picture = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: 300, decoration: nil)?.render(camera, decorationFrame: 0))
        XCTAssertEqual(Set(picture.planes[150 * 300 + 50 ..< 150 * 300 + 250]), [120])
        let edge = try frame(1280, 720) { column, _ in column < 640 ? 40 : 200 }
        let halves = try XCTUnwrap(PortableVideoMessageRenderer(edge, side: 300, decoration: nil)?.render(edge, decorationFrame: 0))
        XCTAssertEqual([100, 149, 150, 200].map { halves.planes[150 * 300 + $0] }, [200, 200, 40, 40])
    }

    func testTheSurroundCarriesTheLogoAndTheMovingPlane() throws {
        let camera = try frame(320, 200) { _, _ in 124 }
        let renderer = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: 200, decoration: decoration()))
        let first = try XCTUnwrap(renderer.render(camera, decorationFrame: 2)), second = try XCTUnwrap(renderer.render(camera, decorationFrame: 3))
        for (column, row, picture, isRed) in [(195, 155, first, true), (195, 195, first, false), (3, 190, first, true), (3, 190, second, false), (3, 3, first, false), (195, 3, first, false)] {
            let color = try color(picture, column, row)
            XCTAssertEqual(color[0] > 240 && color[1] < 12 && color[2] < 12, isRed, "\(column) \(row) \(color)")
            if !isRed { XCTAssertEqual(color, [31, 31, 31]) }
        }
        XCTAssertEqual(first.planes[100 * 200 + 100], 124)
    }

    func testACameraMayTurnButNotChangeItsColors() throws {
        let camera = try frame(64, 48) { _, _ in 100 }, renderer = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: 32, decoration: nil))
        XCTAssertNotNil(renderer.render(try frame(48, 64, look: .init(turn: .quarter)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(renderer.render(try frame(64, 48, look: .init(matrix: .bt601)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(renderer.render(try frame(64, 48, look: .init(isFullRange: true)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(PortableVideoMessageRenderer(try frame(64, 8) { _, _ in 100 }, side: 32, decoration: nil))
    }

    func testEveryTurnAndSizeKeepsItsExactPixels() throws {
        var state: UInt32 = 7
        func noise() -> UInt8 {
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
        var sums: [UInt32] = []
        for (width, height, side) in [(320, 200, 120), (97, 131, 64), (40, 30, 90), (363, 482, 120)] {
            for turn in [PlatformVideoFrame.Turn.none, .quarter, .half, .threeQuarters] {
                let camera = try frame(width, height, look: .init(turn: turn), luma: { _, _ in noise() }, chroma: { _, _ in (noise(), noise()) })
                let renderer = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: side, decoration: decoration()))
                let picture = try XCTUnwrap(renderer.render(camera, decorationFrame: 3))
                sums.append(picture.planes.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 })
            }
        }
        XCTAssertEqual(sums, [
            1_523_584_348, 1_390_807_559, 4_085_677_267, 1_375_290_853,
            599_795_873, 474_788_451, 958_178_024, 595_892_246,
            126_546_276, 3_039_135_132, 3_822_748_534, 1_837_584_134,
            1_247_798_356, 3_174_368_445, 3_981_085_670, 1_953_591_166,
        ])
    }

    func testAMirroredFrameShowsTheOtherSide() throws {
        for turn in [PlatformVideoFrame.Turn.none, .quarter, .half, .threeQuarters] {
            let camera = try frame(9, 6, look: .init(turn: turn), luma: { UInt8($0 * 10 + $1) }, chroma: { (UInt8($0), UInt8(100 + $1)) })
            let mirrored = try XCTUnwrap(camera.mirrored), size = camera.displaySize
            XCTAssertEqual(mirrored.displaySize, size)
            for row in 0 ..< Int(size.height) {
                for column in 0 ..< Int(size.width) { XCTAssertEqual(upright(mirrored, column, row), upright(camera, Int(size.width) - 1 - column, row)) }
            }
            XCTAssertEqual(mirrored.mirrored, camera)
            XCTAssertEqual(mirrored.planes[54 ..< 59], [4, 3, 2, 1, 0])
            XCTAssertEqual(mirrored.planes[69 ..< 74], [100, 100, 100, 100, 100])
        }
    }

    func testThePictureHasTheColorsOfTheFrame() throws {
        for (matrix, isFullRange) in [(PlatformVideoFrame.Matrix.bt601, false), (.bt601, true), (.bt709, false), (.bt709, true)] {
            let look = PlatformVideoFrame.Look(matrix: matrix, isFullRange: isFullRange), colors = VideoColors(look)
            let wanted: [UInt8] = [200, 40, 90, 255], pixels = wanted.repeated(4)
            let values = (0 ..< 3).map { colors.channel($0, of: pixels, side: 2, frames: 1, to: $0 == 0 ? 2 : 1)[0].value }
            let camera = try frame(4, 4, look: look, luma: { _, _ in UInt8(values[0] + colors.black) }, chroma: { _, _ in (UInt8(values[1] + 128), UInt8(values[2] + 128)) })
            XCTAssertTrue(zip(try color(camera, 1, 2), wanted).allSatisfy { abs($0 - Int($1)) <= 2 })
        }
    }
}

private extension [UInt8] {
    func repeated(_ count: Int) -> [UInt8] { (0 ..< count).flatMap { _ in self } }
}
