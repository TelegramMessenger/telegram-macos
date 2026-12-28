import AccountTestSupport
import Foundation
@testable import InputDataUI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

private final class RefusingServer: OfflineServer {
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "REFUSED"), info: .init(timestamp: 0, networkType: 0, duration: 0))))
        return EmptyDisposable
    }
}

final class ChatWallpaperRequestTests: XCTestCase {
    func testARefusedWallpaperIsTakenBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let user = TelegramUser(id: id, accessHash: .personal(1), firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let account = try OfflineAccount.open(at: root.path, server: RefusingServer()) {
            $0.updatePeersInternal([user]) { $1 }
            $0.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedWallpaper(.color(1)) }
        }.account
        let engine = TelegramEngine(account: account), done = expectation(description: "refused and read")
        var shown: TelegramWallpaper?
        let read = engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
        let request = engine.changeChatWallpaper(peerId: id, wallpaper: .color(2), forBoth: false).start(error: { _ in
            _ = read.start(next: { shown = ($0 as? CachedUserData)?.wallpaper; done.fulfill() })
        })
        wait(for: [done], timeout: 15)
        request.dispose()
        XCTAssertEqual(shown, .color(1))
    }
}
