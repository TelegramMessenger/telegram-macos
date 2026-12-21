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

    func testFreeTransfersSkipThePaymentForm() {
        XCTAssertTrue(starGiftTransferIsPrepaid(nil))
        XCTAssertTrue(starGiftTransferIsPrepaid(0))
        XCTAssertFalse(starGiftTransferIsPrepaid(25))
    }
}
