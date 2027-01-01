import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatUI

struct LoadedForumTopicList: Codable {
    let validIndexBoundary: EngineTestStoredPeerThreadCombinedState.Index?
}

extension ChatHistoryMediaModeTests {
    func forumChannel(_ id: Int64) -> TelegramChannel {
        makeChatTestChannel(
            id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: .personal(1),
            title: "Forum", info: .group(.init(flags: [])), flags: [.isForum]
        )
    }

    func topicData(title: String, icon: Int64?, messageId: Int32) -> MessageHistoryThreadData {
        MessageHistoryThreadData(creationDate: 1_800_000_000, isOwnedByMe: false, author: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77)),
                                 info: EngineMessageHistoryThread.Info(title: title, icon: icon, iconColor: 0x6FB9F0), incomingUnreadCount: 0,
                                 isMarkedUnread: false, maxIncomingReadId: messageId, maxKnownMessageId: messageId, maxOutgoingReadId: 0,
                                 isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
    }

    func stored(_ data: MessageHistoryThreadData) -> EngineStoredMessageHistoryThreadInfo? {
        EngineCodableEntry(data).map {
            EngineStoredMessageHistoryThreadInfo(data: $0, summary: .init(totalUnreadCount: data.incomingUnreadCount, isMarkedUnread: data.isMarkedUnread,
                                                                    mutedUntil: nil, maxOutgoingReadId: data.maxOutgoingReadId))
        }
    }

    func run(_ database: EngineTestDatabase, _ body: @escaping (EngineTestTransaction) -> Void) {
        let done = expectation(description: "Database transaction")
        let disposable = database.transaction { body($0) }.start(completed: { done.fulfill() })
        wait(for: [done], timeout: 5)
        disposable.dispose()
    }

    func testABotsTopicIconEditReachesTheTopicListAndTheTopicHeader() throws {
        let context = try sharedCardAccount()
        let forum = forumChannel(4830)
        let threadId: Int64 = 5
        let oldIcon: Int64 = 5_368_324_170_671_202_286
        let newIcon: Int64 = 5_237_699_328_843_200_968
        run(context.account.postbox) { transaction in
            transaction.updatePeersInternal([forum], update: { _, updated in updated })
            let loaded = EngineTestStoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
            if let data = EngineCodableEntry(LoadedForumTopicList(validIndexBoundary: loaded)) {
                transaction.setPeerThreadCombinedState(peerId: forum.id, state: EngineTestStoredPeerThreadCombinedState(data: data, validIndexBoundary: loaded))
            }
            let message = EngineTestStoreMessage(id: EngineMessage.Id(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 20), customStableId: nil, globallyUniqueId: nil,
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
        let header = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: forum.id, threadId: threadId)).start(next: { info in
            let icon = info?.info.icon
            headerIcons.append(icon)
            if icon == newIcon { headerUpdated.fulfill() }
        })
        defer {
            list.dispose()
            header.dispose()
        }

        run(context.account.postbox) { transaction in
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

    func testADefaultTopicTabIconFollowsARenameOrRecolour() {
        let icon = { (title: String, color: Int32) in TopicIcon.file(title: title, iconColor: color).fileId }
        let before = icon("Forum", 0x6FB9F0)
        XCTAssertEqual(icon("Forum", 0x6FB9F0), before)
        XCTAssertNotEqual(icon("News", 0x6FB9F0), before, "the tab's picture is keyed by the topic's generated icon, so a renamed or recoloured topic gets a new one")
        XCTAssertNotEqual(icon("Forum", 0xFFD67E), before)
    }
}
