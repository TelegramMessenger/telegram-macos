import Foundation
import PlatformServices
import XCTest

final class PortablePictureColorTests: XCTestCase {
    private let pictures = Platform.headless().pictures

    private func picture(_ bytes: [UInt8], colorSpace: PlatformColorSpace = .sRGB) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: colorSpace)
        let image = try XCTUnwrap(PlatformImage(width: bytes.count / 4, height: 1, pixels: pixels))
        return pictures.picture(image)
    }

    private func render(_ picture: PlatformPicture, linear: Bool = false) throws -> Data {
        let image = try XCTUnwrap(pictures.renderer(managesColor: linear).image(picture, in: picture.extent))
        return try XCTUnwrap(image.pixels).premultipliedRGBA
    }

    private func cube(
        dimension: Int = 2,
        _ rgba: (Float, Float, Float) -> [Float]
    ) -> Data {
        let scale = Float(dimension - 1)
        var bytes = Data()
        for blue in 0..<dimension {
            for green in 0..<dimension {
                for red in 0..<dimension {
                    for channel in rgba(Float(red) / scale, Float(green) / scale, Float(blue) / scale) {
                        let bits = channel.bitPattern
                        for shift in stride(from: 0, to: 32, by: 8) {
                            bytes.append(UInt8(truncatingIfNeeded: bits >> shift))
                        }
                    }
                }
            }
        }
        return bytes
    }

    func testStoryFadeInLinearRendererPreservesAlpha() throws {
        let source = try picture([0, 32, 96, 128, 0, 0, 0, 0])
        let fade: CGFloat = 0.9
        let result = source.applying(.encodeSRGB)
            .applying(.polynomial(0.2878 * fade, 1 - 1.1603 * fade, 1.708 * fade, -0.9772 * fade))
            .applying(.decodeSRGB)

        XCTAssertEqual(try render(result, linear: true), Data([33, 42, 92, 128, 0, 0, 0, 0]))
    }

    private func finish(_ source: PlatformPicture, vignette: Double, grain: Double) throws -> Data {
        let result = source.applying(.encodeSRGB)
            .applying(.vignetteAndGrain(vignette: vignette, grain: grain))
            .applying(.decodeSRGB)
        XCTAssertEqual(result.extent, source.extent)
        return try render(result, linear: true)
    }

    func testVignetteShadesStraightColorAroundTheCenterOfTheExtent() throws {
        let color = PlatformColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.5)
        let source = pictures.color(color).cropped(to: CGRect(x: -4, y: 7, width: 7, height: 5))
        let dark = try finish(source, vignette: 1, grain: 0)
        let light = try finish(source, vignette: -1, grain: 0)

        XCTAssertEqual(dark.prefix(4), Data([9, 30, 61, 128]))
        XCTAssertEqual(light.prefix(4), Data([66, 98, 119, 128]))
        XCTAssertEqual(dark.dropFirst(2 * 7 * 4).prefix(4), Data([21, 51, 85, 128]))
        for result in [dark, light] {
            XCTAssertEqual(result.dropFirst((2 * 7 + 3) * 4).prefix(4), Data([32, 64, 96, 128]))
            XCTAssertEqual(result.suffix(4), result.prefix(4))
        }
    }

    func testGrainFollowsTheVignetteAndMovesWithThePicture() throws {
        let black = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 17, height: 13))
        let light = try finish(black, vignette: -1, grain: 0)
        let grain = try finish(black, vignette: -1, grain: 1)
        let moved = black.transformed(by: AffineTransform(translationByX: 9, byY: -6))

        XCTAssertEqual(try finish(black, vignette: 0, grain: 1), try render(black))
        XCTAssertEqual(try finish(black, vignette: -1, grain: 1), grain)
        XCTAssertEqual(try finish(moved, vignette: -1, grain: 1), grain)
        let pixels = stride(from: 0, to: grain.count, by: 4)
        XCTAssertTrue(pixels.contains { grain[$0] < light[$0] })
        XCTAssertTrue(pixels.contains { grain[$0] > light[$0] })
        XCTAssertTrue(pixels.allSatisfy { grain[$0] == grain[$0 + 1] && grain[$0] == grain[$0 + 2] && grain[$0 + 3] == 128 })
    }

    func testCubeInterpolatesProductsOfDifferentAxes() throws {
        let source = try picture([64, 128, 192, 255])
        let table = cube { red, green, blue in [red * green, green * blue, blue * red, 1] }

        XCTAssertEqual(try render(source.applying(.colorCube(table, dimension: 2))), Data([32, 96, 48, 255]))
    }

    func testCubeInterpolatesPremultipliedValuesBeforeAlphaMask() throws {
        let source = try picture([64, 0, 0, 128])
        let table = cube { red, _, _ in [0.75 * red, 0, 0.25 * (1 - red), 0.25 + 0.5 * red] }
        let mask = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0.5)).cropped(to: source.extent)
        let clear = try picture([0, 0, 0, 0])
        let result = source.applying(.colorCube(table, dimension: 2)).applying(.masked(mask, over: clear, byAlpha: true))

        XCTAssertEqual(try render(result), Data([24, 0, 8, 32]))
    }

    func testIdentityCubeAndNeutralColorControlsKeepPixelBytes() throws {
        let bytes: [UInt8] = [41, 90, 197, 255, 74, 3, 119, 147, 0, 0, 0, 0]
        let source = try picture(bytes)
        let table = cube(dimension: 3) { red, green, blue in [red, green, blue, 1] }

        XCTAssertEqual(try render(source.applying(.colorCube(table, dimension: 3))), Data(bytes))
        XCTAssertEqual(try render(source.applying(.colorControls(brightness: 0, contrast: 1, saturation: 1))), Data(bytes))
        XCTAssertEqual(try finish(source, vignette: 0, grain: 0), Data(bytes))
    }

    func testBrightnessMovesStraightChannelsAndClampsToAlpha() throws {
        let source = try picture([40, 80, 140, 160])
        let result = source.applying(.colorControls(brightness: 0.2, contrast: 1, saturation: 1))

        XCTAssertEqual(try render(result), Data([72, 112, 160, 160]))
    }

    func testNeutralColorControlsKeepWideGamutUntilAfterBlur() throws {
        let source = try picture([0, 0, 0, 255, 255, 0, 0, 255], colorSpace: .displayP3)
        let blurred = source.applying(.blur(sigma: 1))
        let adjusted = source.applying(.colorControls(brightness: 0, contrast: 1, saturation: 1))
            .applying(.blur(sigma: 1))

        let expected = try render(blurred, linear: true)
        XCTAssertEqual(expected, Data([163, 0, 0, 255, 238, 0, 0, 255]))
        XCTAssertEqual(try render(adjusted, linear: true), expected)
        for contrast in [1 + 1.0 / 67_108_864, 1.00001] {
            let near = source.applying(.colorControls(brightness: 0, contrast: contrast, saturation: 1))
                .applying(.blur(sigma: 1))
            XCTAssertEqual(try render(near, linear: true), expected)
        }
    }

    func testIncompleteAndNonfiniteColorEffectsAreRejected() throws {
        let source = try picture([0, 0, 0, 255])
        let finite = cube { red, green, blue in [red, green, blue, 1] }
        let nonfinite = cube { red, green, blue in [red + green + blue == 3 ? .nan : red, green, blue, 1] }
        let renderer = pictures.renderer(managesColor: false)

        XCTAssertNil(renderer.image(source.applying(.colorCube(Data(finite.dropLast()), dimension: 2)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.colorCube(nonfinite, dimension: 2)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.polynomial(0, .infinity, 0, 0)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.colorControls(brightness: 0, contrast: 1, saturation: .nan)), in: source.extent))
    }
}
