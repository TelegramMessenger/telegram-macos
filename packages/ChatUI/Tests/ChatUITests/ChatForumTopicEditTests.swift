import AppKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatUI

private struct LoadedForumTopicList: Codable {
    let validIndexBoundary: StoredPeerThreadCombinedState.Index?
}

extension ChatHistoryMediaModeTests {
    private func forumChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: .personal(1), title: "Forum", username: nil,
                        photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum],
                        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func topicData(title: String, icon: Int64?, messageId: Int32) -> MessageHistoryThreadData {
        MessageHistoryThreadData(creationDate: 1_800_000_000, isOwnedByMe: false, author: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77)),
                                 info: EngineMessageHistoryThread.Info(title: title, icon: icon, iconColor: 0x6FB9F0), incomingUnreadCount: 0,
                                 isMarkedUnread: false, maxIncomingReadId: messageId, maxKnownMessageId: messageId, maxOutgoingReadId: 0,
                                 isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
    }

    private func stored(_ data: MessageHistoryThreadData) -> StoredMessageHistoryThreadInfo? {
        CodableEntry(data).map {
            StoredMessageHistoryThreadInfo(data: $0, summary: .init(totalUnreadCount: data.incomingUnreadCount, isMarkedUnread: data.isMarkedUnread,
                                                                    mutedUntil: nil, maxOutgoingReadId: data.maxOutgoingReadId))
        }
    }

    private func run(_ postbox: Postbox, _ body: @escaping (Transaction) -> Void) {
        let done = expectation(description: "Postbox transaction")
        let disposable = postbox.transaction { body($0) }.start(completed: { done.fulfill() })
        wait(for: [done], timeout: 5)
        disposable.dispose()
    }

    func testABotsTopicIconEditReachesTheTopicListAndTheTopicHeader() throws {
        let context = try sharedCardAccount()
        let postbox = context.account.postbox
        let forum = forumChannel(4830)
        let threadId: Int64 = 5
        let oldIcon: Int64 = 5_368_324_170_671_202_286
        let newIcon: Int64 = 5_237_699_328_843_200_968
        run(postbox) { transaction in
            transaction.updatePeersInternal([forum], update: { _, updated in updated })
            let loaded = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
            if let data = CodableEntry(LoadedForumTopicList(validIndexBoundary: loaded)) {
                transaction.setPeerThreadCombinedState(peerId: forum.id, state: StoredPeerThreadCombinedState(data: data, validIndexBoundary: loaded))
            }
            let message = StoreMessage(id: MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 20), customStableId: nil, globallyUniqueId: nil,
                                       groupingKey: nil, threadId: threadId, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                       forwardInfo: nil, authorId: nil, text: "topic", attributes: [], media: [])
            _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: threadId,
                                                    info: self.stored(self.topicData(title: "Releases", icon: oldIcon, messageId: 20)))
        }

        var listIcons: [Int64?] = []
        var headerIcons: [Int64?] = []
        let listUpdated = expectation(description: "The topic list shows the new icon")
        let headerUpdated = expectation(description: "The topic header shows the new icon")
        let list = chatListViewForLocation(chatListLocation: .forum(peerId: forum.id), location: .Initial(50, nil), filter: nil, account: context.account)
            .start(next: { update in
                let icon = update.list.items.first { $0.id == .forum(threadId) }?.threadData?.info.icon
                listIcons.append(icon)
                if icon == newIcon { listUpdated.fulfill() }
            })
        let key: PostboxViewKey = .messageHistoryThreadInfo(peerId: forum.id, threadId: threadId)
        let header = postbox.combinedView(keys: [key]).start(next: { views in
            let icon = (views.views[key] as? MessageHistoryThreadInfoView)?.info?.data.get(MessageHistoryThreadData.self)?.info.icon
            headerIcons.append(icon)
            if icon == newIcon { headerUpdated.fulfill() }
        })
        defer {
            list.dispose()
            header.dispose()
        }

        run(postbox) { transaction in
            guard var data = transaction.getMessageHistoryThreadInfo(peerId: forum.id, threadId: threadId)?.data.get(MessageHistoryThreadData.self) else {
                return XCTFail("The topic has no stored info")
            }
            data.info = EngineMessageHistoryThread.Info(title: data.info.title, icon: newIcon, iconColor: data.info.iconColor)
            transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: threadId, info: self.stored(data))
        }
        wait(for: [listUpdated, headerUpdated], timeout: 5)
        XCTAssertEqual(listIcons.first, oldIcon)
        XCTAssertEqual(headerIcons.first, oldIcon)
    }

    func testADefaultTopicTabIconFollowsARenameOrRecolour() throws {
        let context = try sharedCardAccount()
        let images = ChatHeaderMonoforumImages(context: context, fallback: nil)
        func generated(_ id: Int64) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/topic", size: nil,
                              attributes: [], alternativeRepresentations: [])
        }
        let before = images.topic(generated(11), key: 5)
        let renamed = images.topic(generated(12), key: 5)
        XCTAssertNotEqual(before, renamed, "the tab's inline media is keyed by the topic's generated icon, so a renamed or recoloured topic gets a new one")
        XCTAssertEqual(images.topic(generated(11), key: 5), before)
        XCTAssertNotEqual(images.topic(generated(11), key: 6), before)
    }
}
