import Foundation
import PasscodeCore
import XCTest
@testable import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletPasscodeAuthorizationTests: XCTestCase {
    func testAuthorizationWithoutAnAccountCancels() async throws {
        let request = WalletAuthorizationRequest(id: UUID(), namespace: "wallet-test", reason: "TON Connect", lifetime: .standard)
        do {
            let session = try await requestWalletPasscodeAuthorization(context: nil, request: request)
            session.invalidate()
            XCTFail("Expected cancellation without an account")
        } catch PasscodeError.cancelled {
        }
    }
}
