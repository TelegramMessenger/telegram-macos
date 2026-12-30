import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore

public struct PrivateChats {
    public let engine: TelegramEngine, manager: OfflineAccount.Manager
    public let open: EngineRawMessage, locked: EngineRawMessage
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    public init() throws {
        let ids = (2 ... 3).map { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)) }
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: LocalFileMediaResource(fileId: 1, size: 4), progressiveSizes: [], immediateThumbnailData: nil),
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        var messages: [EngineRawMessage] = []
        let opened = try OfflineAccount.open(at: root.path) { transaction in
            transaction.updatePeersInternal(ids.map {
                TelegramUser(id: $0, accessHash: .personal(1), firstName: "Friend", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            }) { $1 }
            transaction.updatePeerCachedData(peerIds: Set(ids)) { id, _ in CachedUserData().withUpdatedFlags(id == ids[1] ? .copyProtectionEnabled : []) }
            _ = transaction.addMessages(ids.map {
                EngineTestStoreMessage(id: EngineMessage.Id(peerId: $0, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: $0, text: "Photo", attributes: [], media: [photo])
            }, location: .UpperHistoryBlock)
            messages = ids.compactMap { transaction.getMessage(EngineMessage.Id(peerId: $0, namespace: Namespaces.Message.Cloud, id: 1)) }
        }
        (engine, manager) = (TelegramEngine(account: opened.account), opened.manager)
        guard messages.count == 2 else { throw OfflineAccount.NotOpened() }
        (open, locked) = (messages[0], messages[1])
    }

    public func value<T>(_ signal: Signal<T, NoError>) throws -> T { try OfflineAccount.first(signal) }
    public func close() { try? FileManager.default.removeItem(at: root) }
}
