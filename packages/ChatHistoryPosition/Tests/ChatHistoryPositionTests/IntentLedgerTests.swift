import XCTest
@testable import ChatHistoryPosition

final class IntentLedgerTests: XCTestCase {
    func testSingleIntentsRespectConsumptionAndMintingAcrossBatches() {
        var ledger = IntentLedger()
        let first = Intent(id: ledger.mintIntent(), kind: .goDown)
        XCTAssertEqual(ledger.admit([first]), [first])
        XCTAssertEqual(ledger.admit([first]), [])
        let third = Intent(id: IntentId(raw: 3), kind: .reselect)
        let fifth = Intent(id: IntentId(raw: 5), kind: .toOldest(animated: true))
        XCTAssertEqual(ledger.admit([fifth, first, third, fifth]), [third, fifth])
        XCTAssertEqual(ledger.admit([third]), [])
        XCTAssertEqual(ledger.admit([]), [])
        let ninth = Intent(id: IntentId(raw: 9), kind: .jump(Jump(target: .loaded(RowKey(42)), animated: false)))
        XCTAssertEqual(ledger.admit([ninth]), [ninth])
        XCTAssertEqual(ledger.admit([fifth, ninth]), [])
        XCTAssertEqual(ledger.mintIntent(), IntentId(raw: 10))
    }
}
