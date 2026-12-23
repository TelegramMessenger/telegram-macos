import Foundation
import XCTest
@testable import PlatformServices

final class PlatformBitmapSnapshotTests: XCTestCase {
    private final class Storage: PlatformImageStorage {
        func pixels() -> PlatformPixels? {
            XCTFail("Freezing a snapshot must not copy or resample its pixels")
            return nil
        }
    }

    func testPreservesLogicalSizeScaleStorageAndPaddedByteCost() throws {
        for scale: CGFloat in [1, 2] {
            let storage = Storage()
            let image = PlatformImage(width: Int(12 * scale), height: Int(7 * scale), scale: scale, storage: storage)
            let snapshot = try XCTUnwrap(PlatformBitmapSnapshot(image: image, size: CGSize(width: 12, height: 7), bytesPerRow: 128))
            XCTAssertTrue(snapshot.image.storage === storage)
            XCTAssertEqual(snapshot.image.scale, scale)
            XCTAssertEqual(snapshot.size, CGSize(width: 12, height: 7))
            XCTAssertEqual(snapshot.byteCount, 128 * image.height)
        }
    }

    func testPixelDimensionsDoNotOverrideLogicalHeight() throws {
        let image = PlatformImage(width: 20, height: 12, scale: 2, storage: Storage())
        let snapshot = try XCTUnwrap(PlatformBitmapSnapshot(image: image, size: CGSize(width: 10, height: 5), bytesPerRow: 96))
        XCTAssertEqual(snapshot.size, CGSize(width: 10, height: 5))
        XCTAssertEqual(snapshot.byteCount, 1152)
    }

    func testRejectsUnusableSizeStrideAndOverflow() {
        let image = PlatformImage(width: 10, height: 2, storage: Storage())
        XCTAssertNil(PlatformBitmapSnapshot(image: image, size: .zero, bytesPerRow: 64))
        XCTAssertNil(PlatformBitmapSnapshot(image: image, size: image.size, bytesPerRow: 0))
        XCTAssertNil(PlatformBitmapSnapshot(image: image, size: image.size, bytesPerRow: Int.max))
        for scale: CGFloat in [0, -.infinity, .infinity, .nan] {
            let invalid = PlatformImage(width: 1, height: 1, scale: scale, storage: Storage())
            XCTAssertNil(PlatformBitmapSnapshot(image: invalid, size: CGSize(width: 1, height: 1), bytesPerRow: 4))
        }
    }
}
