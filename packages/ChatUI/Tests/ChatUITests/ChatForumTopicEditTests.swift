import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit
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

    func testSearchJumpsToMissingAndPartiallyLoadedTopicMessages() throws {
        let context = try sharedCardAccount()
        let window = Window(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        let previousWindow = context.playbackWindow
        context.playbackWindow = window
        defer { context.playbackWindow = previousWindow }

        for threadId: Int64 in [1, 7] {
            let forum = forumChannel(4900 + threadId)
            let topic = ChatReplyThreadMessage(peerId: forum.id, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true,
                                               isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil,
                                               unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
            let location = ChatLocation.thread(topic)
            let id = MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 45)
            let result = Message(stableId: .max, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId,
                                 timestamp: 1_800_000_045, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                 author: nil, text: "match", attributes: [], media: [], peers: SimpleDictionary([forum.id: forum]),
                                 associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            run(context.account.postbox) { tx in
                tx.updatePeersInternal([forum], update: { _, peer in peer })
                let messages = (70 ... 105).map { (n: Int32) in
                    StoreMessage(id: MessageId(peerId: forum.id, namespace: id.namespace, id: n), customStableId: nil, globallyUniqueId: nil,
                                 groupingKey: nil, threadId: threadId, timestamp: 1_800_000_000 + n, flags: [.Incoming], tags: [], globalTags: [],
                                 localTags: [], forwardInfo: nil, authorId: nil, text: "later", attributes: [], media: [])
                }
                _ = tx.addMessages(messages, location: .UpperHistoryBlock)
                tx.removeHole(peerId: forum.id, threadId: threadId, namespace: id.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
                XCTAssertNil(tx.getMessage(id))
            }

            let controller = ChatController(context: context, chatLocation: location, mode: .thread(mode: .topic(origin: topic.effectiveTopId)))
            controller.installFocusActions()
            for cached in [false, true] {
                if cached {
                    run(context.account.postbox) { tx in
                        XCTAssertNotNil(tx.getMessage(id))
                        tx.addHole(peerId: forum.id, threadId: threadId, namespace: id.namespace, space: .everywhere, range: 61 ... 69)
                    }
                }
                let previous = controller.locationValue?.id
                let jumped = expectation(description: "Topic \(threadId), cached \(cached)")
                let jump = (controller.location.get() |> filter { $0.id != previous } |> take(1)).start(next: { _ in jumped.fulfill() })
                let state: TableScrollState = .center(id: 0, innerId: nil, animated: cached, focus: .init(focus: true), inset: 0)
                controller.chatInteraction.focusMessageId(nil, .init(searchMessage: cached ? result.withUpdatedText("stale") : result), state)
                wait(for: [jumped], timeout: 3)
                jump.dispose()

                let input = try XCTUnwrap(controller.locationValue)
                let loaded = expectation(description: "First history update contains the selected result")
                let history = chatHistoryViewForLocation(input.content, context: context, chatLocation: input.chatLocation, fixedCombinedReadStates: nil,
                                                         tag: input.tag, mode: controller.mode, keptMessageIds: input.keptMessageIds)
                let read = (history |> take(1) |> deliverOnMainQueue).start(next: { update in
                    defer { loaded.fulfill() }
                    guard case let .HistoryView(view, _, .index(.message(index), position, _, _), _) = update,
                          case let .center(key, _, animated, _, _) = position, let target = view.entries.first(where: { $0.message.id == id })?.message else {
                        return XCTFail("Search must center the exact message before adjacent history loads")
                    }
                    XCTAssertEqual(index, target.index)
                    XCTAssertEqual(key, AnyHashable(ChatHistoryEntryId.message(target)))
                    XCTAssertEqual(target.text, "match")
                    XCTAssertEqual(animated, cached)
                    if cached {
                        XCTAssertEqual(view.entries.map { $0.message.id }, [id])
                    }
                    position.action?(NSView())
                    XCTAssertNotEqual(controller.locationValue?.id, input.id)
                    XCTAssertEqual(controller.locationValue?.keptMessageIds, [id])
                })
                wait(for: [loaded], timeout: 3)
                read.dispose()
            }
            let removed = expectation(description: "Remove the result while search is open")
            let deletion = context.engine.messages.deleteMessagesInteractively(messageIds: [id], type: .forLocalPeer).start(completed: { removed.fulfill() })
            wait(for: [removed], timeout: 3)
            deletion.dispose()
            controller.chatInteraction.focusMessageId(nil, .init(searchMessage: result), .CenterEmpty)
            run(context.account.postbox) { tx in
                XCTAssertNil(tx.getMessage(id))
            }
        }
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
