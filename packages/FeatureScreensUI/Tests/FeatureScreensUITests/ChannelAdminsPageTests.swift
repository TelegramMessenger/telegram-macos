import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class ChannelAdminsPageTests: XCTestCase {
    func testRemovingASecondAdminKeepsTheFirstRemovalRunning() throws {
        func peer(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }
        let page = try XCTUnwrap(ChannelAdminsPage(LoomScreenArguments(account: FeatureTestAccountContext(), native: ["peerId": peer(1)])))
        var cancelled: [Int64] = []
        for admin: Int64 in [2, 3] { page.removals.set(ActionDisposable { cancelled.append(admin) }, forKey: peer(admin)) }
        XCTAssertEqual(cancelled, [])
    }
}
