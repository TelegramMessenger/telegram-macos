import Foundation
@testable import PlatformServices
import XCTest

final class PortablePictureBlurTests: XCTestCase {
    private let pictures = Platform.headless().pictures
    private let red = PlatformColor(red: 1, green: 0, blue: 0)

    func testBlurKeepsExtentAndFlatColorAtEveryEdge() throws {
        let bounds = CGRect(x: 0, y: 0, width: 8, height: 4)
        let blurred = pictures.color(red).cropped(to: bounds).applying(.blur(sigma: 3))

        XCTAssertEqual(blurred.extent, bounds)
        let pixel: [UInt8] = [255, 0, 0, 255]
        XCTAssertEqual(try render(blurred, in: bounds), Array(repeating: pixel, count: 32).flatMap { $0 })
    }

    func testBlurMatchesDirectGaussianOnTranslatedBitmap() throws {
        let bytes: [UInt8] = [
            255, 0, 12, 255, 2, 30, 190, 255, 0, 0, 0, 0,
            4, 90, 37, 128, 9, 36, 12, 48, 150, 180, 51, 255,
        ]
        let source = try picture(bytes, width: 3, height: 2)
            .transformed(by: AffineTransform(translationByX: -4, byY: 7))
        let bounds = CGRect(x: -4, y: 7, width: 3, height: 2)
        let sigma = 0.85
        let blurred = source.applying(.blur(sigma: CGFloat(sigma)))

        XCTAssertEqual(blurred.extent, bounds)
        let actual = try render(blurred, in: bounds)
        for index in bytes.indices {
            let expected = gaussian(index, bytes: bytes, width: 3, height: 2, sigma: sigma)
            XCTAssertEqual(Double(actual[index]), expected.rounded(), accuracy: 1, "Байт RGBA \(index)")
        }
    }

    func testColorManagedBlurAveragesPremultipliedLinearLight() throws {
        let bytes: [UInt8] = [0, 0, 0, 255, 128, 128, 128, 128]
        let source = try picture(bytes, width: 2, height: 1)
        let blurred = source.applying(.blur(sigma: 1))
        let actual = try render(blurred, in: source.extent, managesColor: true)
        for offset in [0, 4] {
            let alpha = gaussian(offset + 3, bytes: bytes, width: 2, height: 1, sigma: 1)
            let linearPremultiplied = gaussian(offset, bytes: bytes, width: 2, height: 1, sigma: 1)
            let encoded = 1.055 * pow(linearPremultiplied / alpha, 1.0 / 2.4) - 0.055
            for channel in 0..<3 {
                XCTAssertEqual(Double(actual[offset + channel]), (encoded * alpha).rounded(), accuracy: 1)
            }
            XCTAssertEqual(Double(actual[offset + 3]), alpha.rounded(), accuracy: 1)
        }
    }

    func testBlurPreservesInteriorAfterHalfPixelTranslationAndBack() throws {
        let pair: [UInt8] = [0, 0, 0, 255, 255, 255, 255, 255]
        let bytes = Array(repeating: pair, count: 4).flatMap { $0 }
        let source = try picture(bytes, width: 8, height: 1)
        let interior = CGRect(x: 2, y: 0, width: 4, height: 1)
        let blurred = source.applying(.blur(sigma: 0.1))
        let translated = source.transformed(by: AffineTransform(translationByX: 0.5, byY: 0))
            .applying(.blur(sigma: 0.1))
            .transformed(by: AffineTransform(translationByX: -0.5, byY: 0))

        let expected = try render(blurred, in: interior)
        XCTAssertEqual(expected, pair + pair)
        XCTAssertEqual(try render(translated, in: interior), expected)
    }

