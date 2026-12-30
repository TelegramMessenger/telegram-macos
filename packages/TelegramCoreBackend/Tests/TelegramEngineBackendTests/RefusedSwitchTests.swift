@_spi(Testing) import AccountTestSupport
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

private final class RefusingServer: OfflineServer {
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        func words(_ values: UInt32...) -> Data { values.withUnsafeBytes { Data($0) } }
        let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0), none = words(0x1cb5c415, 0)
        if request.payload.range(of: words(0x8736a09)) != nil {
            let full = words(0xc4c4dd40, 0, 0, 7, 0, 0, 0, 0, 0, 0x2331b22d, 0, 0, 0x99622c0c, 0) + none + words(0)
            request.completed(.success(.init(result: request.parse(words(0xe5d7d19c) + full + none + none)!, info: info)))
        } else if request.payload.range(of: words(0x57f17692)) != nil {
            request.completed(.success(.init(result: request.parse(words(0x4fcba9c8, 1, 0x1cb5c415, 1, 0x77b15d1c, 0x2dd14edc, 2, 19, 0, 1, 0, 0, 0, 0, 0))!, info: info)))
        } else {
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "CHAT_ADMIN_REQUIRED"), info: info)))
        }
        return EmptyDisposable
    }
}

final class RefusedSwitchTests: XCTestCase {
    private let chat = PickerPeers.channel(7, "Group", group: true)

    private func assertRefused(_ request: LoomWriteRequest?, info: TelegramChannelInfo? = nil) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let channel = TelegramChannel(id: chat.id, accessHash: .genericPublic(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info ?? chat.info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let account = try OfflineAccount.open(at: root.path, server: RefusingServer()) { $0.updatePeersInternal([channel]) { $1 } }.account
        let backend = LoomAppDataAccountBackend(engine: TelegramEngine(account: account), hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        let answered = expectation(description: "answered")
        backend.write(try XCTUnwrap(request), LoomCall(token: .init {
            if case .failure = $0 {} else { XCTFail("The refusal was answered as done") }
            answered.fulfill()
        }) { _, _ in })
        wait(for: [answered], timeout: 15)
    }

    func testARefusedAntiSpamSwitchFails() throws {
        try assertRefused(LoomWriteRequest(.toggleAntispam, [.string(String(chat.id.toInt64())), true]))
        try assertRefused(LoomWriteRequest(.setForum, [.string(String(chat.id.toInt64())), true, true, false]))
        try assertRefused(LoomWriteRequest(.setSignatures, [.string(String(chat.id.toInt64())), true, false]), info: .broadcast(.init(flags: [])))
    }

    func testARefusedRemovalOfAnArchivedStickerPackFails() throws {
        try assertRefused(LoomWriteRequest(.removeArchivedStickerPack, ["stickers", "19"]))
    }
}
