import Foundation
import XCTest
import ImageDecodeNative
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeResourceAttackTests: XCTestCase {
    private struct Bits {
        var bytes: [UInt8] = []
        var count = 0

        mutating func append(_ value: UInt32, count: Int) {
            for shift in 0 ..< count {
                if self.count % 8 == 0 { bytes.append(0) }
                bytes[bytes.count - 1] |= UInt8((value >> shift) & 1) << (self.count % 8)
                self.count += 1
            }
        }

        mutating func constantCode(_ value: UInt32) {
            append(1, count: 1)
            append(0, count: 1)
            append(value > 1 ? 1 : 0, count: 1)
            append(value, count: value > 1 ? 8 : 1)
        }
    }

    private func losslessHuffmanAllocationPayload() -> Data {
        var bits = Bits()
        bits.append(31, count: 14)
        bits.append(31, count: 14)
        bits.append(0, count: 1)
        bits.append(0, count: 3)
        bits.append(0, count: 1)
        bits.append(0, count: 1)
        bits.append(1, count: 1)
        bits.append(0, count: 3)
        bits.append(0, count: 1)
        for value: UInt32 in [231, 3, 0, 255, 0] { bits.constantCode(value) }
        bits.append(0, count: 32)
        var payload = Data([0x2f])
        payload.append(contentsOf: bits.bytes)
        var result = Data("RIFF".utf8)
        let paddedCount = payload.count + payload.count % 2
        for shift in stride(from: 0, to: 32, by: 8) { result.append(UInt8((UInt32(12 + paddedCount) >> shift) & 255)) }
        result.append(Data("WEBPVP8L".utf8))
        for shift in stride(from: 0, to: 32, by: 8) { result.append(UInt8((UInt32(payload.count) >> shift) & 255)) }
        result.append(payload)
        if payload.count % 2 != 0 { result.append(0) }
        return result
    }

    func testLosslessHuffmanTableExpansionCannotExceedNativeAllocationLimit() throws {
        let data = losslessHuffmanAllocationPayload()
        XCTAssertLessThan(data.count, 100)
        let decoder = try XCTUnwrap(ImageDecodeWebP(data: data))
        XCTAssertEqual(decoder.width, 32)
        XCTAssertEqual(decoder.height, 32)
        XCTAssertNil(decoder.createFrame(at: 0))
        XCTAssertTrue(decoder.nativeAllocationLimitExceeded)
        XCTAssertLessThanOrEqual(decoder.nativeAllocationPeak, decoder.nativeAllocationLimit)
        XCTAssertLessThan(decoder.nativeAllocationLimit, 128 * 1024)
    }

    func testUTF16DTDDoesNotBypassSVGPreflight() throws {
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-16LE\"?><!DOCTYPE svg [<!ENTITY paint \"red\">]><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><style>.a{fill:&paint;;}</style><path class=\"a\" d=\"M0 0h32v32z\"/></svg>"
        let data = try XCTUnwrap(xml.data(using: .utf16LittleEndian))
        XCTAssertNotNil(String(data: data, encoding: .utf8))
        XCTAssertNil(data.range(of: Data("<!DOCTYPE".utf8)))
        XCTAssertTrue(data.contains(0))
        XCTAssertFalse(ImageDecodeEngine.validSVGText(data))
        for format in [ImageDecodeFormat.svg, .svgNano, .svgSlots] {
            var options = ImageDecodeOptions(maxPixelSize: 32, format: format)
            options.size = CGSize(width: 32, height: 32)
            XCTAssertNil(ImageDecodeEngine.decode(data, options: options))
        }
    }

    func testSVGPreflightRejectsAlternateEncodingBeforeEntityExpansion() {
        let encoded = "<?xml version=\"1.0\" encoding=\"UTF-7\"?>+ADw-!DOCTYPE svg [+ADw-!ENTITY paint \"red\"+AD4-]+AD4-+ADw-svg width=\"32\" height=\"32\"+AD4-+ADw-style+AD4-+ACY-paint;+ADw-/style+AD4-+ADw-/svg+AD4-"
        let data = Data(encoded.utf8)
        XCTAssertTrue(XMLParser(data: data).parse())
        XCTAssertFalse(data.contains(0))
        XCTAssertNil(data.range(of: Data("<!DOCTYPE".utf8)))
        XCTAssertFalse(ImageDecodeEngine.validSVGText(data))
        XCTAssertFalse(ImageDecodeEngine.validSVGText(Data((" \r\n" + encoded).utf8)))
        for declaration in ["", "<?xml version=\"1.0\"?>", "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "\u{feff}<?xml version=\"1.0\" encoding='utf-8'?>", "<?xml version=\"1.0\" encoding=\"US-ASCII\"?>"] {
            let source = declaration + "<svg width=\"32\" height=\"32\"><path d=\"M0 0h32v32z\"/></svg>"
            XCTAssertTrue(ImageDecodeEngine.validSVGText(Data(source.utf8)))
        }
    }
}
