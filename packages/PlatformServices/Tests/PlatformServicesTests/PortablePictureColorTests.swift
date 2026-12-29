import Foundation
import PlatformServices
import XCTest

final class PortablePictureColorTests: XCTestCase {
    private let pictures = Platform.headless().pictures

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
        let source = try pictures.testPicture([0, 32, 96, 128, 0, 0, 0, 0])
        let fade: CGFloat = 0.9
        let result = source.applying(.encodeSRGB)
            .applying(.polynomial(0.2878 * fade, 1 - 1.1603 * fade, 1.708 * fade, -0.9772 * fade))
            .applying(.decodeSRGB)

        XCTAssertEqual(try pictures.renderedData(result, linear: true), Data([33, 42, 92, 128, 0, 0, 0, 0]))
    }

    private func finish(_ source: PlatformPicture, vignette: Double, grain: Double) throws -> Data {
        let result = source.applying(.encodeSRGB)
            .applying(.vignetteAndGrain(vignette: vignette, grain: grain))
            .applying(.decodeSRGB)
        XCTAssertEqual(result.extent, source.extent)
        return try pictures.renderedData(result, linear: true)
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

        XCTAssertEqual(try finish(black, vignette: 0, grain: 1), try pictures.renderedData(black))
        XCTAssertEqual(try finish(black, vignette: -1, grain: 1), grain)
        XCTAssertEqual(try finish(moved, vignette: -1, grain: 1), grain)
        let pixels = stride(from: 0, to: grain.count, by: 4)
        XCTAssertTrue(pixels.contains { grain[$0] < light[$0] })
        XCTAssertTrue(pixels.contains { grain[$0] > light[$0] })
        XCTAssertTrue(pixels.allSatisfy { grain[$0] == grain[$0 + 1] && grain[$0] == grain[$0 + 2] && grain[$0 + 3] == 128 })
    }

    func testCubeInterpolatesProductsOfDifferentAxes() throws {
        let source = try pictures.testPicture([64, 128, 192, 255])
        let table = cube { red, green, blue in [red * green, green * blue, blue * red, 1] }

        XCTAssertEqual(try pictures.renderedData(source.applying(.colorCube(table, dimension: 2))), Data([32, 96, 48, 255]))
    }

    func testCubeInterpolatesPremultipliedValuesBeforeAlphaMask() throws {
        let source = try pictures.testPicture([64, 0, 0, 128])
        let table = cube { red, _, _ in [0.75 * red, 0, 0.25 * (1 - red), 0.25 + 0.5 * red] }
        let mask = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0.5)).cropped(to: source.extent)
        let clear = try pictures.testPicture([0, 0, 0, 0])
        let result = source.applying(.colorCube(table, dimension: 2)).applying(.masked(mask, over: clear, byAlpha: true))

        XCTAssertEqual(try pictures.renderedData(result), Data([24, 0, 8, 32]))
    }

    func testIdentityCubeAndNeutralColorControlsKeepPixelBytes() throws {
        let bytes: [UInt8] = [41, 90, 197, 255, 74, 3, 119, 147, 0, 0, 0, 0]
        let source = try pictures.testPicture(bytes)
        let table = cube(dimension: 3) { red, green, blue in [red, green, blue, 1] }

        XCTAssertEqual(try pictures.renderedData(source.applying(.colorCube(table, dimension: 3))), Data(bytes))
        XCTAssertEqual(try pictures.renderedData(source.applying(.colorControls(brightness: 0, contrast: 1, saturation: 1))), Data(bytes))
        XCTAssertEqual(try finish(source, vignette: 0, grain: 0), Data(bytes))
    }

    func testBrightnessMovesStraightChannelsAndClampsToAlpha() throws {
        let source = try pictures.testPicture([40, 80, 140, 160])
        let result = source.applying(.colorControls(brightness: 0.2, contrast: 1, saturation: 1))

        XCTAssertEqual(try pictures.renderedData(result), Data([72, 112, 160, 160]))
    }

    func testNeutralColorControlsKeepWideGamutUntilAfterBlur() throws {
        let source = try pictures.testPicture([0, 0, 0, 255, 255, 0, 0, 255], colorSpace: .displayP3)
        let blurred = source.applying(.blur(sigma: 1))
        let adjusted = source.applying(.colorControls(brightness: 0, contrast: 1, saturation: 1))
            .applying(.blur(sigma: 1))

        let expected = try pictures.renderedData(blurred, linear: true)
        XCTAssertEqual(expected, Data([163, 0, 0, 255, 238, 0, 0, 255]))
        XCTAssertEqual(try pictures.renderedData(adjusted, linear: true), expected)
        for contrast in [1 + 1.0 / 67_108_864, 1.00001] {
            let near = source.applying(.colorControls(brightness: 0, contrast: contrast, saturation: 1))
                .applying(.blur(sigma: 1))
            XCTAssertEqual(try pictures.renderedData(near, linear: true), expected)
        }
    }

    private func check(_ bytes: [UInt8], _ effects: [PlatformPictureEffect], _ expected: [UInt8], tolerance: Int, linear: Bool = false, line: UInt = #line) throws {
        let result = effects.reduce(try pictures.testPicture(bytes)) { $0.applying($1) }
        let output = try pictures.renderedData(result, linear: linear)
        XCTAssertEqual(output.count, expected.count, line: line)
        for (index, byte) in output.enumerated() {
            let alpha = index | 3
            XCTAssertLessThanOrEqual(byte, bytes[alpha], line: line)
            if index == alpha { XCTAssertEqual(byte, bytes[index], line: line) }
            if index < expected.count {
                XCTAssertLessThanOrEqual(abs(Int(byte) - Int(expected[index])), tolerance, "byte \(index) is \(byte), expected \(expected[index])", line: line)
            }
        }
    }

    func testTemperatureMovesTheWhitePointAndKeepsAlpha() throws {
        let pixels: [UInt8] = [112, 112, 112, 255, 80, 56, 20, 128, 0, 0, 0, 0]
        try check(pixels, [.temperature(neutral: 6500, target: 4200)], [147, 107, 63, 255, 99, 53, 10, 128, 0, 0, 0, 0], tolerance: 2)
        try check(pixels, [.temperature(neutral: 6500, target: 8800)], [98, 112, 143, 255, 72, 57, 27, 128, 0, 0, 0, 0], tolerance: 2)
        try check(pixels, [.temperature(neutral: 4200, target: 4200)], pixels, tolerance: 0)
    }

    func testHighlightsAndShadowsOnStraightColors() throws {
        let pixels: [UInt8] = [24, 18, 9, 255, 203, 161, 95, 255, 80, 56, 20, 128]
        try check(pixels, [.highlightShadow(highlights: 0.7, shadows: 0.4)], [43, 33, 18, 255, 197, 148, 77, 255, 79, 53, 16, 128], tolerance: 4)
        try check(pixels, [.highlightShadow(highlights: 0.5, shadows: -0.5)], [19, 13, 4, 255, 185, 134, 63, 255, 71, 45, 11, 128], tolerance: 3)
        try check(pixels, [.highlightShadow(highlights: 1, shadows: 0)], pixels, tolerance: 0)
    }

    func testMasterCurveUsesPerceptualKnotsAndPreservesTransparentBlack() throws {
        let pixels: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 255, 42, 79, 135, 255, 61, 111, 88, 192]
        let effect = PlatformPictureEffect.toneCurve([0.06, 0.17, 0.62, 0.92, 1])
        try check(pixels, [effect], [0, 0, 0, 0, 1, 1, 1, 255, 57, 139, 213, 255, 107, 167, 147, 192], tolerance: 1)
        try check(pixels, [effect], [0, 0, 0, 0, 15, 15, 15, 255, 24, 66, 171, 255, 52, 143, 104, 192], tolerance: 1, linear: true)
        try check(pixels, [.toneCurve([0, 0.25, 0.5, 0.75, 1])], pixels, tolerance: 0, linear: true)
    }

    func testStrongShadowLiftKeepsSaturatedColorsAndAlpha() throws {
        let pixels: [UInt8] = [127, 127, 15, 255, 15, 47, 111, 255, 31, 0, 63, 255, 50, 44, 11, 117]
        try check(pixels, [.highlightShadow(highlights: 0, shadows: 1)],
                  [186, 186, 63, 255, 45, 95, 170, 255, 70, 0, 116, 255, 80, 73, 35, 117], tolerance: 6, linear: true)
        try check(pixels, [.toneCurve([0.04, 0.16])],
                  [127, 127, 14, 255, 14, 27, 105, 255, 19, 10, 40, 255, 47, 38, 7, 117], tolerance: 1, linear: true)
    }

    func testStoryAdjustmentsPreserveTheMatchingDisplayP3Space() throws {
        let bytes: [UInt8] = [148, 91, 41, 255, 66, 48, 121, 182, 51, 126, 75, 255, 0, 0, 0, 0, 210, 219, 166, 255]
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: bytes.count / 4, height: 1, pixels: pixels))
        let renderer = pictures.renderer(matching: image, blendsInLinearLight: true)
        let result = pictures.picture(image)
            .applying(.temperature(neutral: 6500, target: 5200))
            .applying(.highlightShadow(highlights: 0.7, shadows: 0.4))
            .applying(.toneCurve([0.06, 0.17, 0.62, 0.92, 1]))
        let output = try XCTUnwrap(renderer.image(result, in: result.extent)?.pixels)
        XCTAssertEqual(output.colorSpace, .displayP3)
        let expected = [206, 99, 43, 255, 83, 41, 150, 182, 86, 185, 73, 255, 0, 0, 0, 0, 247, 246, 168, 255]
        XCTAssertEqual(output.premultipliedRGBA.count, expected.count)
        for (index, byte) in output.premultipliedRGBA.enumerated() where index < expected.count {
            XCTAssertLessThanOrEqual(abs(Int(byte) - expected[index]), index % 4 == 3 ? 0 : 4, "byte \(index) is \(byte)")
        }
    }

    func testShadowsKeepSaturatedDisplayP3Colors() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([0, 240, 0, 255, 48, 224, 255, 255]), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels))
        let renderer = pictures.renderer(matching: image, blendsInLinearLight: true)
        let adjusted = pictures.picture(image).applying(.highlightShadow(highlights: 0.7, shadows: 0.4))
        let result = try XCTUnwrap(renderer.image(adjusted, in: adjusted.extent)?.pixels)
        XCTAssertEqual(result.colorSpace, .displayP3)
        let expected = [0, 238, 0, 255, 37, 216, 255, 255]
        XCTAssertEqual(result.premultipliedRGBA.count, expected.count)
        for (index, byte) in result.premultipliedRGBA.enumerated() where index < expected.count {
            XCTAssertLessThanOrEqual(abs(Int(byte) - expected[index]), index % 4 == 3 ? 0 : 1, "byte \(index) is \(byte)")
        }
    }

    func testStoryAdjustmentsInRenderOrder() throws {
        let pixels: [UInt8] = [0, 0, 0, 0, 112, 112, 112, 255, 80, 56, 20, 128, 61, 111, 88, 192]
        let effects: [PlatformPictureEffect] = [
            .temperature(neutral: 6500, target: 5200),
            .highlightShadow(highlights: 0.7, shadows: 0.4),
            .toneCurve([0.06, 0.17, 0.62, 0.92, 1])
        ]
        try check(pixels, effects, [0, 0, 0, 0, 184, 171, 148, 255, 112, 70, 10, 128, 85, 157, 102, 192], tolerance: 5, linear: true)
    }

    func testIncompleteAndNonfiniteColorEffectsAreRejected() throws {
        let source = try pictures.testPicture([0, 0, 0, 255])
        let finite = cube { red, green, blue in [red, green, blue, 1] }
        let nonfinite = cube { red, green, blue in [red + green + blue == 3 ? .nan : red, green, blue, 1] }
        let renderer = pictures.renderer(managesColor: false)

        XCTAssertNil(renderer.image(source.applying(.colorCube(Data(finite.dropLast()), dimension: 2)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.colorCube(nonfinite, dimension: 2)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.polynomial(0, .infinity, 0, 0)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.temperature(neutral: .nan, target: 4200)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.highlightShadow(highlights: 1, shadows: .infinity)), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.toneCurve([0, .nan, 0.5, 0.75, 1])), in: source.extent))
        XCTAssertNil(renderer.image(source.applying(.colorControls(brightness: 0, contrast: 1, saturation: .nan)), in: source.extent))
    }
}

extension PlatformPictures {
    func testPicture(_ bytes: [UInt8], colorSpace: PlatformColorSpace = .sRGB) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: colorSpace)
        return picture(try XCTUnwrap(PlatformImage(width: bytes.count / 4, height: 1, pixels: pixels)))
    }

    func renderedData(_ picture: PlatformPicture, linear: Bool = false) throws -> Data {
        try XCTUnwrap(renderer(managesColor: linear).image(picture, in: picture.extent)?.pixels).premultipliedRGBA
    }
}
