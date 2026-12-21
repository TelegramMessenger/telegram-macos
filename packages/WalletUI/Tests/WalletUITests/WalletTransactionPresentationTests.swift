import XCTest
import Foundation
import LoomCore
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletTransactionPresentationTests: WalletUITestCase {
    override func setUp() {
        super.setUp()
        applyMacEnglishStrings()
    }

    override func tearDown() {
        applyMacEnglishStrings([:])
        super.tearDown()
    }

    func testTransactionDateNamesEveryMonth() {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .short
        let presentation = WalletHomeTestRow()
        for (index, month) in months.enumerated() {
            let day = index * 2 + 1
            let date = calendar.date(from: DateComponents(year: 2026, month: index + 1, day: day, hour: 9, minute: 5))!
            let fields = presentation.resolve([
                "peer": .record(["kind": .string("user"), "name": .string(""), "avatar": .string("peer:1")]),
                "direction": .string("incoming"), "rawAmount": .int(1), "decimal": .string("."), "grouping": .string(","),
                "timestamp": .int(Int(date.timeIntervalSince1970)),
            ])
            XCTAssertEqual(fields?["date"]?.text, "\(month) \(day) at \(time.string(from: date))")
        }
    }
}
