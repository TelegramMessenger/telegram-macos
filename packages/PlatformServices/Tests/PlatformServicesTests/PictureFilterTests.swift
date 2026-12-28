import Foundation
@testable import PlatformServices
import XCTest

private extension PictureGaussian {
    func plainApply(pixel: (Int, Int) -> SIMD4<Float>) -> [SIMD4<Float>] {
        let radius = weights.count - 1
        var output = [SIMD4<Float>](repeating: .zero, count: width * height)
        var line = [SIMD4<Float>](repeating: .zero, count: max(width, height) + 2 * radius)
        func filter(length: Int, start: Int, stride: Int) {
            for i in 0..<radius {
                line[i] = line[radius]
                line[radius + length + i] = line[radius + length - 1]
            }
            for i in 0..<length {
                let center = i + radius
                var color = line[center] * weights[0]
                for k in 1...radius {
                    color += (line[center - k] + line[center + k]) * weights[k]
                }
                output[start + i * stride] = color
            }
        }
        if step > 1 { downsample(pixel: pixel, into: &output) }
        for y in 0..<height {
            for x in 0..<width { line[radius + x] = step == 1 ? pixel(x, y) : output[y * width + x] }
            filter(length: width, start: y * width, stride: 1)
        }
        for x in 0..<width {
            for y in 0..<height { line[radius + y] = output[y * width + x] }
            filter(length: height, start: x, stride: width)
        }
        return output
    }
}

private extension PictureColorCube {
    func plainLookup(_ pixel: SIMD4<Float>) -> SIMD4<Float> {
        func coordinate(_ channel: Float) -> (Int, Float) {
            let value = min(1, max(0, channel)) * Float(dimension - 1)
            let cell = min(dimension - 2, Int(value))
            return (cell, value - Float(cell))
        }
        let (r, x) = coordinate(pixel.x), (g, y) = coordinate(pixel.y), (b, z) = coordinate(pixel.z)
        func row(_ index: Int) -> SIMD4<Float> {
            colors[index] + (colors[index + 1] - colors[index]) * x
        }
        func plane(_ index: Int) -> SIMD4<Float> {
            let first = row(index)
            return first + (row(index + dimension) - first) * y
        }
        let index = (b * dimension + g) * dimension + r
        let first = plane(index)
        return first + (plane(index + dimension * dimension) - first) * z
    }
}

final class PictureFilterTests: XCTestCase {
    private struct RNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        mutating func unit() -> Float {
            Float(next() & 0xffff) / 65535
        }
    }

    private func same(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool {
        a.x.bitPattern == b.x.bitPattern && a.y.bitPattern == b.y.bitPattern &&
            a.z.bitPattern == b.z.bitPattern && a.w.bitPattern == b.w.bitPattern
    }

    private func pixels(width: Int, height: Int, seed: UInt64) -> [SIMD4<Float>] {
        var rng = RNG(state: seed | 1)
        return (0..<(width * height)).map { _ in
            SIMD4(rng.unit(), rng.unit(), rng.unit(), rng.unit())
        }
    }

    func testGaussianMatchesThePlainLoopBitForBit() throws {
        let sizes = [(1, 1), (1, 7), (7, 1), (3, 5), (64, 48), (131, 67)]
        let sigmas: [CGFloat] = [0.4, 1, 2.5, 8, 30, 83]
        for (width, height) in sizes {
            let source = pixels(width: width, height: height, seed: UInt64(width * 1000 + height) ^ 0x1234)
            let pixel: (Int, Int) -> SIMD4<Float> = { x, y in
                source[max(0, min(height - 1, y)) * width + max(0, min(width - 1, x))]
            }
            for sigma in sigmas {
                let blur = try XCTUnwrap(PictureGaussian(width: width, height: height, sigma: sigma, cost: 1) { _, _ in true })
                let expected = blur.plainApply(pixel: pixel)
                let result = blur.applyRows { y, line in for x in line.indices { line[x] = pixel(x, y) } }
                XCTAssertEqual(result.count, expected.count)
                for i in result.indices where !same(result[i], expected[i]) {
                    XCTFail("Gaussian mismatch \(width)x\(height) sigma \(sigma) at \(i): \(result[i]) != \(expected[i])")
                    break
                }
                XCTAssertEqual(blur.step > 1, sigma > 64)
            }
        }
    }

    private func cubeData(dimension: Int, seed: UInt64) -> Data {
        var rng = RNG(state: seed | 1)
        var data = Data(capacity: dimension * dimension * dimension * 16)
        for _ in 0..<(dimension * dimension * dimension) {
            let alpha = rng.unit()
            let color = SIMD4(rng.unit() * alpha, rng.unit() * alpha, rng.unit() * alpha, alpha)
            for value in [color.x, color.y, color.z, color.w] {
                let bits = value.bitPattern
                data.append(UInt8(truncatingIfNeeded: bits))
                data.append(UInt8(truncatingIfNeeded: bits >> 8))
                data.append(UInt8(truncatingIfNeeded: bits >> 16))
                data.append(UInt8(truncatingIfNeeded: bits >> 24))
            }
        }
        return data
    }

    func testColorCubeMatchesThePlainLoopBitForBit() throws {
        let dimensions = [2, 3, 16, 64]
        let special: [SIMD4<Float>] = [
            SIMD4(0, 0, 0, 1), SIMD4(1, 1, 1, 1), SIMD4(-0.5, 1.5, 0.5, 1),
            SIMD4(.nan, 0.25, 0.75, 1), SIMD4(0.25, .infinity, 0.5, 1),
            SIMD4(-.infinity, 0.5, .nan, 1), SIMD4(.infinity, -.infinity, 2, 1),
            SIMD4(0.5, 0.5, 0.5, 0.5),
        ]
        for dimension in dimensions {
            let data = cubeData(dimension: dimension, seed: UInt64(dimension) ^ 0x99)
            let cube = try XCTUnwrap(PictureColorCube(data, dimension: dimension))
            var rng = RNG(state: UInt64(dimension) ^ 0x777)
            var inputs = special
            for _ in 0..<500 {
                let x = Float(Int(rng.next() % 2001) - 500) / 1000
                let y = Float(Int(rng.next() % 2001) - 500) / 1000
                let z = Float(Int(rng.next() % 2001) - 500) / 1000
                inputs.append(SIMD4(x, y, z, rng.unit()))
            }
            for pixel in inputs {
                let expected = cube.plainLookup(pixel)
                let result = cube.lookup(pixel)
                XCTAssertTrue(same(result, expected), "Cube mismatch dimension \(dimension) pixel \(pixel): \(result) != \(expected)")
            }
        }
    }
}
