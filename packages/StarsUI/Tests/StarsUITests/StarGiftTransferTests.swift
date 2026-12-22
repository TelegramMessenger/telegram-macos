import XCTest
import SwiftSignalKit
import TelegramCore
@testable import StarsUI
import TelegramUtils

final class StarGiftTransferTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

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
}
