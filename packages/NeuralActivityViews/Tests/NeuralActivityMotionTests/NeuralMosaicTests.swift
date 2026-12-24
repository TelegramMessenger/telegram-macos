import Foundation
import NeuralActivityMotion
import XCTest

final class NeuralMosaicTests: XCTestCase {
    private let size = CGSize(width: 40, height: 40)
    private let center = SIMD2<Float>(20, 20)

    private func pixels(_ color: [UInt8], side: Int = 8) throws -> NeuralPixels {
        try XCTUnwrap(NeuralPixels(bytes: (0 ..< side * side).flatMap { _ in color }, width: side, height: side))
    }

    private func render(_ mosaic: NeuralMosaic, _ frame: ChatNeuralFrame = ChatNeuralFrame(), settling: Float = 0, scale: CGFloat = 2) -> NeuralPixels? {
        let homes = NeuralMosaic.homes(size: size, radius: 16, cell: 4)
        return mosaic.render(frame, homes: homes, time: 2, settling: settling, center: center, radius: 16, cell: 4, size: size, scale: scale)
    }

    private func pixel(_ image: NeuralPixels, _ x: Int, _ y: Int) -> [UInt8] {
        Array(image.bytes[(y * image.width + x) * 4 ..< (y * image.width + x) * 4 + 4])
    }

    func testPixelsNeedMatchingBytes() {
        XCTAssertNil(NeuralPixels(bytes: [0, 0, 0], width: 1, height: 1))
        XCTAssertNil(NeuralPixels(bytes: [], width: 0, height: 4))
        XCTAssertNotNil(NeuralPixels(bytes: [1, 2, 3, 4], width: 1, height: 1))
    }

    func testHomesFillTheDiscInARowPattern() {
        let homes = NeuralMosaic.homes(size: size, radius: 16, cell: 4)
        XCTAssertFalse(homes.isEmpty)
        XCTAssertEqual(Set(homes).count, homes.count)
        XCTAssertTrue(homes.allSatisfy { ($0.x - 20) * ($0.x - 20) + ($0.y - 20) * ($0.y - 20) < 14.4 * 14.4 })
        XCTAssertTrue(homes.contains(SIMD2(22, 22)))
        XCTAssertTrue(homes.contains(SIMD2(20, 26)))
        XCTAssertTrue(NeuralMosaic.homes(size: size, radius: 16, cell: 0).isEmpty)
    }

    func testNothingIsDrawnWithoutASourceOrHomes() throws {
        let mosaic = NeuralMosaic()
        XCTAssertNil(render(mosaic))
        mosaic.source = try pixels([255, 0, 0, 255])
        XCTAssertNotNil(render(mosaic))
        XCTAssertNil(mosaic.render(ChatNeuralFrame(), homes: [], time: 0, settling: 0, center: center, radius: 16, cell: 4, size: size, scale: 1))
    }

    func testTilesTakeTheColorOfTheImageAsBGRA() throws {
        let mosaic = NeuralMosaic()
        mosaic.source = try pixels([255, 0, 0, 255])
        let image = try XCTUnwrap(render(mosaic))
        XCTAssertEqual([image.width, image.height], [80, 80])
        let tile = pixel(image, 44, 44)
        XCTAssertEqual(tile[0], 0)
        XCTAssertEqual(tile[1], 0)
        XCTAssertEqual(tile[2], 153)
        XCTAssertEqual(tile[3], 255)
        XCTAssertEqual(pixel(image, 0, 0), [0, 0, 0, 0])
    }

    func testANewSourceReplacesTheTiles() throws {
        let mosaic = NeuralMosaic()
        mosaic.source = try pixels([255, 0, 0, 255])
        _ = render(mosaic)
        mosaic.source = try pixels([0, 0, 255, 255])
        let tile = pixel(try XCTUnwrap(render(mosaic)), 44, 44)
        XCTAssertEqual(tile[2], 0)
        XCTAssertGreaterThan(tile[0], 0)
    }

    func testColorsStayPremultipliedWhileTilesFly() throws {
        let mosaic = NeuralMosaic()
        mosaic.source = try pixels([250, 200, 90, 255])
        var cloud = ChatNeuralCloud(seed: 4)
        for index in 0 ... 120 { cloud.step(to: Double(index) / 60) }
        let still = try XCTUnwrap(render(mosaic))
        let flying = try XCTUnwrap(render(mosaic, cloud.frame(time: 2, size: size), settling: 1))
        XCTAssertNotEqual(still.bytes, flying.bytes)
        for image in [still, flying] {
            XCTAssertTrue(stride(from: 0, to: image.bytes.count, by: 4).allSatisfy { max(image.bytes[$0], image.bytes[$0 + 1], image.bytes[$0 + 2]) <= image.bytes[$0 + 3] })
        }
        XCTAssertEqual(try XCTUnwrap(render(mosaic)).bytes, still.bytes)
    }

    func testDimensionSwapAndOffscreenPiecesDoNotLeakOrTrap() throws {
        var sourceBytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        for i in 0 ..< 16 * 16 {
            sourceBytes[i * 4] = UInt8((i * 19 + 40) & 255)
            sourceBytes[i * 4 + 1] = UInt8((i * 37 + 90) & 255)
            sourceBytes[i * 4 + 2] = UInt8((i * 71 + 130) & 255)
            sourceBytes[i * 4 + 3] = 255
        }
        let source = try XCTUnwrap(NeuralPixels(bytes: sourceBytes, width: 16, height: 16))
        let reused = NeuralMosaic()
        reused.source = source
        var cloud = ChatNeuralCloud(seed: 11)
        for step in 0 ... 60 { cloud.step(to: Double(step) / 60, size: CGSize(width: 120, height: 120)) }
        let wideFrame = cloud.frame(time: 1, size: CGSize(width: 120, height: 120))
        let sizes = [CGSize(width: 30, height: 60), CGSize(width: 60, height: 30), CGSize(width: 37, height: 41), CGSize(width: 30, height: 60)]
        for (index, box) in sizes.enumerated() {
            let homes = NeuralMosaic.homes(size: box, radius: 14, cell: 3.5)
            let mid = SIMD2<Float>(Float(box.width) * 0.5, Float(box.height) * 0.5)
            let active = index % 2 == 0
            let frame = active ? wideFrame : ChatNeuralFrame()
            let actual = try XCTUnwrap(reused.render(frame, homes: homes, time: 1.5, settling: active ? 1 : 0, center: mid, radius: 14, cell: 3.5, size: box, scale: 2))
            let fresh = NeuralMosaic()
            fresh.source = source
            let expected = try XCTUnwrap(fresh.render(frame, homes: homes, time: 1.5, settling: active ? 1 : 0, center: mid, radius: 14, cell: 3.5, size: box, scale: 2))
            XCTAssertEqual(actual.bytes, expected.bytes, "step \(index)")
        }
    }
}
