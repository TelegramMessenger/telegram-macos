import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerModerationUI

final class ReportFailureTests: XCTestCase {
    func testRefusedReportIsNotShownAsSent() {
        for error in [ReportContentError.generic, .messageIdRequired] {
            var sent: [Bool] = []
            var pages: [ComplicatedReport?] = []
            _ = complicatedReportPage(.fail(error), title: "Spam") { sent.append($0) }.start(next: { pages.append($0) })
            XCTAssertEqual(sent, [false])
            XCTAssertTrue(pages.isEmpty, "the page with the comment stays")
        }
    }
}
