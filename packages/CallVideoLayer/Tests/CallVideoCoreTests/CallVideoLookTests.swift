#if !canImport(Darwin)
import XCTest
@testable import CallVideoCore
@testable import PlatformServices

final class CallVideoLookTests: XCTestCase {
    private static let looks: [PlatformVideoFrame.Look] = [
        .init(matrix: .bt601, isFullRange: false), .init(matrix: .bt601, isFullRange: true),
        .init(matrix: .bt709, isFullRange: false), .init(matrix: .bt709, isFullRange: true),
    ]

    private func random(_ count: Int, _ state: inout UInt64) -> [UInt8] {
        (0 ..< count).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }

    private func compare(_ look: PlatformVideoFrame.Look, width: Int, height: Int, y: [UInt8], strideY: Int, u: [UInt8], strideU: Int, v: [UInt8], strideV: Int) throws -> Bool {
        let old = try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, y: y, u: u, v: v, strideY: strideY, strideU: strideU, strideV: strideV))
        let expected = try XCTUnwrap(old.image?.pixels?.premultipliedRGBA)
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: width, height: height))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma)))
        let bitmap = try XCTUnwrap(frame.bitmap(.init(y: y, strideY: strideY, u: u, strideU: strideU, v: v, strideV: strideV), order: .rgba, color: .portable(look)))
        return Data(bitmap.bytes) == expected && bitmap.width == width && bitmap.height == height
    }

    func testEveryLookGivesTheBytesOfThePlatformConverterOnOddSizesAndStrides() throws {
        var state: UInt64 = 0xA5A5_1234_9876_5432
        var count = 0
        for look in Self.looks {
            for (width, height) in [(1, 1), (2, 1), (1, 2), (3, 3), (5, 7), (17, 9), (33, 31), (64, 48), (127, 65), (160, 90), (641, 3), (3, 481)] {
                for padding in [(0, 0, 0), (1, 0, 0), (0, 3, 1), (16, 5, 9)] {
                    let chroma = (width: (width + 1) / 2, height: (height + 1) / 2)
                    let strides = (width + padding.0, chroma.width + padding.1, chroma.width + padding.2)
                    let y = random(strides.0 * (height - 1) + width, &state)
                    let u = random(strides.1 * (chroma.height - 1) + chroma.width, &state)
                    let v = random(strides.2 * (chroma.height - 1) + chroma.width, &state)
                    XCTAssertTrue(try compare(look, width: width, height: height, y: y, strideY: strides.0, u: u, strideU: strides.1, v: v, strideV: strides.2), "\(look) \(width)x\(height) \(padding)")
                    count += 1
                }
            }
        }
        XCTAssertEqual(count, 192)
    }

    func testEveryLumaAndChromaTripleGivesTheBytesOfThePlatformConverterForEveryLook() throws {
        let side = 4096, half = side / 2
        var y = [UInt8](repeating: 0, count: side * side), u = [UInt8](repeating: 0, count: half * half), v = u
        for block in 0 ..< half * half {
            let (row, column) = (block / half, block % half)
            u[block] = UInt8(block & 255)
            v[block] = UInt8(block >> 8 & 255)
            for quad in 0 ..< 4 {
                let lumaRow: Int = row * 2 + quad / 2
                let lumaColumn: Int = column * 2 + quad % 2
                let level: Int = (block >> 16) * 4 + quad
                y[lumaRow * side + lumaColumn] = UInt8(level)
            }
        }
        for look in Self.looks {
            XCTAssertTrue(try compare(look, width: side, height: side, y: y, strideY: side, u: u, strideU: half, v: v, strideV: half), "\(look)")
        }
    }

    func testTheCallLookIsNotTheStudioLookOfTheSameMatrix() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 2, height: 2))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma)))
        let pixels = CallVideoFrame.Pixels(y: [10, 90, 180, 250], strideY: 2, u: [30], strideU: 1, v: [220], strideV: 1)
        let call = try XCTUnwrap(frame.bitmap(pixels, color: .callFrame))
        let studio = try XCTUnwrap(frame.bitmap(pixels, color: .portable(.init(matrix: .bt601, isFullRange: true))))
        XCTAssertNotEqual(call.bytes, studio.bytes)
        for (left, right) in zip(call.bytes, studio.bytes) { XCTAssertLessThanOrEqual(abs(Int(left) - Int(right)), 1) }
    }
}
#endif
