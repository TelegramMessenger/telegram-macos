import XCTest
import TelegramCore
@testable import HiddenChats

final class HiddenChatsAutologinGuardTests: XCTestCase {
    private let stubToken = "stub-token"
    private let link = "https://example.invalid/a"

    private func inject(_ link: String, _ token: String) -> String? {
        return link + "?t=" + token
    }

    private let hiddenPeer = EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(0), id: EnginePeer.Id.Id._internalFromInt64Value(1))

    func testUnloadedStateIsProtected() {
        XCTAssertTrue(HiddenChatsAutologinGuard.isProtected(nil))
    }

    func testNoHiddenChatsIsUnprotected() {
        XCTAssertFalse(HiddenChatsAutologinGuard.isProtected(HiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: nil)))
    }

    func testHiddenChatsAreProtected() {
        XCTAssertTrue(HiddenChatsAutologinGuard.isProtected(HiddenChatsVisibility(hiddenPeerIds: [hiddenPeer], privatePeerIds: nil)))
    }

    func testOpenPrivateSpaceIsProtected() {
        XCTAssertTrue(HiddenChatsAutologinGuard.isProtected(HiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: [])))
    }

    func testProtectedSuppressesTokenProviderAndInjection() {
        var tokenRequested = false
        var injected = false
        let result = HiddenChatsAutologinGuard.apply(to: link, isProtected: { true }, token: {
            tokenRequested = true
            return stubToken
        }, inject: { _, _ in
            injected = true
            return "x"
        })
        XCTAssertNil(result)
        XCTAssertFalse(tokenRequested)
        XCTAssertFalse(injected)
    }

    func testUnprotectedKeepsPreviousBehavior() {
        let result = HiddenChatsAutologinGuard.apply(to: link, isProtected: { false }, token: { stubToken }, inject: inject)
        XCTAssertEqual(result, link + "?t=" + stubToken)
    }

    func testMissingTokenOpensPlainLink() {
        let result = HiddenChatsAutologinGuard.apply(to: link, isProtected: { false }, token: { nil }, inject: inject)
        XCTAssertNil(result)
    }

    func testProtectionActivatedWhileTokenPendingSuppressesInjection() {
        var protected = false
        var injected = false
        let pending = expectation(description: "stub token")
        let result = HiddenChatsAutologinGuard.apply(to: link, isProtected: { protected }, token: {
            DispatchQueue.global().async {
                protected = true
                pending.fulfill()
            }
            wait(for: [pending], timeout: 2)
            return stubToken
        }, inject: { link, token in
            injected = true
            return link + token
        })
        XCTAssertNil(result)
        XCTAssertFalse(injected)
    }
}