    func testStoryLinearFocusBlursBothSidesAndFeathersTheTransition() throws {
        let width = 54, height = 9
        let grays: [UInt8] = [0, 255, 0, 240, 32, 215, 30, 190, 65]
        let bytes: [UInt8] = grays.flatMap { gray in
            Array(repeating: [gray, gray, gray, UInt8.max], count: width).flatMap { $0 }
        }
        let source = try picture(bytes, width: width, height: height)
        let bounds = source.extent
        let colors = (PlatformColor(red: 0, green: 0, blue: 0), PlatformColor(red: 1, green: 1, blue: 1))
        let sides = [CGFloat(-1), 1].map { sign -> PlatformPicture in
            let from = CGPoint(x: bounds.midX, y: bounds.midY + sign * 0.5)
            let to = CGPoint(x: bounds.midX, y: bounds.midY + sign * 3.5)
            return pictures.linearGradient(colors, from: from, to: to)
        }
        let mask = sides[0].applying(.maximum(sides[1])).cropped(to: bounds).applying(.polynomial(0, 0, 3, -2))
        let sigma = 20 * bounds.width / 1080
        let result = source.applying(.blur(sigma: sigma)).applying(.masked(mask, over: source)).cropped(to: bounds)

        XCTAssertEqual(result.extent, bounds)
        let actual = try render(result, in: bounds)
        for row in 0..<height {
            let offset = row * width * 4
            let fraction = min(1, max(0, (Double(abs(row - height / 2)) - 0.5) / 3))
            let feather = fraction * fraction * (3 - 2 * fraction)
            let sharp = Double(grays[row])
            let soft = gaussian(offset, bytes: bytes, width: width, height: height, sigma: Double(sigma))
            let expected = (sharp + (soft - sharp) * feather).rounded()
            for channel in 0..<3 {
                XCTAssertEqual(Double(actual[offset + channel]), expected, accuracy: 1, "Строка \(row)")
            }
            XCTAssertEqual(actual[offset + 3], 255)
        }
    }

    func testZeroSigmaKeepsOriginalPixels() throws {
        let bytes: [UInt8] = [193, 91, 2, 200, 21, 65, 34, 128]
        let source = try picture(bytes, width: 2, height: 1)
        let result = source.applying(.blur(sigma: 0))

        XCTAssertEqual(result.extent, source.extent)
        XCTAssertEqual(try render(result, in: source.extent), bytes)
    }

    func testStoryBlurFitsTheFilterBudgetBeforeCroppingLargePhotos() throws {
        for (width, height) in [(4096, 4096), (3000, 4000), (1440, 2560), (1025, 4096)] {
            for intensity in [4, 17, 30] {
                let sigma = CGFloat(intensity * width) / 1080
                let kernel = try XCTUnwrap(PictureGaussian(width: width, height: height, sigma: sigma, cost: 1) { bytes, samples in
                    bytes <= 64 * 1024 * 1024 && samples <= 512 * 1024 * 1024
                })
                XCTAssertGreaterThanOrEqual((kernel.width - 2 * kernel.border) * kernel.step, width)
                XCTAssertGreaterThanOrEqual((kernel.height - 2 * kernel.border) * kernel.step, height)
            }
        }
    }

    func testReducedBlurDoesNotAliasFineStripesInEitherDirection() throws {
        let length = 61, sigma = 3.8
        let ramp = (0..<length).map { UInt8(($0 * 113) % 256) }
        let bytes = ramp.flatMap { [$0, $0, $0, UInt8.max] }
        let kernel = try XCTUnwrap(PictureGaussian(width: length, height: length, sigma: sigma, cost: 1) { bytes, _ in
            bytes <= 32 * 1024
        })
        XCTAssertEqual(kernel.step, 2)
        func stripe(_ i: Int) -> Float { Float(ramp[min(length - 1, max(0, i))]) }
        let grid = kernel.apply { x, y in SIMD4(stripe(x), stripe(y), 0, 255) }
        for i in ramp.indices {
            let center = i / 2 + kernel.border
            let neighbor = center + (i.isMultiple(of: 2) ? -1 : 1)
            let x = grid[center].x * 0.75 + grid[neighbor].x * 0.25
            let y = grid[center * kernel.width].y * 0.75 + grid[neighbor * kernel.width].y * 0.25
            let expected = gaussian(i * 4, bytes: bytes, width: length, height: 1, sigma: sigma)
            XCTAssertEqual(Double(x), expected, accuracy: 2, "Столбец \(i)")
            XCTAssertEqual(Double(y), expected, accuracy: 2, "Строка \(i)")
        }
    }

