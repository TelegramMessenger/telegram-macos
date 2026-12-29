@_spi(Testing) import AccountTestSupport
import Foundation
@testable import InputDataUI
import NetworkPrimitives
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
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(7))
        let user = TelegramUser(id: id, accessHash: .personal(1), firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let message = EngineMessage.Id(peerId: id, namespace: Namespaces.Message.Cloud, id: 67)
        let account = try OfflineAccount.open(at: root.path, server: RefusingServer()) {
            $0.updatePeersInternal([user]) { $1 }
            $0.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedWallpaper(.color(1)) }
            _ = $0.addMessages([.init(id: message, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id, text: "", attributes: [], media: [TelegramMediaAction(action: .setChatWallpaper(wallpaper: .color(2), forBoth: false))])], location: .UpperHistoryBlock)
        }.account
        let engine = TelegramEngine(account: account)
        let read = engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
        for source in [nil, (id: message, settings: WallpaperSettings(colors: [2]))] {
            let done = expectation(description: "refused and read")
            let request = engine.changeChatWallpaper(peerId: id, wallpaper: .color(2), forBoth: false, from: source).start(error: { _ in
                _ = read.start(next: { XCTAssertEqual(($0 as? CachedUserData)?.wallpaper, .color(1)); done.fulfill() })
            })
            wait(for: [done], timeout: 15)
            request.dispose()
        }
    }
}
