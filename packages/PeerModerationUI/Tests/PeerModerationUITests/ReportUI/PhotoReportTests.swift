import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerModerationUI

final class PhotoReportTests: XCTestCase {
    private var sent: [String] = []
    private var changes = 0

    private func pages(_ option: Value, current: Int64?) -> [ComplicatedReport?]? {
        (sent, changes) = ([], 0)
        let report = photoReport(7, current: .single(current), send: { reason, comment in
            self.sent.append("\(reason) \(comment)")
            return .complete()
        }, changed: { self.changes += 1 })
        var pages: [ComplicatedReport?] = []
        guard let answer = report(option) else { return nil }
        _ = answer.start(next: { pages.append($0) })
        return pages
    }

    func testTheCurrentPhotoIsReportedWithItsReasonAndComment() {
        XCTAssertEqual(pages(["id": "drugs", "text": "stolen"], current: 7), [nil])
        XCTAssertEqual(sent, ["illegalDrugs stolen"])
        XCTAssertEqual(changes, 0)
        XCTAssertNil(pages(["id": "unknown", "text": ""], current: 7))
    }

    func testAPhotoThatChangedMeanwhileIsNotReported() {
        for current in [8, nil] as [Int64?] {
            XCTAssertEqual(pages(["id": "spam", "text": ""], current: current), [nil])
            XCTAssertEqual(sent, [])
            XCTAssertEqual(changes, 1)
        }
    }
}
