import Foundation
import XCTest
@testable import ChatHistoryModel

final class SenderPreviewTests: XCTestCase {
    func testOnlyPreviewableFilesWithinTheDecoderLimitAreRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data([1, 2, 3])
        try bytes.write(to: url)
        func preview(_ mime: String) -> Data? { Sender.previewData(for: mime, path: url.path) }
        XCTAssertNil(preview("application/zip"))
        XCTAssertEqual(preview("image/webp"), bytes)
        XCTAssertEqual(preview("application/pdf"), bytes)
        let file = try FileHandle(forWritingTo: url)
        file.truncateFile(atOffset: 64 * 1024 * 1024 + 1)
        file.closeFile()
        XCTAssertNil(preview("image/jpeg"))
        XCTAssertNil(preview("application/pdf"))
    }
}
