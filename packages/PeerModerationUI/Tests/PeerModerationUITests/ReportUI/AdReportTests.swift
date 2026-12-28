import Foundation
import SwiftSignalKit
@testable import TelegramCore
import XCTest
@testable import PeerModerationUI

final class AdReportTests: XCTestCase {
    private let reasons = Signal<ReportAdMessageResult, ReportAdMessageError>.single(.options(title: "Report ad", options: [
        .init(text: "Spam", option: Data([2, 1])), .init(text: "Misleading", option: Data([0, 3])),
    ]))
    private var requested: [Data?] = []
    private var pages: [ComplicatedReport?] = []

    private func report(_ answers: Signal<ReportAdMessageResult, ReportAdMessageError>...) -> [AdReportEnd] {
        (requested, pages) = ([], [])
        var ends: [AdReportEnd] = []
        _ = adReport(title: "What is wrong?", request: { option in
            self.requested.append(option)
            return answers[self.requested.count - 1]
        }, show: { heading, first, choose in
            XCTAssertEqual(heading, "Report ad")
            self.pages.append(first)
            while case let .list(options)? = self.pages.last??.subject {
                let shown = self.pages.count
                _ = choose(options[options.count - 1]).start(next: { self.pages.append($0) })
                if self.pages.count == shown { break }
            }
        }, finished: { ends.append($0) }).start()
        XCTAssertEqual(requested.count, answers.count)
        return ends
    }

    func testReasonsKeepTheirOrderAndLeadToAnAcceptedReport() {
        let details = Signal<ReportAdMessageResult, ReportAdMessageError>.single(.options(title: "Details", options: [.init(text: "Prices", option: Data([7]))]))
        XCTAssertEqual(report(reasons, details, .single(.reported)), [.sent])
        XCTAssertEqual(requested, [nil, Data([0, 3]), Data([7])])
        XCTAssertEqual(pages, [
            .init(subject: .list([.init(string: "Spam", id: Data([2, 1])), .init(string: "Misleading", id: Data([0, 3]))]), title: "What is wrong?"),
            .init(subject: .list([.init(string: "Prices", id: Data([7]))]), title: "Misleading"),
            nil,
        ])
    }

    func testOnlyAnAcceptedReportIsShownAsSent() {
        XCTAssertEqual(report(.single(.reported)), [.alreadySent])
        for (answer, ends) in [(.single(.adsHidden), []), (.fail(.generic), [.refused]), (.fail(.premiumRequired), [.premiumRequired])] as [(Signal<ReportAdMessageResult, ReportAdMessageError>, [AdReportEnd])] {
            XCTAssertEqual(report(answer), ends)
            XCTAssertTrue(pages.isEmpty)
            XCTAssertEqual(report(reasons, answer), ends)
            XCTAssertEqual(pages.count, ends == [.refused] ? 1 : 2)
        }
    }
}
