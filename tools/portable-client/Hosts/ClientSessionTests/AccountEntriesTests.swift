import Postbox
import TelegramCore
import XCTest
@testable import ClientSession

final class AccountEntriesTests: XCTestCase {
    private func record(_ id: Int64, _ attributes: TelegramAccountRecordAttribute...) -> AccountRecord<TelegramAccountRecordAttribute> {
        AccountRecord(id: AccountRecordId(rawValue: id), attributes: attributes, temporarySessionId: nil)
    }

    func testLoggedOutRecordsAreSkippedAndTheRestFollowTheirOrder() {
        let entries = AccountEntry.available([
            record(1, .sortOrder(AccountSortOrderAttribute(order: 2))),
            record(2, .loggedOut(LoggedOutAccountAttribute()), .sortOrder(AccountSortOrderAttribute(order: 0))),
            record(4), record(3),
            record(5, .environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: 1))),
        ])
        XCTAssertEqual(entries.map(\.id.int64), [3, 4, 5, 1])
        XCTAssertEqual(entries.map(\.order), [0, 0, 1, 2])
        XCTAssertEqual(entries.filter(\.isTesting).map(\.id.int64), [5])
    }
}
