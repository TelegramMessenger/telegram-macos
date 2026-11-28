import XCTest
import CoreVideo
import CoreMedia
import Accelerate
import MediaDecodeXPC
import YuvConversion

final class WebmPixelsTests: XCTestCase {
    func testOpaqueNV12MatchesUnchangedPlanarConversion() throws {
        try compare(alpha: false, unpremultiply: false, width: 8, height: 4)
    }

    func testTransparentNV12MatchesBothAlphaModes() throws {
        try compare(alpha: true, unpremultiply: false, width: 8, height: 4)
        try compare(alpha: true, unpremultiply: true, width: 8, height: 4)
    }

    func testScalingAndRowPaddingMatchOldVImagePath() throws {
        try compare(alpha: true, unpremultiply: false, width: 12, height: 6)
    }

    func testCanonicalWebmDigestIgnoresLegacyARGBLabel() throws {
        let source = try makeBuffer(alpha: false)
        CVPixelBufferLockBaseAddress(source, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(source, 0)!, 100, CVPixelBufferGetBytesPerRowOfPlane(source, 0) * 4)
        memset(CVPixelBufferGetBaseAddressOfPlane(source, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(source, 1) * 2)
        CVPixelBufferUnlockBaseAddress(source, [])
        let pixels = try XCTUnwrap(MediaDecodePixels.webm(source, width: 8, height: 4, bytesPerRow: 32, unpremultiply: true))
        var legacy: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 8, 4, kCVPixelFormatType_32ARGB, nil, &legacy), kCVReturnSuccess)
        let legacyBuffer = try XCTUnwrap(legacy)
        CVPixelBufferLockBaseAddress(legacyBuffer, [])
        for row in 0 ..< 4 {
            _ = pixels.withUnsafeBytes { memcpy(CVPixelBufferGetBaseAddress(legacyBuffer)!.advanced(by: row * CVPixelBufferGetBytesPerRow(legacyBuffer)), $0.baseAddress!.advanced(by: row * 32), 32) }
        }
        CVPixelBufferUnlockBaseAddress(legacyBuffer, [])
        let left = MediaLabMeasurement()
        left.webm = true
        left.appendVideo(legacyBuffer, pts: .zero, duration: CMTime(value: 1, timescale: 30))
        let right = MediaLabMeasurement()
        right.webm = true
        right.appendVideo(source, pts: .zero, duration: CMTime(value: 1, timescale: 30))
        XCTAssertNil(left.error)
        XCTAssertNil(right.error)
        XCTAssertEqual(left.content.text, right.content.text)
        XCTAssertEqual(left.timing.text, right.timing.text)
    }

    func testConversionBudgetAgainstUnchangedYuv() throws {
        try compareConversionBudget(width: 512)
    }

    func testLargeConversionBudgetAgainstUnchangedYuv() throws {
        try compareConversionBudget(width: 1024)
    }

    private func compareConversionBudget(width: Int) throws {
        let height = width
        var source: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, 0x76306138, nil, &source), kCVReturnSuccess)
        let buffer = try XCTUnwrap(source)
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0 ..< 3 {
            memset(CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!, plane == 2 ? 200 : 100, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var y = [UInt8](repeating: 100, count: width * height)
        var u = [UInt8](repeating: 100, count: width * height / 4)
        var v = u
        var alpha = [UInt8](repeating: 200, count: width * height)
        var legacy = [UInt8](repeating: 0, count: width * height * 4)
        var control: [Double] = []
        var isolated: [Double] = []
        var checksum: UInt64 = 0
        func old() -> Double {
            let start = mediaLabNow()
            for _ in 0 ..< 100 {
                decodeYUVAPlanesToRGBA(&y, Int32(width), &u, Int32(width / 2), &v, Int32(width / 2), true, &alpha, &legacy, Int32(width), Int32(height), Int32(width * 4), false)
                checksum += UInt64(legacy[0])
            }
            return (mediaLabNow() - start) * 10
        }
        func new() throws -> Double {
            let start = mediaLabNow()
            for _ in 0 ..< 100 {
                let data = try XCTUnwrap(MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: width * 4, unpremultiply: false))
                checksum += UInt64(data[0])
            }
            return (mediaLabNow() - start) * 10
        }
        for index in 0 ..< 7 {
            if index % 2 == 0 { control.append(old()); isolated.append(try new()) }
            else { isolated.append(try new()); control.append(old()) }
        }
        let baseline = control.sorted()[3]
        let replacement = isolated.sorted()[3]
        print("WebM \(width) alpha conversion baseline=\(baseline)us isolated=\(replacement)us ratio=\(replacement / baseline)x checksum=\(checksum)")
        XCTAssertLessThanOrEqual(replacement, baseline * 1.10)
    }

    func testInvalidDestinationIsRejected() throws {
        let buffer = try makeBuffer(alpha: false)
        XCTAssertNil(MediaDecodePixels.webm(buffer, width: Int.max, height: 1, bytesPerRow: 4, unpremultiply: false))
        XCTAssertNil(MediaDecodePixels.webm(buffer, width: 8, height: 4, bytesPerRow: 1, unpremultiply: false))
    }

    func makeBuffer(alpha: Bool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 8, 4, alpha ? 0x76306138 : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &buffer), kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }

    func compare(alpha: Bool, unpremultiply: Bool, width: Int, height: Int) throws {
        let buffer = try makeBuffer(alpha: alpha)
        var y = (0 ..< 32).map { UInt8(16 + ($0 * 7) % 220) }
        var u: [UInt8] = [10, 64, 128, 200, 240, 80, 140, 30]
        var v: [UInt8] = [240, 100, 64, 10, 200, 150, 20, 128]
        var a = (0 ..< 32).map { UInt8(($0 * 17) % 256) }
        CVPixelBufferLockBaseAddress(buffer, [])
        for row in 0 ..< 4 {
            let destination = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
            _ = y.withUnsafeBytes { memcpy(destination, $0.baseAddress!.advanced(by: row * 8), 8) }
            if alpha {
                let destination = CVPixelBufferGetBaseAddressOfPlane(buffer, 2)!.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(buffer, 2))
                _ = a.withUnsafeBytes { memcpy(destination, $0.baseAddress!.advanced(by: row * 8), 8) }
            }
        }
        for row in 0 ..< 2 {
            let destination = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)).assumingMemoryBound(to: UInt8.self)
            for x in 0 ..< 4 {
                destination[x * 2] = u[row * 4 + x]
                destination[x * 2 + 1] = v[row * 4 + x]
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var legacy = [UInt8](repeating: 0, count: 8 * 4 * 4)
        decodeYUVAPlanesToRGBA(&y, 8, &u, 4, &v, 4, alpha, &a, &legacy, 8, 4, 32, unpremultiply)
        let rowBytes = width * 4 + 16
        var scaled = Data(count: rowBytes * height)
        let status = scaled.withUnsafeMutableBytes { target in
            legacy.withUnsafeMutableBytes { source in
                var input = vImage_Buffer(data: source.baseAddress!, height: 4, width: 8, rowBytes: 32)
                var output = vImage_Buffer(data: target.baseAddress!, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
                return vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageDoNotTile))
            }
        }
        XCTAssertEqual(status, kvImageNoError)
        let isolated = try XCTUnwrap(MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: rowBytes, unpremultiply: unpremultiply))
        XCTAssertEqual(isolated, scaled)
    }
}