    func testWideBlurKeepsClampedBordersAndMatchesTheFullResolutionProfile() throws {
        let width = 391
        let samples = (0..<width).map { x -> UInt8 in
            x == 0 || (87..<194).contains(x) || x == width - 1 ? 255 : 0
        }
        let bytes = samples.flatMap { [$0, $0, $0, UInt8.max] }
        let source = try picture(bytes, width: width, height: 1)
        let sigma = 83.0
        let blurred = source.applying(.blur(sigma: CGFloat(sigma)))
        let actual = try render(blurred, in: source.extent)
        let radius = Int(ceil(3 * sigma))
        let weights = (-radius...radius).map { exp(-0.5 * pow(Double($0) / sigma, 2)) }
        let total = weights.reduce(0, +)
        for x in stride(from: 0, to: width, by: 13) {
            var value = 0.0
            for dx in -radius...radius {
                let at = min(width - 1, max(0, x + dx))
                value += weights[dx + radius] * Double(samples[at])
            }
            XCTAssertEqual(Double(actual[4 * x]), (value / total).rounded(), accuracy: 1)
            XCTAssertEqual(actual[4 * x + 3], 255)
        }
    }

    func testBlurRejectsInvalidSigmaAndUnboundedExtent() {
        let renderer = pictures.renderer(managesColor: false)
        let bounds = CGRect(x: 0, y: 0, width: 2, height: 3)
        let solid = pictures.color(red)
        let source = solid.cropped(to: bounds)
        let invalidSigmas: [CGFloat] = [-1, .nan, .infinity, .greatestFiniteMagnitude]
        for sigma in invalidSigmas {
            XCTAssertNil(renderer.image(source.applying(.blur(sigma: sigma)), in: bounds))
        }
        XCTAssertNil(renderer.image(solid.applying(.blur(sigma: 1)), in: bounds))
    }

    func testBlurHandlesNarrowAndUnalignedWidthsInLinearAndSRGB() throws {
        for width in [1, 3, 7, 11, 19] {
            let height = 5
            let bytes = (0..<(width * height * 4)).map { idx -> UInt8 in
                idx % 4 == 3 ? 255 : UInt8((idx * 37 + 11) & 255)
            }
            let source = try picture(bytes, width: width, height: height)
            let blurred = source.applying(.blur(sigma: 1.25))
            let actual = try render(blurred, in: source.extent, managesColor: false)
            for idx in stride(from: 0, to: bytes.count, by: 4) {
                let expected = gaussian(idx, bytes: bytes, width: width, height: height, sigma: 1.25)
                XCTAssertEqual(Double(actual[idx]), expected.rounded(), accuracy: 1)
                XCTAssertEqual(actual[idx + 3], 255)
            }
            let linearActual = try render(blurred, in: source.extent, managesColor: true)
            XCTAssertEqual(linearActual.count, bytes.count)
            for idx in stride(from: 3, to: linearActual.count, by: 4) {
                XCTAssertEqual(linearActual[idx], 255)
            }
        }
    }

    private func picture(_ bytes: [UInt8], width: Int, height: Int) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes))
        return pictures.picture(try XCTUnwrap(PlatformImage(width: width, height: height, pixels: pixels)))
    }

    private func render(_ picture: PlatformPicture, in bounds: CGRect, managesColor: Bool = false) throws -> [UInt8] {
        let image = try XCTUnwrap(pictures.renderer(managesColor: managesColor).image(picture, in: bounds))
        XCTAssertEqual([image.width, image.height], [Int(bounds.width), Int(bounds.height)])
        let bytes = try XCTUnwrap(image.pixels).premultipliedRGBA
        return try XCTUnwrap(bytes.count == Int(bounds.width) * Int(bounds.height) * 4 ? Array(bytes) : nil)
    }

    private func gaussian(_ index: Int, bytes: [UInt8], width: Int, height: Int, sigma: Double) -> Double {
        let column = index / 4 % width, row = index / 4 / width, channel = index % 4
        let radius = Int(ceil(3 * sigma))
        var weighted = 0.0, total = 0.0
        for dy in -radius...radius {
            let y = min(height - 1, max(0, row + dy))
            for dx in -radius...radius {
                let x = min(width - 1, max(0, column + dx))
                let weight = exp(-Double(dx * dx + dy * dy) / (2 * sigma * sigma))
                weighted += Double(bytes[(y * width + x) * 4 + channel]) * weight
                total += weight
            }
        }
        return weighted / total
    }
}
