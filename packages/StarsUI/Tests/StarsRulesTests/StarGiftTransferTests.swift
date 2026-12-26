import XCTest
import SwiftSignalKit
import TelegramCore
@testable import StarsRules

final class StarGiftTransferTests: XCTestCase {
    private func outcomes(_ transfer: Signal<Never, TransferStarGiftError>) -> [StarGiftTransferOutcome] {
        var values: [StarGiftTransferOutcome] = []
        _ = starGiftTransferOutcome(transfer).start(next: { values.append($0) })
        return values
    }

    func testSuccessIsReportedOnlyAfterTheTransferCompletes() {
        let pending = ValuePipe<Never>()
        XCTAssertEqual(outcomes(pending.signal() |> castError(TransferStarGiftError.self)), [])
        XCTAssertEqual(outcomes(.complete()), [.transferred])
    }

    func testFailedTransferIsReportedAsFailure() {
        XCTAssertEqual(outcomes(.fail(.generic)), [.failed(.generic)])
        XCTAssertEqual(outcomes(.fail(.disallowedStarGift)), [.failed(.disallowedStarGift)])
    }

    func testOriginalDetailsAreRemovedOnlyAfterThePaymentCompletes() {
        func outcomes(_ removal: Signal<Never, DropStarGiftOriginalDetailsError>) -> [Bool] {
            var values: [Bool] = []
            _ = starGiftOriginalDetailsRemovalOutcome(removal).start(next: { values.append($0) })
            return values
        }
        let pending = ValuePipe<Never>()
        XCTAssertEqual(outcomes(pending.signal() |> castError(DropStarGiftOriginalDetailsError.self)), [])
        XCTAssertEqual(outcomes(.complete()), [true])
        XCTAssertEqual(outcomes(.fail(.generic)), [false])
    }

    func testFreeTransfersSkipThePaymentForm() {
        XCTAssertTrue(starGiftTransferIsPrepaid(nil))
        XCTAssertTrue(starGiftTransferIsPrepaid(0))
        XCTAssertFalse(starGiftTransferIsPrepaid(25))
    }

    func testTheBlockchainTransferOpensWhenTheServersDateIsReached() {
        let exportDate: Int32 = 1_800_000_000
        XCTAssertFalse(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate - 1))
        XCTAssertTrue(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate))
        XCTAssertTrue(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate + 7200))
    }
}
