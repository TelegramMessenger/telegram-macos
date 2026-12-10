import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletStakingSessionTests: XCTestCase {
    func testOperationErrorKeepsCodesAndRequiredBalance() {
        let cases: [(WalletContext.StakingOperationError, String, Int?)] = [
            (.wallet(.authorizationCancelled), "cancelled", nil),
            (.wallet(.insufficientBalance(required: 1_050_000_000)), "insufficient", 1_050_000_000),
            (.wallet(.walletKeyMismatch), "keyMismatch", nil),
            (.wallet(.invalidAmount), "transfer", nil),
            (.staking(.amountTooSmall), "small", nil),
            (.staking(.depositsClosed), "closed", nil),
            (.staking(.halted), "halted", nil),
            (.staking(.disabled), "halted", nil),
            (.staking(.unavailable), "halted", nil),
            (.staking(.nothingStaked), "empty", nil),
            (.staking(.unreachable), "unreachable", nil),
            (.staking(.network), "network", nil),
            (.staking(.generic), "network", nil),
        ]
        for (error, code, required) in cases {
            let result = WalletStakingSession.operationError(error)
            XCTAssertEqual(result.0, code)
            XCTAssertEqual(result.1.asInt, required)
        }
    }
}
