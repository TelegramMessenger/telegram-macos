import AssetBytes
import CoreVideo
import XCTest
@testable import PlatformMac

final class MacColorMatrixTests: XCTestCase {
    func frame(_ format: OSType, _ size: Int) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, size, size, format, nil, &result), kCVReturnSuccess)
        return try XCTUnwrap(result)
    }

    func testPooledFramesKeepTheInputFormatOnlyForChroma() throws {
        let pool = try XCTUnwrap(MacPlatform().makeVideoFramePool())
        let wide = try frame(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, 32)
        CVBufferSetAttachment(wide, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        XCTAssertNil(pool.filtered(wide, tinted: true, neutral: false) { _, _ in XCTFail(); return true })
        let table = [UInt16](repeating: 0x4800, count: 65536)
        for neutral in [true, false] {
            let frame = pool.filtered(wide, tinted: false, neutral: neutral) { operation, target in
                XCTAssertEqual(operation, .chroma10)
                XCTAssertFalse(pool.mapChroma16(from: wide, to: target, table: []))
                return pool.mapChroma16(from: wide, to: target, table: table)
            }
            let output = try XCTUnwrap(frame) as! CVPixelBuffer
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(output), CVPixelBufferGetPixelFormatType(wide))
            XCTAssertEqual(CVBufferGetAttachment(output, kCVImageBufferTransferFunctionKey, nil)?.takeUnretainedValue() as? String, kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
            guard CVPixelBufferGetBytesPerRowOfPlane(output, 1) >= 64, CVPixelBufferLockBaseAddress(output, .readOnly) == kCVReturnSuccess else { return XCTFail() }
            defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
            let row = Data(bytes: try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(output, 1)), count: 64)
            XCTAssertEqual(row, Data((0 ..< 32).flatMap { _ -> [UInt8] in [0, neutral ? 0x80 : 0x48] }))
        }
        let rgb = try frame(kCVPixelFormatType_32BGRA, 16)
        XCTAssertNil(pool.filtered(rgb, tinted: false, neutral: false) { operation, _ in XCTAssertEqual(operation, .copyBGRA); return false })
        XCTAssertNotNil(pool.filtered(rgb, tinted: false, neutral: false) { _, _ in true })
    }

    func testTransferReusesTheSessionAfterRejectedInputsAndReleasesItWithTheClosure() throws {
        let input = try frame(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 32)
        let target = try frame(kCVPixelFormatType_32BGRA, 16)
        let invalid = try frame(kCVPixelFormatType_DepthFloat32, 16)
        var session = MacVideoTransfer()
        weak var owner = session
        var transfer: PlatformVideoTransfer? = session?.transfer
        session = nil
        XCTAssertNotNil(owner)
        XCTAssertEqual(transfer?(input, target), true)
        XCTAssertEqual(transfer?(target, target), false)
        XCTAssertEqual(transfer?(target, input), false)
        XCTAssertEqual(transfer?(NSObject(), target), false)
        XCTAssertEqual(transfer?(input, NSObject()), false)
        XCTAssertEqual(transfer?(invalid, target), false)
        XCTAssertEqual(transfer?(input, target), true)
        transfer = nil
        XCTAssertNil(owner)
    }

    private let monochrome = PlatformColorMatrix(rows: Array(repeating: [0.299, 0.587, 0.114], count: 3))
    private let sepia = PlatformColorMatrix(rows: [[0.299, 0.587, 0.114], [0.15, 0.295, 0.057], [0, 0, 0]])
    private let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private let rgba = CGImageAlphaInfo.premultipliedLast.rawValue

    static func pattern(width: Int, height: Int, info: UInt32, space: CFString = CGColorSpace.sRGB) -> CGContext {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: space)!, bitmapInfo: info)!
        for index in 0 ..< width * height {
            let x = index % width, y = index / width
            context.setFillColor(red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: CGFloat((x * 7 + y * 13) % 32) / 31, alpha: CGFloat((x + y) % 5 + 1) / 5)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        return context
    }

    private func bytes(_ context: CGContext) -> [UInt8] { Array(context.makeImage()!.dataProvider!.data! as Data) }

    private func expected(_ source: [UInt8], _ context: CGContext, _ coefficients: [Int16]) -> [UInt8] {
        var result = source
        for start in (0 ..< context.height).flatMap({ row in (0 ..< context.width).map { row * context.bytesPerRow + $0 * 4 } }) {
            for channel in 0 ..< 3 {
                let sum = (0 ..< 3).reduce(512) { $0 + Int(source[start + $1]) * Int(coefficients[$1 * 4 + channel]) }
                result[start + channel] = UInt8(min(255, sum / 1024))
            }
        }
        return result
    }

    func testContextsMatchTheFixedPointMatrixInBothChannelOrders() {
        for matrix in [monochrome, sepia] {
            for (info, channels) in [(bgra, [2, 1, 0]), (rgba, [0, 1, 2])] {
                let context = Self.pattern(width: 37, height: 23, info: info), source = bytes(context)
                XCTAssertTrue(MacPlatform().multiplyColors(of: context, by: matrix))
                XCTAssertEqual(bytes(context), expected(source, context, matrix.coefficients(channels: channels)))
            }
        }
    }

    func testContextsKeepTheirColorSpace() {
        let context = Self.pattern(width: 3, height: 2, info: bgra, space: CGColorSpace.displayP3)
        XCTAssertTrue(MacPlatform().multiplyColors(of: context, by: monochrome))
        XCTAssertEqual(context.makeImage()?.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testOtherLayoutsAndObjectsAreRefused() {
        let wide = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 16, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: rgba)!
        XCTAssertFalse(MacPlatform().multiplyColors(of: wide, by: monochrome))
        XCTAssertFalse(MacPlatform().multiplyColors(of: NSObject(), by: monochrome))
    }

    func testChromaMappingPreservesLumaAndRowPadding() throws {
        func frame(_ width: Int, alignment: Int) throws -> CVPixelBuffer {
            var result: CVPixelBuffer?
            let attributes = [kCVPixelBufferBytesPerRowAlignmentKey as String: alignment] as CFDictionary
            XCTAssertEqual(CVPixelBufferCreate(nil, width, 8, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &result), kCVReturnSuccess)
            return try XCTUnwrap(result)
        }
        func plane(_ frame: CVPixelBuffer, _ index: Int) throws -> Data {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { throw CocoaError(.fileReadUnknown) }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            let count = CVPixelBufferGetBytesPerRowOfPlane(frame, index) * CVPixelBufferGetHeightOfPlane(frame, index)
            return Data(bytes: try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(frame, index)), count: count)
        }
        let platform = MacPlatform()
        let source = try frame(18, alignment: 32), target = try frame(18, alignment: 128)
        let luma = try plane(target, 0), before = try plane(target, 1)
        let table = [UInt8](repeating: 77, count: 256)
        XCTAssertFalse(platform.mapChroma8(from: source, to: source, table: table))
        XCTAssertFalse(platform.mapChroma8(from: source, to: target, table: []))
        XCTAssertFalse(platform.mapChroma8(from: source, to: try frame(20, alignment: 32), table: table))
        XCTAssertTrue(platform.mapChroma8(from: source, to: target, table: table))
        XCTAssertEqual(try plane(target, 0), luma)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(target, 1)
        let after = try plane(target, 1)
        XCTAssertEqual(after.count, stride * 4)
        XCTAssertEqual(after.count, before.count)
        for index in before.indices.prefix(after.count) {
            XCTAssertEqual(after[index], index % stride < 18 ? 77 : before[index])
        }
    }

    func testPixelBuffersAreFilteredOnlyInBGRA() throws {
        for (format, handled) in [(kCVPixelFormatType_32BGRA, true), (kCVPixelFormatType_32ARGB, false)] {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 5, 3, format, nil, &buffer)
            XCTAssertEqual(MacPlatform().multiplyColors(of: try XCTUnwrap(buffer), by: monochrome), handled)
        }
    }
}
