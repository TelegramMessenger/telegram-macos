import XCTest
import SwiftSignalKit
import TelegramCore
@testable import StarsRules

final class StarGiftTransferTests: XCTestCase {
    func testTransferAndDetailsRemovalOnlySucceedAfterCompletion() {
        func outcomes<T>(_ signal: Signal<T, NoError>) -> [T] {
            var values: [T] = []
            _ = signal.start(next: { values.append($0) })
            return values
        }
        let pending = ValuePipe<Never>()
        XCTAssertEqual(outcomes(starGiftTransferOutcome(pending.signal() |> castError(TransferStarGiftError.self))), [])
        XCTAssertEqual(outcomes(starGiftTransferOutcome(.complete())), [.transferred])
        for error in [TransferStarGiftError.generic, .disallowedStarGift] {
            XCTAssertEqual(outcomes(starGiftTransferOutcome(.fail(error))), [.failed(error)])
        }
        XCTAssertEqual(outcomes(starGiftOriginalDetailsRemovalOutcome(pending.signal() |> castError(DropStarGiftOriginalDetailsError.self))), [])
        XCTAssertEqual(outcomes(starGiftOriginalDetailsRemovalOutcome(.complete())), [true])
        XCTAssertEqual(outcomes(starGiftOriginalDetailsRemovalOutcome(.fail(.generic))), [false])
    }

    func testFreeTransfersSkipThePaymentForm() {
        XCTAssertEqual([nil, 0, 25].map(starGiftTransferIsPrepaid), [true, true, false])
    }

    func testTheBlockchainTransferOpensWhenTheServersDateIsReached() {
        let exportDate: Int32 = 1_800_000_000
        XCTAssertFalse(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate - 1))
        XCTAssertTrue(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate))
        XCTAssertTrue(starGiftBlockchainTransferIsOpen(exportDate: exportDate, now: exportDate + 7200))
    }
}
