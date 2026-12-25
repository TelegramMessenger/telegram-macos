import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomChannelAdminStoreTests: XCTestCase {
    func testRemovingASecondAdminKeepsTheFirstRemovalRunning() {
        func peer(_ id: Int64) -> PeerId {
            PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        }
        let store = LoomAppDataChannelAdminStore()
        var cancelled: [Int64] = []
        for admin: Int64 in [2, 3] {
            store.setRemoval(ActionDisposable { cancelled.append(admin) }, peerId: peer(1), adminId: peer(admin))
        }
        XCTAssertEqual(cancelled, [])
    }
}
