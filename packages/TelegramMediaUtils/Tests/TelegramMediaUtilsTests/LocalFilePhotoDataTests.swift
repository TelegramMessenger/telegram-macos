import Foundation
import TGUIKit
import XCTest
@testable import TelegramMediaImages
@testable import TelegramMediaUtils

final class LocalFilePhotoDataTests: XCTestCase {
    func testCompletedPhotoWithoutPixelsDoesNotReplaceThePreview() {
        let size = CGSize(width: 30, height: 30)
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: .init())
        let missing = ImageRenderData(nil, nil, true)
        let undecodable = ImageRenderData(Data(), Data(), true)
        for data in [missing, undecodable] {
            XCTAssertNil(drawChatMessagePhoto(arguments: arguments, data: data, scale: 1))
            XCTAssertNil(drawChatMessagePhotoThumbnail(arguments: arguments, data: data, scale: 1))
        }
    }

    private func withPhoto(_ body: (String, Data) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("photo").path
        let data = Data(repeating: 0x59, count: 1_048_576)
        try data.write(to: URL(fileURLWithPath: path))
        try body(path, data)
    }

    func testThumbnailAndFullSizeShareFileBytes() throws {
        try withPhoto { path, expected in
            let result = localFilePhotoData(path: path, justThumbail: true)
            let thumbnail = try XCTUnwrap(result.thumbnail)
            let fullSize = try XCTUnwrap(result.fullSize)
            XCTAssertEqual(thumbnail, expected)
            XCTAssertEqual(fullSize, expected)
            thumbnail.withUnsafeBytes { thumbnailBytes in
                fullSize.withUnsafeBytes { fullSizeBytes in
                    XCTAssertEqual(thumbnailBytes.baseAddress, fullSizeBytes.baseAddress)
                }
            }
        }
    }

    func testFullSizeOnlyKeepsThumbnailEmpty() throws {
        try withPhoto { path, expected in
            let result = localFilePhotoData(path: path, justThumbail: false)
            XCTAssertNil(result.thumbnail)
            XCTAssertEqual(result.fullSize, expected)
        }
    }

    func testMissingFileKeepsBothOutputsEmpty() {
        let result = localFilePhotoData(path: "/private/tmp/\(UUID().uuidString)/missing", justThumbail: true)
        XCTAssertNil(result.thumbnail)
        XCTAssertNil(result.fullSize)
    }

    func testMutatingThumbnailDoesNotChangeFullSize() throws {
        try withPhoto { path, expected in
            let result = localFilePhotoData(path: path, justThumbail: true)
            var thumbnail = try XCTUnwrap(result.thumbnail)
            thumbnail[0] = 0x17
            XCTAssertEqual(result.fullSize, expected)
            XCTAssertEqual(thumbnail[0], 0x17)
        }
    }
}
