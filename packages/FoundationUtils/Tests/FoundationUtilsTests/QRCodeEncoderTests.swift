import XCTest
@testable import FoundationUtils
#if canImport(CoreImage)
import CoreImage
#endif

final class QRCodeEncoderTests: XCTestCase {
    func testKnownCode() throws {
        let code = try XCTUnwrap(QRCodeEncoder("https://t.me/telegram", correction: .quartile))
        let rows = (0 ..< code.size).map { y in String((0 ..< code.size).map { x in code[x, y] ? Character("#") : Character(".") }) }
        XCTAssertEqual(rows, [
            "#######..#######.#.##.#######",
            "#.....#..#...#.#...#..#.....#",
            "#.###.#.##.#..#..##...#.###.#",
            "#.###.#....######.#...#.###.#",
            "#.###.#.##.##....##...#.###.#",
            "#.....#.#..#.#####.##.#.....#",
            "#######.#.#.#.#.#.#.#.#######",
            "..........#.#......##........",
            ".#..#.#.###.##..#...##.##.#..",
            ".###......#..#.#..##...#..###",
            "..#..##....##.#..###.#.####.#",
            "##.###..##.##.##.#####..##.##",
            "####..##.#.##....##.#..#....#",
            "#.#.....#.#....#..#.#.#.#.#.#",
            ".##..####.##....##...##.#...#",
            "..##.#.....#.#..###.#.##.#..#",
            ".#.##.##.#.#.##...##....#..#.",
            "#....#..#.###.#.##.###..###.#",
            "...#####..#.#...#.#.#.....#.#",
            "...##.....#####..##.....##..#",
            "###...#..##...##.#.#######.#.",
            "........#..#.#####..#...#.#.#",
            "#######....#.#.#..###.#.#...#",
            "#.....#...#.####...##...##.##",
            "#.###.#.#######.#..######..##",
            "#.###.#..#.#.##...#....#.###.",
            "#.###.#........#.#####...#.##",
            "#.....#.##..#..###.....#.#.##",
            "#######..#.#.....#....#.##.#.",
        ])
    }

    func testCapacity() {
        for (correction, bytes, digits) in [(QRCodeEncoder.Correction.low, 2953, 7089), (.medium, 2331, 5596), (.quartile, 1663, 3993), (.high, 1273, 3057)] {
            XCTAssertEqual(QRCodeEncoder(String(repeating: "a", count: bytes), correction: correction)?.size, 177)
            XCTAssertNil(QRCodeEncoder(String(repeating: "a", count: bytes + 1), correction: correction))
            XCTAssertEqual(QRCodeEncoder(String(repeating: "1", count: digits), correction: correction)?.size, 177)
            XCTAssertNil(QRCodeEncoder(String(repeating: "1", count: digits + 1), correction: correction))
        }
    }

    func testUnsupportedText() {
        XCTAssertNil(QRCodeEncoder("", correction: .quartile))
        XCTAssertNil(QRCodeEncoder("Привет", correction: .quartile))
        XCTAssertNotNil(QRCodeEncoder("é", correction: .quartile))
    }

    func testOutsideIsLight() throws {
        let code = try XCTUnwrap(QRCodeEncoder("a", correction: .low))
        XCTAssertTrue(code[0, 0])
        XCTAssertFalse(code[-1, 0])
        XCTAssertFalse(code[0, code.size])
    }

    #if canImport(CoreImage)
    private var samples: [String] {
        let link = "https://t.me/proxy?server=1.2.3.4&port=443&secret=ee00112233445566778899"
        return ["a", "https://t.me/telegram", link, "ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "tg://login?token=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA"]
            + stride(from: 5, to: 600, by: 45).flatMap { length in
                [String(repeating: "0123456789", count: length / 10 + 1), String(repeating: "HTTPS://T.ME/", count: length / 13 + 1), String((link + "/AbC123456789xyz").flatMap { [$0, $0] }.prefix(length))]
            }
    }

    func testSizeMatchesCoreImage() throws {
        for text in samples {
            for correction in QRCodeEncoder.Correction.allCases {
                let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
                filter.setValue(Data(text.utf8), forKey: "inputMessage")
                filter.setValue(correction.rawValue, forKey: "inputCorrectionLevel")
                let expected = try XCTUnwrap(filter.outputImage).extent.width - 2
                XCTAssertEqual(QRCodeEncoder(text, correction: correction).map { CGFloat($0.size) }, expected, "\(text) \(correction)")
            }
        }
    }

    func testScannerReadsText() throws {
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        for text in samples {
            for correction in QRCodeEncoder.Correction.allCases {
                let code = try XCTUnwrap(QRCodeEncoder(text, correction: correction))
                let feature = detector.features(in: try image(code)).first as? CIQRCodeFeature
                XCTAssertEqual(feature?.messageString, text, "\(correction)")
            }
        }
    }

    private func image(_ code: QRCodeEncoder) throws -> CIImage {
        let module = 6, side = (code.size + 8) * module
        let pixels = (0 ..< side * side).map { index -> UInt8 in
            code[index % side / module - 4, index / side / module - 4] ? 0 : 255
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        return CIImage(cgImage: try XCTUnwrap(image))
    }
    #endif
}
