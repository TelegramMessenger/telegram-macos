import AccountTestSupport
import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

/// Refuses `channels.toggleAntiSpam`, and then tells of the channel that the switch is off.
private final class RefusingServer: OfflineServer {
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        func words(_ values: UInt32...) -> Data { values.withUnsafeBytes { Data($0) } }
        let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0), none = words(0x1cb5c415, 0)
        if request.payload.range(of: words(0x8736a09)) != nil {
            let full = words(0xc4c4dd40, 0, 0, 7, 0, 0, 0, 0, 0, 0x2331b22d, 0, 0, 0x99622c0c, 0) + none + words(0)
            request.completed(.success(.init(result: request.parse(words(0xe5d7d19c) + full + none + none)!, info: info)))
        } else {
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "CHAT_ADMIN_REQUIRED"), info: info)))
        }
        return EmptyDisposable
    }
}

final class RefusedSwitchTests: XCTestCase {
    func testARefusedAntiSpamSwitchFails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let chat = PickerPeers.channel(7, "Group", group: true)
        let channel = TelegramChannel(id: chat.id, accessHash: .genericPublic(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: chat.info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let account = try OfflineAccount.open(at: root.path, server: RefusingServer()) { $0.updatePeersInternal([channel]) { $1 } }.account
        let backend = LoomAppDataAccountBackend(engine: TelegramEngine(account: account), hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        let answered = expectation(description: "answered")
        var refused = false
        backend.write(try XCTUnwrap(LoomWriteRequest(.toggleAntispam, [.string(String(chat.id.toInt64())), true])), LoomCall(token: .init {
            if case .failure = $0 { refused = true }
            answered.fulfill()
        }) { _, _ in })
        wait(for: [answered], timeout: 15)
        XCTAssertTrue(refused)
    }
}
