import Foundation
import XCTest
@testable import AssistantStudio

final class DesignReviewImageMetricsTests: XCTestCase {
    func testSolidRGBAAndRGBImagesAreBlank() {
        let width = 48
        let height = 48
        var rgba = Data(count: width * height * 4)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            rgba[i] = 10
            rgba[i + 1] = 20
            rgba[i + 2] = 30
            rgba[i + 3] = 255
        }
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: width * 4, bytesPerPixel: 4, compareRange: 0..<4, pixels: rgba))

        let rgb = Data(repeating: 42, count: width * height * 3)
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: width * 3, bytesPerPixel: 3, compareRange: 0..<3, pixels: rgb))
    }

    func testSingleDifferingSamplePointIsNotBlank() {
        let width = 48
        let height = 48
        var rgba = Data(repeating: 128, count: width * height * 4)
        let x = (2 * 5 + 1) * width / (2 * DesignReviewBlankGrid.steps)
        let y = (2 * 7 + 1) * height / (2 * DesignReviewBlankGrid.steps)
        rgba[y * width * 4 + x * 4 + 1] = 129
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: width * 4, bytesPerPixel: 4, compareRange: 0..<4, pixels: rgba))
    }

    func testPaddingBytesAndRowStrideAreHandled() {
        let width = 24
        let height = 24
        let bytesPerRow = width * 4 + 16
        var pixels = Data(count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let base = y * bytesPerRow + x * 4
                pixels[base] = 11
                pixels[base + 1] = 22
                pixels[base + 2] = 33
                pixels[base + 3] = UInt8((x + y) % 255)
            }
        }
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: bytesPerRow, bytesPerPixel: 4, compareRange: 0..<3, pixels: pixels))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: bytesPerRow, bytesPerPixel: 4, compareRange: 0..<4, pixels: pixels))

        var skipFirst = Data(count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let base = y * bytesPerRow + x * 4
                skipFirst[base] = UInt8((x * 3 + y) % 255)
                skipFirst[base + 1] = 44
                skipFirst[base + 2] = 55
                skipFirst[base + 3] = 66
            }
        }
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: bytesPerRow, bytesPerPixel: 4, compareRange: 1..<4, pixels: skipFirst))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: bytesPerRow, bytesPerPixel: 4, compareRange: 0..<4, pixels: skipFirst))

        let unpaddedLength = (height - 1) * bytesPerRow + width * 4
        let unpadded = pixels.prefix(unpaddedLength)
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: bytesPerRow, bytesPerPixel: 4, compareRange: 0..<3, pixels: Data(unpadded)))

        var rgba16 = Data(count: width * height * 8)
        for i in stride(from: 0, to: rgba16.count, by: 8) {
            rgba16[i] = 0x12
            rgba16[i + 1] = 0x34
            rgba16[i + 2] = 0x56
            rgba16[i + 3] = 0x78
            rgba16[i + 4] = 0x9A
            rgba16[i + 5] = 0xBC
            rgba16[i + 6] = UInt8((i / 8) % 255)
            rgba16[i + 7] = UInt8(((i / 8) * 7) % 255)
        }
        XCTAssertTrue(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: width * 8, bytesPerPixel: 8, compareRange: 0..<6, pixels: rgba16))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: width, height: height, bytesPerRow: width * 8, bytesPerPixel: 8, compareRange: 0..<7, pixels: rgba16))
    }

    func testInvalidBuffersReturnFalse() {
        let data = Data(repeating: 0, count: 64)
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 0, height: 4, bytesPerRow: 16, bytesPerPixel: 4, compareRange: 0..<4, pixels: data))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 4, height: 0, bytesPerRow: 16, bytesPerPixel: 4, compareRange: 0..<4, pixels: data))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 4, height: 4, bytesPerRow: 12, bytesPerPixel: 4, compareRange: 0..<4, pixels: data))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 4, height: 5, bytesPerRow: 16, bytesPerPixel: 4, compareRange: 0..<4, pixels: data))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 4, height: 4, bytesPerRow: 16, bytesPerPixel: 4, compareRange: 0..<0, pixels: data))
        XCTAssertFalse(DesignReviewBlankGrid.isBlank(width: 4, height: 4, bytesPerRow: 16, bytesPerPixel: 4, compareRange: 0..<5, pixels: data))
    }

    func testStudioFileImagesPolicyValidatesPathsAndSizes() {
        let dir = URL(fileURLWithPath: "/tmp/studio-renders")
        XCTAssertTrue(StudioFileImagesPolicy.handles("studio-file:/tmp/studio-renders/shot.png"))
        XCTAssertFalse(StudioFileImagesPolicy.handles("other:/tmp/studio-renders/shot.png"))

        let valid = StudioFileImagesPolicy.resolvedPNGURL(for: "studio-file:/tmp/studio-renders/shot.png", in: dir)
        XCTAssertEqual(valid?.path, "/tmp/studio-renders/shot.png")
        XCTAssertNil(StudioFileImagesPolicy.resolvedPNGURL(for: "studio-file:/tmp/studio-renders/../other.png", in: dir))
        XCTAssertNil(StudioFileImagesPolicy.resolvedPNGURL(for: "studio-file:/tmp/studio-renders/sub/shot.png", in: dir))
        XCTAssertNil(StudioFileImagesPolicy.resolvedPNGURL(for: "studio-file:/tmp/studio-renders/shot.jpg", in: dir))
        XCTAssertNil(StudioFileImagesPolicy.resolvedPNGURL(for: "/tmp/studio-renders/shot.png", in: dir))

        XCTAssertFalse(StudioFileImagesPolicy.isAllowedFileSize(0))
        XCTAssertTrue(StudioFileImagesPolicy.isAllowedFileSize(1))
        XCTAssertTrue(StudioFileImagesPolicy.isAllowedFileSize(8 * 1024 * 1024))
        XCTAssertFalse(StudioFileImagesPolicy.isAllowedFileSize(8 * 1024 * 1024 + 1))
    }
}
