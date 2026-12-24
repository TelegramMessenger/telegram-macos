import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomInviteLinkStoreTests: XCTestCase {
    func testARevokedLinkKeepsTheRevokedListNewestFirst() {
        func link(_ date: Int32) -> ExportedInvitation {
            .link(link: "https://t.me/+\(date)", title: nil, isPermanent: false, requestApproval: false, isRevoked: true, adminId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), date: date, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil)
        }
        var state = LoomAppDataInviteLinkStore.State.initial
        state.revokedList = [link(3), link(1)]
        let revoked = LoomAppDataInviteLinkStore.applying(.update(link(2)), to: state)
        XCTAssertEqual(revoked.revokedList?.map(\.date), [3, 2, 1])
    }
}
