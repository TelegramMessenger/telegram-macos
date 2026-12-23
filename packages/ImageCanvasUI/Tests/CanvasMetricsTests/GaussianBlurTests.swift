import CanvasMetrics
import XCTest

final class GaussianBlurTests: XCTestCase {
    private func image(width: Int, height: Int, _ color: (Int, Int) -> [Float]) -> [Float] {
        (0 ..< height).flatMap { y in (0 ..< width).flatMap { x in color(x, y) } }
    }

    private func assertEqual(_ actual: [Float]?, _ expected: [Float], _ message: String = "", line: UInt = #line) {
        guard let actual, actual.count == expected.count else { return XCTFail("\(message) returned \(actual?.count ?? 0) values", line: line) }
        for (index, pair) in zip(actual, expected).enumerated() {
            XCTAssertEqual(pair.0, pair.1, accuracy: 1e-5, "\(message) at \(index)", line: line)
        }
    }

    func testKernelIsSymmetricAndNormalized() throws {
        for (sigma, radius) in [(0.1, 1), (0.5, 2), (1, 3), (8, 24), (64, 192)] as [(Double, Int)] {
            let blur = try XCTUnwrap(GaussianBlur(sigma: sigma))
            XCTAssertEqual(blur.radius, radius)
            XCTAssertEqual(blur.kernel.count, radius * 2 + 1)
            XCTAssertEqual(blur.kernel, blur.kernel.reversed())
            XCTAssertEqual(blur.kernel.reduce(0, +), 1, accuracy: 1e-5)
            XCTAssertEqual(blur.kernel.max(), blur.kernel[radius])
        }
    }

    func testUniformPixelsStayUniform() throws {
        let blur = try XCTUnwrap(GaussianBlur(sigma: 8))
        for (width, height) in [(1, 1), (7, 1), (1, 7), (9, 5)] {
            let pixels = image(width: width, height: height) { _, _ in [0.25, 0.5, 1.5, 1] }
            assertEqual(blur.apply(to: pixels, width: width, height: height), pixels, "\(width)x\(height)")
        }
    }

    func testImpulseSpreadsByTheKernelInOneChannel() throws {
        let blur = try XCTUnwrap(GaussianBlur(sigma: 0.5))
        let k = blur.kernel
        let pixels = image(width: 7, height: 5) { x, y in [0, x == 3 && y == 2 ? 1 : 0, 0, 0] }
        let expected = image(width: 7, height: 5) { x, y in [0, k.indices.contains(x - 1) ? k[x - 1] * k[y] : 0, 0, 0] }
        assertEqual(blur.apply(to: pixels, width: 7, height: 5), expected)
    }

    func testOnePixelEdgeRepeatsBeyondTheImage() throws {
        let blur = try XCTUnwrap(GaussianBlur(sigma: 0.5))
        let k = blur.kernel
        let edge: [Float] = [k[0] + k[1] + k[2], k[0] + k[1], k[0]]
        let pixels: [Float] = [1, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1]
        let expected = edge.flatMap { value -> [Float] in [value, 0, 0, 1] }
        assertEqual(blur.apply(to: pixels, width: 3, height: 1), expected, "row")
        assertEqual(blur.apply(to: pixels, width: 1, height: 3), expected, "column")
    }

    func testEveryPixelIsTheWeightedSumOfItsClampedNeighbours() throws {
        for (width, height, sigma) in [(1, 1, 8), (9, 1, 0.5), (1, 9, 0.5), (13, 11, 2), (5, 7, 8)] as [(Int, Int, Double)] {
            let blur = try XCTUnwrap(GaussianBlur(sigma: sigma))
            let r = blur.radius
            let pixels = (0 ..< width * height * 4).map { Float(($0 * 7919) % 251) / 250 }
            let expected = image(width: width, height: height) { x, y in
                (0 ..< 4).map { channel in
                    var sum = 0.0
                    for dy in -r ... r {
                        for dx in -r ... r {
                            let index = (min(height - 1, max(0, y + dy)) * width + min(width - 1, max(0, x + dx))) * 4 + channel
                            sum += Double(blur.kernel[dx + r]) * Double(blur.kernel[dy + r]) * Double(pixels[index])
                        }
                    }
                    return Float(sum)
                }
            }
            assertEqual(blur.apply(to: pixels, width: width, height: height), expected, "\(width)x\(height), sigma \(sigma)")
        }
    }

    func testInvalidInputIsRejected() throws {
        for sigma in [0, -1, .nan, .infinity, -.infinity, GaussianBlur.maximumSigma.nextUp] as [Double] {
            XCTAssertNil(GaussianBlur(sigma: sigma), "\(sigma)")
        }
        let blur = try XCTUnwrap(GaussianBlur(sigma: 1))
        let pixels = [Float](repeating: 0, count: 16)
        for (width, height) in [(0, 0), (0, 4), (4, 0), (-2, -2), (2, 3), (1, 2), (.max, 2), (.max / 2, 1), (.min, 1)] as [(Int, Int)] {
            XCTAssertNil(blur.apply(to: pixels, width: width, height: height), "\(width)x\(height)")
        }
        XCTAssertNil(blur.apply(to: [], width: 1, height: 1))
        XCTAssertNotNil(blur.apply(to: pixels, width: 2, height: 2))
    }
}
