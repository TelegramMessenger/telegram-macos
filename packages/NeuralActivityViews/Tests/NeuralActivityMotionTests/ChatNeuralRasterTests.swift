import Foundation
@testable import NeuralActivityMotion
import XCTest

final class ChatNeuralRasterTests: XCTestCase {
    private let white = SIMD4<Float>(1, 1, 1, 1)
    private let color = SIMD4<Float>(0.2, 0.4, 0.8, 0.5)

    private func assertRect(_ actual: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.origin.x, expected.origin.x, file: file, line: line)
        XCTAssertEqual(actual.origin.y, expected.origin.y, file: file, line: line)
        XCTAssertEqual(actual.size.width, expected.size.width, file: file, line: line)
        XCTAssertEqual(actual.size.height, expected.size.height, file: file, line: line)
    }

    func testMaskSamplesPixelCentersAndTransparentEdges() throws {
        let mask = try XCTUnwrap(ChatNeuralMask(width: 2, height: 2, bytes: [0, 255, 255, 0]))
        XCTAssertEqual(mask.sample(0.5, 0.5), 0)
        XCTAssertEqual(mask.sample(1.5, 0.5), 1)
        XCTAssertEqual(mask.sample(1, 1), 0.5)
        XCTAssertEqual(mask.sample(2, 0.5), 0.5)
        XCTAssertEqual(mask.sample(3, 0.5), 0)
        XCTAssertNil(ChatNeuralMask(width: 2, height: 2, bytes: [0]))
        XCTAssertNil(ChatNeuralMask(width: 0, height: 2, bytes: []))
    }

    func testEmptyFrameAndPremultipliedCorePixel() throws {
        let raster = NeuralRaster()
        let size = CGSize(width: 1, height: 1)
        let empty = raster.render(ChatNeuralFrame(), components: color, srgb: white, size: size, scale: 1, mask: nil)
        XCTAssertEqual(try XCTUnwrap(empty.pixels).bytes, [0, 0, 0, 0])
        assertRect(empty.rect, CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 1, height: 1)))
        let largeEmpty = raster.render(ChatNeuralFrame(), components: color, srgb: white, size: CGSize(width: 200, height: 200), scale: 1, mask: nil)
        XCTAssertNil(largeEmpty.pixels)
        assertRect(largeEmpty.rect, CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0)))
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(0.5, 0.5, 1, 1)
        let output = raster.render(frame, components: color, srgb: white, size: size, scale: 1, mask: nil)
        let pixels = try XCTUnwrap(output.pixels)
        assertRect(output.rect, CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 1, height: 1)))
        XCTAssertEqual(pixels.bytes, [66, 33, 17, 83])
        XCTAssertFalse(output.usesSRGB)
    }

    func testFlareSelectsSRGBOnlyForBrightTint() throws {
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(12, 12, 4, 0.8)
        frame.disk = SIMD4(12, 12, 6, 0.7)
        frame.flare = SIMD4(0.2, 0.4, 0.3, 1.4)
        let size = CGSize(width: 24, height: 24)
        let raster = NeuralRaster()
        let bright = raster.render(frame, components: color, srgb: white, size: size, scale: 2, mask: nil)
        let dark = raster.render(frame, components: color, srgb: color, size: size, scale: 2, mask: nil)
        XCTAssertTrue(bright.usesSRGB)
        XCTAssertFalse(dark.usesSRGB)
        XCTAssertNotEqual(try XCTUnwrap(bright.pixels).bytes, try XCTUnwrap(dark.pixels).bytes)
        assertRect(bright.rect, dark.rect)
    }

    func testMaskCutsOutTheMorphAtTheCenter() throws {
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(2.5, 2.5, 1, 0)
        frame.disk = SIMD4(2.5, 2.5, 2, 1)
        frame.mark = SIMD4(1, 0, 1, 0)
        let size = CGSize(width: 5, height: 5)
        let mask = try XCTUnwrap(ChatNeuralMask(width: 5, height: 5, bytes: [UInt8](repeating: 255, count: 25)))
        let raster = NeuralRaster()
        let solid = try XCTUnwrap(raster.render(frame, components: white, srgb: white, size: size, scale: 1, mask: nil).pixels)
        let cutout = try XCTUnwrap(raster.render(frame, components: white, srgb: white, size: size, scale: 1, mask: mask).pixels)
        XCTAssertEqual(solid.bytes[(2 * 5 + 2) * 4 + 3], 255)
        XCTAssertEqual(cutout.bytes[(2 * 5 + 2) * 4 + 3], 0)
    }

    func testBufferReuseDoesNotLeakPreviousFrame() throws {
        let raster = NeuralRaster()
        let size = CGSize(width: 240, height: 160)
        var cloud = ChatNeuralCloud(seed: 71)
        cloud.step(to: 0, size: size)
        cloud.step(to: 1, size: size)
        var frame = cloud.frame(time: 1, size: size)
        frame.flare = SIMD4(0.2, 0.4, 0.3, 1.4)
        let large = raster.render(frame, components: color, srgb: white, size: size, scale: 2, mask: nil)
        XCTAssertNotNil(large.pixels)
        var small = ChatNeuralFrame()
        small.core = SIMD4(12, 12, 3, 0.8)
        let little = CGSize(width: 24, height: 24)
        let actual = raster.render(small, components: color, srgb: white, size: little, scale: 1, mask: nil)
        let expected = NeuralRaster().render(small, components: color, srgb: white, size: little, scale: 1, mask: nil)
        assertRect(actual.rect, expected.rect)
        XCTAssertEqual(try XCTUnwrap(actual.pixels).bytes, try XCTUnwrap(expected.pixels).bytes)
        let repeated = raster.render(frame, components: color, srgb: white, size: size, scale: 2, mask: nil)
        XCTAssertEqual(try XCTUnwrap(repeated.pixels).bytes, try XCTUnwrap(large.pixels).bytes)
    }
}
