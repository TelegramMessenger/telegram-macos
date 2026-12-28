import Foundation
import TelegramThemeShare
import XCTest

final class SenderOptionsTests: XCTestCase {
    func testSenderOptionsPreserveOrderWithoutDuplicates() throws {
        #if !os(macOS)
        let types = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("mp4:video/mp4\npdf:application/pdf".utf8).write(to: types)
        setMimeTypesFileURL(types)
        defer {
            setMimeTypesFileURL(nil)
            try? FileManager.default.removeItem(at: types)
        }
        #endif
        let video = URL(fileURLWithPath: "/video.mp4")
        let document = URL(fileURLWithPath: "/document.pdf")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(takeSenderOptions(for: [folder, video]), [.file, .media])
        XCTAssertEqual(takeSenderOptions(for: []), [.file])
        XCTAssertEqual(takeSenderOptions(for: [video, video]), [.media])
        XCTAssertEqual(takeSenderOptions(for: [video, document, video]), [.media, .file])
        XCTAssertEqual(takeSenderOptions(for: [document, video, document]), [.file, .media])
    }
}
