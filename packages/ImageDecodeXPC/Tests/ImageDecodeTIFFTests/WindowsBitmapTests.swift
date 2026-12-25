import Foundation
import ImageDecodeTIFF
import XCTest
#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
#endif

final class WindowsBitmapTests: XCTestCase {
    private static func u16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
    private static func u32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
    private static func i32(_ v: Int32) -> [UInt8] { u32(UInt32(bitPattern: v)) }
    private static func join(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }

    private static func os2v1(width: Int, height: Int, bits: Int, palette: [UInt8] = [], rows: [UInt8]) -> [UInt8] {
        let off = 14 + 12 + palette.count
        return join([0x42, 0x4d], u32(UInt32(off + rows.count)), u32(0), u32(UInt32(off)),
                    u32(12), u16(width), u16(height), u16(1), u16(bits), palette, rows)
    }

    private static func os2v2(info: Int, width: Int32, height: Int32, bits: Int, compression: UInt32 = 0,
                              clrUsed: UInt32 = 0, palette: [UInt8] = [], rows: [UInt8]) -> [UInt8] {
        let off = 14 + info + palette.count
        var dib = join(u32(UInt32(info)), i32(width), i32(height), u16(1), u16(bits))
        if info > 16 {
            dib += join(u32(compression), u32(UInt32(rows.count)), u32(0), u32(0), u32(clrUsed), u32(0), [UInt8](repeating: 0, count: info - 40))
        }
        return join([0x42, 0x4d], u32(UInt32(off + rows.count)), u32(0), u32(UInt32(off)), dib, palette, rows)
    }

    private static func bmp(info: Int, width: Int32, height: Int32, bits: Int, compression: UInt32 = 0,
                            masks: [UInt32] = [], csType: UInt32 = 0x7352_4742,
                            palette: [UInt8] = [], clrUsed: UInt32? = nil, rows: [UInt8],
                            fileSize: UInt32? = nil, sizeImage: UInt32? = nil, reserved: UInt32 = 0) -> [UInt8] {
        let extraMasks = info == 40 ? masks.count * 4 : 0
        let off = 14 + info + extraMasks + palette.count
        var dib = join(u32(UInt32(info)), i32(width), i32(height), u16(1), u16(bits), u32(compression),
                       u32(sizeImage ?? UInt32(rows.count)), u32(0), u32(0), u32(clrUsed ?? UInt32(palette.count / 4)), u32(0))
        if info >= 52 {
            dib += (0 ..< 3).flatMap { u32(masks.count > $0 ? masks[$0] : 0) }
        }
        if info >= 56 { dib += u32(masks.count > 3 ? masks[3] : 0) }
        if info >= 108 { dib += u32(csType) + [UInt8](repeating: 0, count: 48) }
        if info >= 124 { dib += [UInt8](repeating: 0, count: 16) }
        let totalSize = fileSize ?? UInt32(off + rows.count)
        var file = join([0x42, 0x4d], u32(totalSize), u32(reserved), u32(UInt32(off)), dib)
        if info == 40 { for m in masks { file += u32(m) } }
        return file + palette + rows
    }

    private func decode(_ file: [UInt8], width: Int? = nil, height: Int? = nil) -> (pixels: [[UInt8]], opaque: Bool)? {
        guard let bitmap = WindowsBitmap(file),
              let result = bitmap.premultipliedBGRA(width: width ?? bitmap.width, height: height ?? bitmap.height, isCancelled: { false }) else {
            return nil
        }
        let pixels = stride(from: 0, to: result.pixels.count, by: 4).map { (at: Int) -> [UInt8] in
            [result.pixels[at + 2], result.pixels[at + 1], result.pixels[at], result.pixels[at + 3]]
        }
        return (pixels, result.opaque)
    }

