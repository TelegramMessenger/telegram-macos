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

    private func alpha(_ frame: ChatNeuralFrame, width: Int, height: Int, scale: Int = 1) throws -> [[UInt8]] {
        let output = NeuralRaster().render(frame, components: white, srgb: white, size: CGSize(width: width, height: height), scale: CGFloat(scale), mask: nil)
        let pixels = try XCTUnwrap(output.pixels)
        return (0 ..< pixels.height).map { y in (0 ..< pixels.width).map { x in pixels.bytes[(y * pixels.width + x) * 4 + 3] } }
    }

    func testARingHasTheSameLightInRowsOfEveryLength() throws {
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(30, 30, 0, 0)
        frame.rings = [SIMD4(30, 30, 10, 0.8)]
        frame.ringInfo = [SIMD4(0.37, 0, 0, 0)]
        let whole = try alpha(frame, width: 96, height: 60)
        XCTAssertGreaterThan(whole[30][20 ..< 44].max() ?? 0, 40)
        for width in 33 ... 40 {
            for height in 33 ... 36 {
                let cut = try alpha(frame, width: width, height: height)
                for y in 0 ..< height { XCTAssertEqual(cut[y], Array(whole[y][..<width]), "\(width) \(height) \(y)") }
            }
        }
    }

    func testARingFollowsItsFormulaAlsoInItsCenter() throws {
        let seed: Float = 0.37, radius: Float = 5, strength: Float = 0.8
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(12.5, 12.5, 0, 0)
        frame.rings = [SIMD4(12.5, 12.5, radius, strength)]
        frame.ringInfo = [SIMD4(seed, 0, 0, 0)]
        let seen = try alpha(frame, width: 25, height: 25)
        for y in 5 ..< 20 {
            for x in 5 ..< 20 {
                let dx = Float(x) - 12, dy = Float(y) - 12
                let length = (dx * dx + dy * dy).squareRoot(), angle = atan2(dy, dx), width: Float = 0.7
                let wobble = 0.08 * sin(angle * 5 + seed * 6.3) + 0.05 * sin(angle * 9 - seed * 11 + radius * 0.4)
                let distance = length - radius * (1 + wobble)
                let arcs = NeuralMosaic.smoothstep(-0.3, 0.9, sin(angle * 3 + seed * 13) * 0.6 + sin(angle * 7 - seed * 5) * 0.4)
                let wide = exp(-distance * distance / (width * width * 14))
                let light = strength * (0.25 + 0.75 * arcs) * (pow(wide, 14) * 0.7 + 0.35 * wide)
                XCTAssertEqual(Float(seen[y][x]), (1 - exp(-light * 1.05)) * 255, accuracy: 0.6, "\(x) \(y)")
            }
        }
    }

    func testAGlintFollowsItsFormula() throws {
        let radius: Float = 3, strength: Float = 0.5, turn: Float = 0.3
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(20.5, 20.5, 0, 0)
        frame.glints = [SIMD4(20.5, 20.5, radius, strength)]
        frame.glintInfo = [SIMD4(turn, 0.4, 0, 0)]
        let seen = try alpha(frame, width: 41, height: 41)
        for y in 6 ..< 35 {
            for x in 6 ..< 35 {
                let dx = Float(x) - 20, dy = Float(y) - 20
                let square = dx * dx + dy * dy
                let rays = pow(0.5 + 0.5 * cos((atan2(dy, dx) + turn) * 6), 5)
                let outline = radius * (0.4 + rays * 0.9)
                let star = 1 - NeuralMosaic.smoothstep(outline - 0.5, outline + 0.5, square.squareRoot())
                let light = strength * (star * 1.5 + exp(-square / (radius * radius * 0.32)) * 1.8 + exp(-square / (radius * radius * 7)) * 0.45)
                XCTAssertEqual(Float(seen[y][x]), (1 - exp(-light * 1.05)) * 255, accuracy: 0.6, "\(x) \(y)")
            }
        }
    }

    func testAMarkOutsideTheDiskChangesNothing() throws {
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(12, 12, 4, 0.3)
        frame.disk = SIMD4(12, 12, 5, 1)
        frame.mark = SIMD4(1, 0, 1, 0)
        frame.flare = SIMD4(0.1, 0, 0.5, 2)
        let size = CGSize(width: 24, height: 24)
        let mask = try XCTUnwrap(ChatNeuralMask(width: 24, height: 24, bytes: [UInt8](repeating: 255, count: 576)))
        let raster = NeuralRaster()
        let plain = try XCTUnwrap(raster.render(frame, components: white, srgb: color, size: size, scale: 1, mask: nil).pixels).bytes
        let marked = try XCTUnwrap(raster.render(frame, components: white, srgb: color, size: size, scale: 1, mask: mask).pixels).bytes
        for y in 0 ..< 24 {
            for x in 0 ..< 24 {
                let distance = ((Float(x) - 11.5) * (Float(x) - 11.5) + (Float(y) - 11.5) * (Float(y) - 11.5)).squareRoot()
                let place = (y * 24 + x) * 4 + 3
                if distance > 5.6 { XCTAssertEqual(plain[place], marked[place], "\(x) \(y)") }
                if distance < 4.4 { XCTAssertLessThan(marked[place], plain[place], "\(x) \(y)") }
            }
        }
    }

    private func checkFixedPicture(morphing: Bool, _ expected: String) throws {
        var frame = ChatNeuralFrame()
        frame.core = SIMD4(6, 5, 3, 0.2)
        frame.particles = [SIMD4(2.3, 2.1, 0.6, 0.9), SIMD4(9.6, 0.4, 0.9, 0.5), SIMD4(12.4, 8.8, 0.4, 1.2)]
        frame.segments = [SIMD4(1, 8, 6, 6), SIMD4(8, 1, 13, 4)]
        frame.segmentInfo = [SIMD4(0.7, 0.2, 0.8, 0.3), SIMD4(0.5, 0.3, 0.7, 0)]
        frame.rings = [SIMD4(7.5, 5.5, 2.5, 0.6)]
        frame.ringInfo = [SIMD4(0.37, 0, 0, 0)]
        frame.glints = [SIMD4(4.4, 3.7, 0.8, 0.6)]
        frame.glintInfo = [SIMD4(0.3, 1.1, 0, 0)]
        if morphing {
            frame.disk = SIMD4(6, 5, 3, 0.8)
            frame.mark = SIMD4(0.5, 0, 1, 0)
            frame.flare = SIMD4(0.3, 0.4, 0.5, 1.3)
        }
        let mask = try XCTUnwrap(ChatNeuralMask(width: 14, height: 10, bytes: (0 ..< 140).map { UInt8($0 % 3 * 127) }))
        let bright = SIMD4<Float>(1, 0.9, 0.8, 0.9), output = NeuralRaster().render(frame, components: color, srgb: bright, size: CGSize(width: 14, height: 10), scale: 1, mask: mask)
        let seen = try XCTUnwrap(output.pixels).bytes, known = [UInt8](try XCTUnwrap(Data(base64Encoded: expected)))
        XCTAssertEqual(seen.count, known.count)
        for (index, (a, b)) in zip(seen, known).enumerated() where abs(Int(a) - Int(b)) > 1 { XCTFail("byte \(index): \(a), not \(b)") }
    }

    func testAFixedThinkingPictureKeepsItsBytes() throws {
        try checkFixedPicture(morphing: false, """
            AAAAAAAAAAAAAAAAAQAAAQIBAAICAQEDAgEBAwcDAggFAgEGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAQCCi0WCzgPCAQTDwgEEw4HBBIMBgMPGg0GIEMhEVM4HA5G\
            CAQCCQAAAAAAAAAAAAAAAAEBAAIcDgcjQSAQURoNByEcDgckGw4HIhYLBhwbDgciKBQKMisWCzZDIhFUGg0HIQEAAAEAAAAAAgEBAwkEAgsUCgUZIBAIKFgsFm8rFQs2\
            JBIJLRgMBh4xGQw+FgsGHBEIBBUyGQw+JxMKMAAAAAADAQEDCQUCDBYLBhwkEgktMhkNPyoVCzUeDwgmFQsFGxMKBRghEQgqEQgEFQcDAggSCQQWAwEBAwIBAQMHBAIJ\
            EgkFFyEQCCk3HA5FRSIRVjAYDDwTCQUXDgcDEQ4HBBIPCAQTBQMBBgMBAQMAAAAAAgEBAwkEAgsXCwYcNBoNQU4nE2FGIxJYJRMJLhQKBRkVCwUbJhMJLwoFAw0EAgEF\
            AQEAAgAAAAAPBwQTOx0PSUckElkvFww6Gw0HIh8QCCcXDAYdHQ4HJCERCCkdDwckEAgEFAYDAggAAAAAAAAAAAAAAAALBQMNCQUCDAgEAgoKBQIMCwUDDQ4HAxERCAQV\
            KhUKNA0GAxAEAgEFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEBAAICAQEDAgEBAwIBAQMCAQACAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            """)
    }

    func testAFixedChangeToTheMarkKeepsItsBytes() throws {
        try checkFixedPicture(morphing: true, """
            AAAAAAAAAAAAAAAAAQEBAQMEBAQEBQUFBAUFBQwNDw8JCgsLAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADhAREVBaY2UeISUmMDU7PUhQWVs6QUlKO0JJSn2NnZ1kcX19\
            Dg8REQAAAAAAAAAAAAAAAAMDAwMxOD4+coCOkkpSXGCUpbi9n7LGyKK2ysuhtcnJY298fE9YYmJ5iJeXLzU7OwEBAQEAAAAABAUFBRASFBR+jZ2hl6i7wbm53+ChtMnL\
            n7PHyJ2wxMSgtMjJNz5FRR4iJiZaZXBwRk5XVwAAAQEFBgYGERMVFUpTXGCdr8PGo7fLzqG0yct2hZSVmq7BwaG1yclygI6PICQoKAwODw8gJCgoBQYGBgQEBQUNDxER\
            VF5pa2JuensnKzAxqr3T1mRwfX8HCAkJobXJylZga20cHyMjCQoMDAUFBgYAAAAABAQFBQ8RExNAR09SqbrO1Glten8aHB8gn7LGyFFbZWU1O0JCTVdgYBMVFxcHCAkJ\
            AgMDAwAAAAAaHB8hbWBthJJtfqFsb3uMkaO1uVVga2sRExUVlae6um16iIg1PENDHSElJQsNDg4BAQEBAAAAAAEBAQETFBcYEBIUFQ4QEhIgJCgofo6dnj1ETEwsMjc3\
            TVZgYBcaHBwHCAgIAAABAQAAAAAAAAAAAAAAAAAAAAAAAAAAAQEBAQIDAwMFBQYGBAUFBQQFBQUDBAQEAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            """)
    }
}
