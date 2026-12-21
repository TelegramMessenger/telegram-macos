import Foundation
import InputDataUI
import XCTest
@testable import PeerModerationUI
final class ReportAppActionsTests: XCTestCase {
    func testSponsoredReportKeepsTitleAndOptionOrder() {
        let first = Data([2, 1])
        let second = Data([0, 3])
        let report = complicatedReport(.init(title: "Report ad", options: [
            .init(text: "Spam", id: first),
            .init(text: "Misleading", id: second),
        ]))
        XCTAssertEqual(report, ComplicatedReport(subject: .list([
            .init(string: "Spam", id: first),
            .init(string: "Misleading", id: second),
        ]), title: "Report ad"))
    }
}
