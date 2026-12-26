import AccountTestSupport
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

struct OfflineAccount {
    static let ownId = AccountFixture.ownId
    static let environment: Void = AccountFixture.environment

    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>

    static func open(at root: String, in test: XCTestCase) throws -> OfflineAccount {
        _ = environment
        let fixture = AccountFixture(at: root)
        let ready = test.expectation(description: "Open the account")
        var opened: Account?
        let signal = fixture.open(version: "AppWiringTests")
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { account in
            opened = account
            ready.fulfill()
        })
        test.wait(for: [ready], timeout: 30)
        disposable.dispose()
        return OfflineAccount(account: try XCTUnwrap(opened), manager: fixture.manager)
    }
}
