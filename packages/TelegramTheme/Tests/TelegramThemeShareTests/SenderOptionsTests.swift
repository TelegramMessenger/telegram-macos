import Foundation
import TelegramThemeShare
import XCTest

final class SenderOptionsTests: XCTestCase {
    func testSenderOptionsPreserveOrderWithoutDuplicates() {
        let video = URL(fileURLWithPath: "/video.mp4")
        let document = URL(fileURLWithPath: "/document.pdf")
        XCTAssertEqual(takeSenderOptions(for: []), [.file])
        XCTAssertEqual(takeSenderOptions(for: [video, video]), [.media])
        XCTAssertEqual(takeSenderOptions(for: [video, document, video]), [.media, .file])
        XCTAssertEqual(takeSenderOptions(for: [document, video, document]), [.file, .media])
    }
}
