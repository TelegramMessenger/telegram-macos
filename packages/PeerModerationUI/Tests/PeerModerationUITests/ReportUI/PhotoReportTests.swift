import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerModerationUI

final class PhotoReportTests: XCTestCase {
    func testEachReasonAsksForACommentAndIsSentOnce() throws {
        let reasons: [ReportReason] = [.spam, .fake, .violence, .childAbuse, .porno, .copyright, .illegalDrugs, .personalDetails, .custom]
        var sent: [(reason: ReportReason, comment: String)] = []
        let report = photoReport { reason, comment in
            sent.append((reason, comment))
            return .complete()
        }
        guard case let .list(choices) = report.first.subject else { return XCTFail("the reasons come first") }
        XCTAssertEqual(choices.count, reasons.count)

        for (choice, reason) in zip(choices, reasons) {
            sent = []
            var pages: [ComplicatedReport?] = []
            _ = report.next(choice).start(next: { pages.append($0) })
            guard case let .comment(optional, id)? = pages.first??.subject else { return XCTFail("a comment follows") }
            XCTAssertTrue(optional)
            XCTAssertEqual(pages.first??.title, choice.string)
            XCTAssertTrue(sent.isEmpty)

            _ = report.next(.init(string: "stolen picture", id: id)).start(next: { pages.append($0) })
            XCTAssertEqual(sent.map(\.reason), [reason])
            XCTAssertEqual(sent.map(\.comment), ["stolen picture"])
            XCTAssertEqual(pages.count, 2)
            XCTAssertNil(try XCTUnwrap(pages.last), "the page closes")
        }
    }
}
