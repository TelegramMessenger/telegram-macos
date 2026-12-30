import EncryptionProvider
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class TopicReadTests: FolderTests {
    private func forum(_ flags: TelegramChannelFlags) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(6)), accessHash: .personal(1), title: "Club", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private var bot: TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), accessHash: .personal(1), firstName: "Guide", lastName: nil, username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func topic(_ transaction: Transaction, _ peer: Peer, _ id: Int64) -> MessageHistoryThreadData? {
        transaction.getMessageHistoryThreadInfo(peerId: peer.id, threadId: id)?.data.get(MessageHistoryThreadData.self)
    }

    private func add(_ transaction: Transaction, _ peer: Peer, _ id: Int32, in thread: Int64, flags: StoreMessageFlags = [.Incoming]) {
        _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: id, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: "Question", attributes: [], media: [])], location: .UpperHistoryBlock)
    }

    private func seed(_ transaction: Transaction, _ peer: Peer) {
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: PeerId(1), state: .init(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: []))
        transaction.updatePeersInternal([peer]) { $1 }
        transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        for (id, thread, unread) in [(Int32(12), Int64(7), Int32(5)), (13, 8, 1)] {
            add(transaction, peer, id, in: thread)
            let data = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: peer.id, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: 11, maxKnownMessageId: id, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            transaction.setMessageHistoryThreadInfo(peerId: peer.id, threadId: thread, info: StoredMessageHistoryThreadInfo(data))
        }
        transaction.resetIncomingReadStates([peer.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 11, maxOutgoingReadId: 0, maxKnownId: 13, count: 6, markedUnread: false)]])
        transaction.confirmSynchronizedIncomingReadState(peer.id)
    }

    private func afterUpdate(in peer: Peer, prepare: @escaping (Transaction) -> Void = { _ in }, _ update: @escaping (inout AccountMutableState) -> Void) throws -> (topics: [Int32?], list: Int32?, server: PeerReadStateSynchronizationOperation?) {
        let folder = root.appendingPathComponent(UUID().uuidString)
        let postbox = try XCTUnwrap(testPostbox(folder))
        let challenge = AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {})
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path + "/accounts", isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: challenge)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let start = AccountInitialState(state: .init(pts: 1, qts: 1, date: 1, seq: 1), peerIds: [], peerIdsRequiringLocalChatState: [], channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: [])
        var state = AccountMutableState(initialState: start, initialPeers: [:], initialReferencedReplyMessageIds: .init(), initialReferencedGeneralMessageIds: [], initialStoredMessages: [], initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: [])
        update(&state)
        let final = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        _ = awaited(accounts.transaction { _ in })
        _ = awaited(postbox.transaction { self.seed($0, peer) })
        let result = try XCTUnwrap(awaited(postbox.transaction { transaction in
            prepare(transaction)
            _ = replayFinalState(accountManager: accounts, postbox: postbox, accountPeerId: PeerId(1), mediaBox: postbox.mediaBox, encryptionProvider: PortableEncryptionProvider(), transaction: transaction, auxiliaryMethods: methods, finalState: final, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .unverifiedChannelReset)
            return ([7, 8].map { self.topic(transaction, peer, $0)?.incomingUnreadCount }, transaction.getIncomingReadStateSynchronizationOperation(peer.id))
        }))
        let counts = awaited(postbox.unreadMessageCountsView(items: [.peer(id: peer.id, handleThreads: true)]))
        return (result.0, counts?.count(for: .peer(id: peer.id, handleThreads: true)), result.1)
    }

    private func read(_ topic: Int64, upTo id: Int32, in peer: Peer) -> (inout AccountMutableState) -> Void {
        { $0.readThread(peerId: peer.id, threadId: topic, readMaxId: id, isIncoming: true, mainChannelMessage: nil) }
    }

    func testATopicWithMessagesNotLoadedYetIsReadToItsEnd() throws {
        let club = forum([.isForum]), after = try afterUpdate(in: club, read(7, upTo: 12, in: club))
        XCTAssertEqual(after.topics, [0, 1])
        XCTAssertEqual(after.list, 1)
        XCTAssertNil(after.server)
    }

    func testATopicOfABotIsRead() throws {
        let after = try afterUpdate(in: bot, read(7, upTo: 12, in: bot))
        XCTAssertEqual(after.topics, [0, 1])
        XCTAssertEqual(after.list, 1)
        XCTAssertNil(after.server)
    }

    func testAForumShownAsTabsOrAsOneChatAsksTheServerForItsCount() throws {
        let tabs = forum([.isForum, .displayForumAsTabs]), list = forum([.isForum])
        XCTAssertEqual(try afterUpdate(in: tabs, read(7, upTo: 12, in: tabs)).server, .Validate)
        let asOneChat: (Transaction) -> Void = { transaction in
            transaction.updatePeerCachedData(peerIds: [list.id]) { _, _ in CachedChannelData().withUpdatedViewForumAsMessages(.known(true)) }
        }
        XCTAssertEqual(try afterUpdate(in: list, prepare: asOneChat, read(7, upTo: 12, in: list)).server, .Validate)
    }

    func testARepeatedReadOrAWaitingPushAsksNothing() throws {
        let tabs = forum([.isForum, .displayForumAsTabs])
        XCTAssertNil(try afterUpdate(in: tabs, read(7, upTo: 11, in: tabs)).server)
        let waiting: (Transaction) -> Void = { _ = $0.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: tabs.id, namespace: Namespaces.Message.Cloud, id: 12), timestamp: 12)) }
        guard case .Push? = try afterUpdate(in: tabs, prepare: waiting, read(7, upTo: 12, in: tabs)).server else { return XCTFail("the push is gone") }
    }

    func testAChatReadToItsEndReadsItsTopics() throws {
        for (id, left, topics) in [(Int32(13), Int32(0), [Int32(0), 0]), (12, 1, [5, 1])] {
            for (peer, pts) in [(bot, Int32(1)), (bot, 2), (forum([.isForum]), 2)] as [(Peer, Int32)] {
                let after = try afterUpdate(in: peer) {
                    $0.resetIncomingReadState(groupId: .root, peerId: peer.id, namespace: Namespaces.Message.Cloud, maxIncomingReadId: id, count: left, pts: pts)
                }
                XCTAssertEqual(after.topics, topics, "\(peer.id) \(id) \(pts)")
            }
        }
    }

    private func know(_ transaction: Transaction, _ peer: Peer, of message: Int32, in thread: Int64, unread: Int32) {
        var data = topic(transaction, peer, thread)!
        (data.incomingUnreadCount, data.maxKnownMessageId) = (unread, message)
        transaction.setMessageHistoryThreadInfo(peerId: peer.id, threadId: thread, info: StoredMessageHistoryThreadInfo(data))
    }

    func testAReadUpToTheLastStoredMessageLeavesANewerOneUnread() throws {
        for (peer, unread, left) in [(bot, 2, 1), (bot, 6, 2), (forum([.isForum]), 2, 1), (forum([.isForum]), 6, 2)] as [(Peer, Int32, Int32)] {
            for closed in [nil, 12, Int32.max - 1] as [Int32?] {
                let after = try afterUpdate(in: peer, prepare: { transaction in
                    self.add(transaction, peer, 11, in: 7)
                    if let closed {
                        transaction.closeHistoryRange(peerId: peer.id, threadId: 7, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 11 ... closed)
                    }
                    let hole = transaction.getThreadIndexHole(peerId: peer.id, threadId: 7, namespace: Namespaces.Message.Cloud, containing: 12)
                    XCTAssertEqual(hole[.everywhere]?.contains(12) == true, closed == nil)
                    self.know(transaction, peer, of: 14, in: 7, unread: unread)
                }, read(7, upTo: 12, in: peer))
                XCTAssertEqual(after.topics, [left, 1], "\(peer.id) \(unread) \(closed ?? 0)")
                XCTAssertEqual(after.list, 2)
            }
        }
    }

    func testAReadUpToAnOutgoingMessageLeavesANewerIncomingOneUnread() throws {
        let answered: (Transaction) -> Void = { transaction in
            self.add(transaction, self.bot, 11, in: 7)
            self.add(transaction, self.bot, 14, in: 7, flags: [])
            self.know(transaction, self.bot, of: 16, in: 7, unread: 2)
        }
        XCTAssertEqual(try afterUpdate(in: bot, prepare: answered, read(7, upTo: 14, in: bot)).topics, [1, 1])
        let chat = try afterUpdate(in: bot, prepare: answered) {
            $0.resetIncomingReadState(groupId: .root, peerId: self.bot.id, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 14, count: 0, pts: 2)
        }
        XCTAssertEqual(chat.topics, [1, 0])
    }

    func testAnOlderReadOfTheChatLeavesNewerMessagesOfItsTopicsUnread() throws {
        for (peer, pts, local) in [(bot, 1, 11), (bot, 2, 11), (forum([.isForum]), 2, 11), (bot, 1, 15)] as [(Peer, Int32, Int32)] {
            let newer: (Transaction) -> Void = { transaction in
                self.add(transaction, peer, 11, in: 7)
                self.add(transaction, peer, 15, in: 8)
                self.know(transaction, peer, of: 14, in: 7, unread: 6)
                self.know(transaction, peer, of: 15, in: 8, unread: 2)
                transaction.resetIncomingReadStates([peer.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: local, maxOutgoingReadId: 0, maxKnownId: 15, count: 0, markedUnread: false)]])
            }
            let after = try afterUpdate(in: peer, prepare: newer) {
                $0.resetIncomingReadState(groupId: .root, peerId: peer.id, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 13, count: 0, pts: pts)
            }
            XCTAssertEqual(after.topics, [1, 1], "\(peer.id) \(pts) \(local)")
        }
    }
}
