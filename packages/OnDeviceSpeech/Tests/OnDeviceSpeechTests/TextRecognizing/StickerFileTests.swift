import Foundation
import LoomCore
import PlatformServices
import XCTest
#if os(macOS)
import MacPixels
#else
import Colors
#endif
@testable import OnDeviceSpeech

@available(macOS 14.0, *)
final class StickerFileTests: XCTestCase {
    private func picture(_ width: Int, _ height: Int, isCut: Bool = true) throws -> LoomPixelImage {
        var bytes = [UInt8]()
        for y in 0 ..< height {
            for x in 0 ..< width {
                let across = Double(2 * x + 1) / Double(width) - 1, down = Double(2 * y + 1) / Double(height) - 1
                bytes += !isCut || across * across + down * down < 0.8 ? [230, 51, 76, 255] : [0, 0, 0, 0]
            }
        }
        return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))?.cgImage)
    }

    private func names(_ file: Data) -> String {
        [0, 8, 12].map { String(decoding: file.dropFirst($0).prefix(4), as: UTF8.self) }.joined(separator: " ")
    }

    private func canvas(_ file: Data) -> [Int] {
        [24, 27].map { start in file.dropFirst(start).prefix(3).reversed().reduce(0) { $0 << 8 | Int($1) } + 1 }
    }

    func testPictureBecomesAFileWith512OnItsLongSide() throws {
        for (width, height, expected) in [(300, 600, [256, 512]), (90, 30, [512, 171]), (1, 40, [13, 512])] {
            let sticker = try XCTUnwrap(stickerWebP(from: picture(width, height)))
            XCTAssertEqual([Int(sticker.size.width), Int(sticker.size.height)], expected)
            XCTAssertEqual(names(sticker.data), "RIFF WEBP VP8X")
            XCTAssertEqual(canvas(sticker.data), expected)
        }
    }

    func testPictureWithoutTransparencyHasNoAlpha() throws {
        let sticker = try XCTUnwrap(stickerWebP(from: picture(64, 32, isCut: false)))
        XCTAssertEqual(names(sticker.data), "RIFF WEBP VP8 ")
        XCTAssertNil(sticker.data.range(of: Data("ALPH".utf8)))
    }

    func testSubjectFileIsThePlainStickerAndTheOutlineHasItsOwnCanvas() throws {
        let subject = TextRecognizing.Subject(image: try picture(300, 600), rect: .zero)
        let plain = try XCTUnwrap(subject.stickerData()), outlined = try XCTUnwrap(subject.stickerData(outline: true))
        XCTAssertEqual(plain, stickerWebP(from: subject.image)?.data)
        XCTAssertEqual(canvas(outlined), [266, 512])
        XCTAssertNotEqual(plain, outlined)
        let image = try XCTUnwrap(subject.stickerImage(outline: true))
        XCTAssertEqual([image.width, image.height], [266, 512])
        XCTAssertEqual(PlatformWebP.encode(PlatformImage(image), quality: 90), outlined)
    }
}
