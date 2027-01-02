import Foundation
import XCTest
@testable import PlatformServices

final class PlatformPhotoJPEGTests: XCTestCase {
    func testPlatformsWithoutAnEncoderUseTheWriterForUntaggedPhotos() throws {
        let platform = Platform.headless()
        let colors = (0 ..< 33 * 18).map { index -> [UInt8] in
            let red = index * 37 & 255, green = index * 11 & 255, blue = index / 33 * 14
            return [UInt8(red), UInt8(green), UInt8(blue)]
        }
        let image = try XCTUnwrap(PlatformImage(width: 33, height: 18, pixels: PlatformPixels(premultipliedRGBA: Data(colors.flatMap { $0 + [255] })))).storage.identity
        let files = try [0, 0.29, 0.6, 0.83, 1].map { (quality: Float) -> Data in
            let file = try XCTUnwrap(platform.jpegData(image, quality: quality))
            XCTAssertEqual(file, PlatformPhotoJPEG.encode(width: 33, height: 18, quality: quality, layout: .bgrx) {
                colors[$0.lowerBound * 33 ..< $0.upperBound * 33].flatMap { $0.reversed() + [7] }
            })
            return file
        }
        XCTAssertEqual(files.map(\.count), files.map(\.count).sorted())
        XCTAssertEqual(Set(files).count, 5)
        XCTAssertNotEqual(platform.jpegData(image, quality: 0.83, preservingColorProfile: true), files[3])
    }

    func testSizesOutsideTheFormatAndShortRowsGiveNoFile() {
        let empty: (Range<Int>) -> [UInt8] = { _ in [] }
        for (width, height) in [(0, 1), (1, 0), (-1, 4), (65_501, 1), (1, 65_501), (65_500, 8_197), (Int.max, 1), (1, Int.max), (8, 8)] {
            XCTAssertNil(PlatformPhotoJPEG.encode(width: width, height: height, quality: 0.8, layout: .bgrx, rows: empty))
        }
        XCTAssertTrue(PlatformPhotoJPEG.fits(width: 65_500, height: 8_196))
        XCTAssertFalse(PlatformPhotoJPEG.fits(width: 65_500, height: 8_197))
        XCTAssertNil(PlatformPhotoJPEG.encode(width: 8, height: 20, quality: 0.8, layout: .bgrx) { [UInt8](repeating: 1, count: $0.lowerBound == 0 ? 512 : 127) })
        XCTAssertNil(PlatformPhotoJPEG.encode(width: 1, height: 1, quality: .nan, layout: .bgrx) { _ in [1, 2, 3, 4] })
    }

    func testRowsAreAskedForOnceAndInOrder() {
        var asked: [Range<Int>] = []
        XCTAssertNotNil(PlatformPhotoJPEG.encode(width: 5, height: 37, quality: 0.8, layout: .bgrx) {
            asked.append($0)
            return [UInt8](repeating: 77, count: $0.count * 20)
        })
        XCTAssertEqual(asked, [0 ..< 16, 16 ..< 32, 32 ..< 37])
    }
}
