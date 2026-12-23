import Foundation
import TelegramMedia
import XCTest

final class FileQuarantineTests: XCTestCase {
    func testMarksADownloadedFile() throws {
        var url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("test".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        FileQuarantine.mark(url.path)
        url.removeAllCachedResourceValues()
        let properties = try XCTUnwrap(url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(properties["LSQuarantineAgentName"] as? String, "Telegram")
        XCTAssertEqual(properties["LSQuarantineType"] as? String, "LSQuarantineTypeOtherDownload")
        XCTAssertNotNil(properties["LSQuarantineTimeStamp"] as? Date)
    }
}
