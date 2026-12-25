import ContentDigest
import XCTest
import Foundation
@testable import LottiePlayer

final class LottieFrameBytesTests: XCTestCase {
    private func frame(width: Int, height: Int) -> [UInt8] {
        let bytesPerRow = (width * 4 + 63) & ~63
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let i = y * bytesPerRow + x * 4
                bytes[i] = UInt8(truncatingIfNeeded: x * 3)
                bytes[i + 1] = UInt8(truncatingIfNeeded: y * 5)
                bytes[i + 2] = UInt8(truncatingIfNeeded: (x ^ y) & 0x3f)
                bytes[i + 3] = (x + y) % 7 == 0 ? 0 : 255
            }
        }
        return bytes
    }

    private func sha256(_ bytes: [UInt8]) -> String {
        return SHA256Digest.hexadecimal(SHA256Digest.hash(bytes))
    }

    func testMirroredRowsMatchTheBaseReflection() {
        var wide = frame(width: 64, height: 64)
        mirrorFrameRows(&wide, width: 64, height: 64, bytesPerRow: 256)
        XCTAssertEqual(sha256(wide), "bb0691017bb77e945e2372aee5e07f1557cc3df3e24df8cb61512af2e3b89eb1")
        var odd = frame(width: 37, height: 23)
        mirrorFrameRows(&odd, width: 37, height: 23, bytesPerRow: 192)
        XCTAssertEqual(sha256(odd), "8da53c8674210fa2565b7d3b0c703148edc434fa6a4f3ca367194283abf15e4a")
    }

    func testMirrorLeavesShortOrMalformedBuffersUntouched() {
        let original = frame(width: 8, height: 2)
        var short = Array(original.prefix(100))
        mirrorFrameRows(&short, width: 8, height: 2, bytesPerRow: 64)
        XCTAssertEqual(short, Array(original.prefix(100)))
        var narrow = original
        mirrorFrameRows(&narrow, width: 8, height: 2, bytesPerRow: 16)
        XCTAssertEqual(narrow, original)
        var empty: [UInt8] = []
        mirrorFrameRows(&empty, width: 0, height: 0, bytesPerRow: 0)
        XCTAssertTrue(empty.isEmpty)
    }

    func testDirectFrameImagesKeepTheFrameBytesAndRejectShortSources() throws {
        let pixels = frame(width: 37, height: 23)
        let image = try XCTUnwrap(makeDirectFrameImage(source: pixels, width: 37, height: 23, bytesPerRow: 192))
        let size = CGSize(width: 37, height: 23)
        let key = LottieAnimationEntryKey(key: .bundle("bytes"), size: size, backingScale: 1)
        let webm = RenderedWebmFrame(key: key, frame: 1, fps: 30, size: size, pixels: pixels, backingScale: 1)
        let lottie = RenderedLottieFrame(key: key, fps: 30, frame: 1, size: size, pixels: pixels, backingScale: 1)
        for image in [image, try XCTUnwrap(webm.image), try XCTUnwrap(lottie.image)] {
            XCTAssertEqual(image.width, 37)
            XCTAssertEqual(image.height, 23)
            XCTAssertEqual(image.bytesPerRow, 192)
        #if canImport(CoreGraphics)
            XCTAssertEqual(image.dataProvider?.data as Data?, Data(pixels))
        #else
            XCTAssertEqual(image.pixels, pixels)
        #endif
        }
        XCTAssertNil(makeDirectFrameImage(source: Array(pixels.prefix(pixels.count - 1)), width: 37, height: 23, bytesPerRow: 192))
        XCTAssertNil(makeDirectFrameImage(source: pixels, width: 37, height: 23, bytesPerRow: 100))
        XCTAssertNil(makeDirectFrameImage(source: [], width: 0, height: 0, bytesPerRow: 0))
        XCTAssertNil(makeDirectFrameImage(source: pixels, width: 37, height: Int.max / 2, bytesPerRow: 192))
    }
}