    private func assertMatchesImageIO(_ file: [UInt8], _ name: String, within tolerance: Int = 0, line: UInt = #line) {
        guard let decoded = decode(file) else { return XCTFail("WindowsBitmap refused \(name)", line: line) }
        #if canImport(ImageIO) && canImport(CoreGraphics)
        guard let source = CGImageSourceCreateWithData(Data(file) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return XCTFail("ImageIO refused \(name)", line: line)
        }
        let width = image.width, height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: info) else {
            return XCTFail("CGContext failed \(name)", line: line)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let reference = stride(from: 0, to: buffer.count, by: 4).map { [buffer[$0 + 2], buffer[$0 + 1], buffer[$0], buffer[$0 + 3]] }
        XCTAssertEqual(decoded.pixels.count, reference.count, name, line: line)
        for (index, (got, expected)) in zip(decoded.pixels, reference).enumerated() {
            XCTAssertTrue(zip(got, expected).allSatisfy { abs(Int($0) - Int($1)) <= tolerance },
                          "\(name) pixel \(index): got \(got) expected \(expected)", line: line)
        }
        #else
        XCTAssertFalse(decoded.pixels.isEmpty, name, line: line)
        #endif
    }

    func testOS2HeadersMatchImageIO() {
        let bgr3: [UInt8] = [0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255]
        let bgr4: [UInt8] = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0]
        let pal3_16 = bgr3 + [UInt8](repeating: 0, count: 12 * 3)
        let pal3_256 = bgr3 + [UInt8](repeating: 0, count: 252 * 3)
        let cases: [(String, [UInt8], [[UInt8]], Bool)] = [
            ("OS2-12 24bpp", Self.os2v1(width: 2, height: 1, bits: 24, rows: [50, 100, 200, 10, 20, 30, 0, 0]), [[200, 100, 50, 255], [30, 20, 10, 255]], true),
            ("OS2-12 16bpp", Self.os2v1(width: 2, height: 1, bits: 16, rows: Self.u16(0x7c00) + Self.u16(0x03e0)), [[248, 0, 0, 255], [0, 248, 0, 255]], true),
            ("OS2-12 32bpp alpha", Self.os2v1(width: 2, height: 1, bits: 32, rows: [212, 27, 32, 47, 10, 20, 30, 0]), [[6, 5, 39, 47], [0, 0, 0, 0]], false),
            ("OS2-12 32bpp zero-A", Self.os2v1(width: 2, height: 1, bits: 32, rows: [212, 27, 32, 0, 10, 20, 30, 0]), [[32, 27, 212, 255], [30, 20, 10, 255]], true),
            ("OS2-12 8bpp", Self.os2v1(width: 4, height: 1, bits: 8, palette: pal3_256, rows: [0, 1, 2, 3]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
            ("OS2-12 4bpp", Self.os2v1(width: 4, height: 1, bits: 4, palette: pal3_16, rows: [0x01, 0x23, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
            ("OS2-12 1bpp", Self.os2v1(width: 2, height: 1, bits: 1, palette: Array(bgr3.prefix(6)), rows: [0x40, 0, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255]], true),
            ("OS2-16 24bpp", Self.os2v2(info: 16, width: 2, height: 1, bits: 24, rows: [50, 100, 200, 10, 20, 30, 0, 0]), [[200, 100, 50, 255], [30, 20, 10, 255]], true),
            ("OS2-16 top-down", Self.os2v2(info: 16, width: 1, height: -2, bits: 24, rows: [0, 0, 255, 0, 0, 255, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255]], true),
            ("OS2-16 32bpp alpha", Self.os2v2(info: 16, width: 2, height: 1, bits: 32, rows: [212, 27, 32, 47, 10, 20, 30, 0]), [[6, 5, 39, 47], [0, 0, 0, 0]], false),
            ("OS2-16 32bpp zero-A", Self.os2v2(info: 16, width: 2, height: 1, bits: 32, rows: [212, 27, 32, 0, 10, 20, 30, 0]), [[32, 27, 212, 255], [30, 20, 10, 255]], true),
            ("OS2-16 8bpp", Self.os2v2(info: 16, width: 4, height: 1, bits: 8, palette: pal3_256, rows: [0, 1, 2, 3]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
            ("OS2-16 4bpp", Self.os2v2(info: 16, width: 4, height: 1, bits: 4, palette: pal3_16, rows: [0x01, 0x23, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
            ("OS2-16 1bpp", Self.os2v2(info: 16, width: 2, height: 1, bits: 1, palette: Array(bgr3.prefix(6)), rows: [0x40, 0, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255]], true),
            ("OS2-64 24bpp", Self.os2v2(info: 64, width: 2, height: 1, bits: 24, rows: [50, 100, 200, 10, 20, 30, 0, 0]), [[200, 100, 50, 255], [30, 20, 10, 255]], true),
            ("OS2-64 top-down", Self.os2v2(info: 64, width: 1, height: -2, bits: 24, rows: [0, 0, 255, 0, 0, 255, 0, 0]), [[255, 0, 0, 255], [0, 255, 0, 255]], true),
            ("OS2-64 32bpp", Self.os2v2(info: 64, width: 2, height: 1, bits: 32, rows: [212, 27, 32, 47, 10, 20, 30, 255]), [[32, 27, 212, 255], [30, 20, 10, 255]], true),
            ("OS2-64 16bpp", Self.os2v2(info: 64, width: 2, height: 1, bits: 16, rows: Self.u16(0x7c00) + Self.u16(0x03e0)), [[248, 0, 0, 255], [0, 248, 0, 255]], true),
            ("OS2-64 8bpp RLE8", Self.os2v2(info: 64, width: 4, height: 1, bits: 8, compression: 1, clrUsed: 4, palette: bgr4, rows: [1, 0, 1, 1, 1, 2, 1, 3, 0, 1]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
            ("OS2-64 4bpp RLE4", Self.os2v2(info: 64, width: 4, height: 1, bits: 4, compression: 2, clrUsed: 4, palette: bgr4, rows: [2, 0x01, 2, 0x23, 0, 1]), [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]], true),
        ]
        for (name, file, expected, opaque) in cases {
            assertMatchesImageIO(file, name, within: 0)
            XCTAssertEqual(decode(file)?.pixels, expected, name)
            XCTAssertEqual(decode(file)?.opaque, opaque, name)
        }
        let shortOS2 = Self.os2v1(width: 4, height: 1, bits: 8, palette: bgr3, rows: [0, 1, 2, 3])
        XCTAssertEqual(decode(shortOS2)?.pixels, [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]])
    }

    func testAllRGB565ValuesMatchImageIO() throws {
        var rows = [UInt8]()
        rows.reserveCapacity(65536 * 2)
        for value in 0 ..< 65536 {
            rows.append(UInt8(value & 0xff))
            rows.append(UInt8((value >> 8) & 0xff))
        }
        let file = Self.bmp(info: 40, width: 256, height: -256, bits: 16, compression: 3, masks: [0xf800, 0x07e0, 0x001f], rows: rows)
        assertMatchesImageIO(file, "all 65536 RGB565 values", within: 0)
        let decoded = try XCTUnwrap(decode(file))
        XCTAssertEqual(decoded.pixels.count, 65536)
        XCTAssertTrue(decoded.opaque)
        for value in 0 ..< 65536 {
            let expected: [UInt8] = [
                UInt8((((value >> 11) & 31) * 255 + 15) / 31),
                UInt8((((value >> 5) & 63) * 255 + 31) / 63),
                UInt8(((value & 31) * 255 + 15) / 31),
                255,
            ]
            XCTAssertEqual(decoded.pixels[value], expected, "RGB565 \(value)")
        }
    }

    func testV4V5AlphaAndColorSpaceMatchImageIO() {
        let imageIOCases: [(String, [UInt8])] = [
            ("V1 16bpp BI_RGB RGB555", Self.bmp(info: 40, width: 4, height: 1, bits: 16, compression: 0, rows: Self.u16((31 << 10) | (16 << 5) | 1) + Self.u16((15 << 10) | (7 << 5) | 3) + Self.u16((1 << 10) | 31) + Self.u16(0))),
            ("V4 32bpp zero-A explicit", Self.bmp(info: 108, width: 2, height: 1, bits: 32, compression: 3, masks: [0x00ff_0000, 0x0000_ff00, 0x0000_00ff, 0xff00_0000], rows: [50, 100, 200, 0, 10, 20, 30, 0])),
            ("V1 32bpp BI_RGB opaque", Self.bmp(info: 40, width: 2, height: 1, bits: 32, compression: 0, rows: [50, 100, 200, 128, 10, 20, 30, 255])),
            ("V4 32bpp BI_RGB alpha", Self.bmp(info: 108, width: 2, height: 1, bits: 32, compression: 0, rows: [50, 100, 200, 128, 10, 20, 30, 255])),
            ("V4 32bpp BI_RGB zero-A", Self.bmp(info: 108, width: 2, height: 1, bits: 32, compression: 0, rows: [50, 100, 200, 0, 10, 20, 30, 0])),
            ("V5 32bpp BI_RGB alpha", Self.bmp(info: 124, width: 2, height: 1, bits: 32, compression: 0, rows: [50, 100, 200, 128, 10, 20, 30, 255])),
            ("V5 32bpp BI_RGB zero-A", Self.bmp(info: 124, width: 2, height: 1, bits: 32, compression: 0, rows: [50, 100, 200, 0, 10, 20, 30, 0])),
            ("V5 Win color space", Self.bmp(info: 124, width: 2, height: 1, bits: 24, compression: 0, csType: 0x5769_6e20, rows: [50, 100, 200, 10, 20, 30, 0, 0])),
        ]
        for (name, file) in imageIOCases {
            assertMatchesImageIO(file, name, within: 0)
        }
        XCTAssertEqual(decode(imageIOCases[1].1)?.opaque, false)
        XCTAssertEqual(decode(imageIOCases[2].1)?.opaque, true)
        XCTAssertEqual(decode(imageIOCases[3].1)?.opaque, false)
        XCTAssertEqual(decode(imageIOCases[4].1)?.opaque, true)
        XCTAssertEqual(decode(imageIOCases[5].1)?.opaque, false)
        XCTAssertEqual(decode(imageIOCases[6].1)?.opaque, true)
        XCTAssertEqual(decode(imageIOCases[7].1)?.opaque, true)

        let mbed = Self.bmp(info: 124, width: 2, height: 1, bits: 24, compression: 0, csType: 0x4d42_4544, rows: [50, 100, 200, 10, 20, 30, 0, 0])
        XCTAssertNil(WindowsBitmap(mbed))
    }

    func testTwoBitQuirksRLEAndDownscalingMatchImageIO() {
        let pal4: [UInt8] = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0]
        let rows24: [UInt8] = [50, 100, 200, 10, 20, 30, 0, 0]
        let cases: [(String, [UInt8])] = [
            ("2bpp indexed", Self.bmp(info: 40, width: 4, height: 1, bits: 2, palette: pal4, rows: [0b00_01_10_11, 0, 0, 0])),
            ("bfSize=0", Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: rows24, fileSize: 0)),
            ("bfSize>count", Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: rows24, fileSize: 9999)),
            ("bfReserved!=0", Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: rows24, reserved: 0x1234_5678)),
            ("padded biSizeImage", Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: rows24, sizeImage: 32)),
            ("24bpp unused palette", Self.bmp(info: 40, width: 2, height: 1, bits: 24, palette: Array(pal4.prefix(8)), clrUsed: 2, rows: rows24)),
            ("RLE8 sizeImage=0", Self.bmp(info: 40, width: 2, height: 1, bits: 8, compression: 1, palette: Array(pal4.prefix(8)), rows: [1, 0, 1, 1, 0, 1], sizeImage: 0)),
            ("RLE8 delta", Self.bmp(info: 40, width: 4, height: 2, bits: 8, compression: 1, palette: pal4, rows: [1, 0, 0, 2, 2, 0, 1, 1, 0, 0, 1, 2, 0, 1])),
            ("RLE4 sizeImage=0", Self.bmp(info: 40, width: 4, height: 1, bits: 4, compression: 2, palette: pal4, rows: [2, 0x01, 2, 0x23, 0, 1], sizeImage: 0)),
        ]
        for (name, file) in cases {
            assertMatchesImageIO(file, name, within: 0)
        }
        let shortPal = Self.bmp(info: 40, width: 2, height: 1, bits: 8, palette: Array(pal4.prefix(8)), clrUsed: 0, rows: [0, 1, 0, 0])
        XCTAssertEqual(decode(shortPal)?.pixels, [[255, 0, 0, 255], [0, 255, 0, 255]])

        let thumb = Self.bmp(info: 40, width: 4, height: 2, bits: 32, compression: 3, masks: [0x00ff_0000, 0x0000_ff00, 0x0000_00ff],
                             rows: [0, 0, 0, 0, 100, 100, 100, 0, 50, 50, 50, 0, 250, 250, 250, 0,
                                    200, 200, 200, 0, 100, 100, 100, 0, 50, 50, 50, 0, 50, 50, 50, 0])
        XCTAssertEqual(decode(thumb, width: 2, height: 1)?.pixels, [[100, 100, 100, 255], [100, 100, 100, 255]])
        XCTAssertNil(decode(thumb, width: 5, height: 2))
        XCTAssertNil(WindowsBitmap(thumb)?.premultipliedBGRA(width: 4, height: 2, isCancelled: { true }))
    }

    func testInvalidBitmapsTruncationsAndFuzzAreRefusedOrSafe() {
        let validOS2 = Self.os2v1(width: 2, height: 1, bits: 24, rows: [10, 20, 30, 40, 50, 60, 0, 0])
        let validOS2V2 = Self.os2v2(info: 64, width: 2, height: 1, bits: 24, rows: [10, 20, 30, 40, 50, 60, 0, 0])
        let validV5 = Self.bmp(info: 124, width: 2, height: 1, bits: 24, compression: 0, csType: 0x7352_4742, rows: [10, 20, 30, 40, 50, 60, 0, 0])
        XCTAssertTrue(WindowsBitmap.matches(Data(validOS2)))
        XCTAssertFalse(WindowsBitmap.matches(Data([0x42, 0x4e])))
        for file in [validOS2, validOS2V2, validV5] {
            XCTAssertNotNil(WindowsBitmap(file))
            for length in 0 ..< file.count {
                XCTAssertNil(WindowsBitmap(Array(file.prefix(length))), "prefix \(length)")
            }
        }

        let invalid: [[UInt8]] = [
            Self.bmp(info: 40, width: 2, height: 1, bits: 16, compression: 3, masks: [0x0001_0000, 0x07e0, 0x001f], rows: [0, 0, 0, 0]),
            Self.bmp(info: 40, width: 2, height: 1, bits: 32, compression: 3, masks: [0x00f0_00f0, 0x0000_ff00, 0x0000_000f], rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 40, width: 2, height: 1, bits: 32, compression: 3, masks: [0x00ff_0000, 0x00ff_0000, 0x0000_00ff], rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 40, width: 2, height: 1, bits: 32, compression: 3, masks: [0, 0, 0], rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 52, width: 2, height: 1, bits: 32, compression: 6, masks: [0x00ff_0000, 0x0000_ff00, 0x0000_00ff], rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 40, width: 2, height: 1, bits: 24, compression: 3, masks: [0x00ff_0000, 0x0000_ff00, 0x0000_00ff], rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 64, width: 2, height: 1, bits: 32, compression: 3, rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 108, width: 2, height: 1, bits: 24, compression: 0, csType: 0x4d42_4544, rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 124, width: 2, height: 1, bits: 24, compression: 0, csType: 0x4c49_4e4b, rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 124, width: 2, height: 1, bits: 24, compression: 0, csType: 0x4d42_4544, rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 40, width: 2, height: Int32.min, bits: 24, rows: [UInt8](repeating: 0, count: 8)),
            Self.bmp(info: 40, width: -2, height: 1, bits: 24, rows: [UInt8](repeating: 0, count: 8)),
            Self.os2v1(width: 2, height: 1, bits: 8, palette: [], rows: [0, 0, 0, 0]),
            Self.os2v1(width: 0, height: 1, bits: 24, rows: []),
            Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: [UInt8](repeating: 0, count: 8), sizeImage: 4),
            Self.bmp(info: 40, width: 2, height: 1, bits: 24, rows: [UInt8](repeating: 0, count: 8), fileSize: 60),
        ]
        for broken in invalid { XCTAssertNil(WindowsBitmap(broken)) }

        var state: UInt64 = 109
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for seed in [validOS2, validOS2V2, validV5] {
            for _ in 0 ..< 400 {
                var damaged = seed
                for _ in 0 ... next(4) { damaged[next(damaged.count)] = UInt8(next(256)) }
                if let picture = WindowsBitmap(damaged), picture.width * picture.height <= 4096 {
                    if let decoded = decode(damaged) {
                        XCTAssertEqual(decoded.pixels.count, picture.width * picture.height)
                    }
                }
            }
        }
    }
}
