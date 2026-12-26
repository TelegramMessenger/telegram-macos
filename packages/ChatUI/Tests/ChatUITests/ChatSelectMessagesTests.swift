import ChatPermissions
import Foundation
import XCTest
import Postbox
import TelegramCore
import InlineStickerLayer
import InputView
import TelegramUtils
@testable import ChatUI

final class ChatSelectMessagesTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
    private func id(_ value: Int32) -> MessageId { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value) }
    private func message(_ value: Int32, text: String = "", timestamp: Int32 = 0, flags: MessageFlags = []) -> Message {
        makeChatTestMessage(stableId: UInt32(value), id: id(value), timestamp: timestamp, flags: flags, text: text)
    }

    func testSelectionStateDragRestoreAndSelectTargets() {
        UITestBootstrap.install()
        let state = ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
        let album = state.withSelectedMessages([id(1), id(2)])
        XCTAssertTrue(album.isSelecting && album.selectionState?.selectedIds == [id(1), id(2)])
        XCTAssertEqual(state.withSelectedMessages([id(1)]).withSelectedMessages([id(1), id(2)]).withSelectedMessages([id(1), id(2)]).selectionState?.selectedIds, [id(1), id(2)])
        XCTAssertEqual(state.withSelectedMessages([id(5)]).selectionState?.selectedIds, [id(5)])

        var selDrag = ChatMessageDragSelection(selecting: true)
        selDrag.record(from: [id(4), id(6)], to: [id(1), id(2), id(3), id(4), id(5), id(6)])
        let selected: Set<MessageId> = [id(1), id(2), id(3), id(4), id(5), id(7)]
        selDrag.record(from: selected, to: selected)
        XCTAssertEqual(selDrag.restoreOutside([id(1), id(2), id(3)], selected: selected), [id(1), id(2), id(3), id(4), id(7)])

        var deselDrag = ChatMessageDragSelection(selecting: false)
        deselDrag.record(from: [id(1), id(2), id(4), id(5), id(6)], to: [id(6)])
        deselDrag.record(from: [id(7)], to: [id(7)])
        XCTAssertEqual(deselDrag.restoreOutside([id(1), id(2), id(3)], selected: [id(7)]), [id(4), id(5), id(7)])
        XCTAssertEqual(deselDrag.restoreOutside([id(1)], selected: [id(4), id(5), id(7)]), [id(2), id(4), id(5), id(7)])

        var albumDrag = ChatMessageDragSelection(selecting: true)
        albumDrag.record(from: [id(1)], to: [id(1), id(2)])
        XCTAssertEqual(albumDrag.restoreOutside([id(1), id(2)], selected: [id(1), id(2)]), [id(1), id(2)])
        XCTAssertEqual(albumDrag.restoreOutside([id(3)], selected: [id(1), id(2)]), [id(1)])

        let group = [message(1), message(2)], single = message(5)
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: group[0], group: group, useGroupIfNeeded: false), [id(1)])
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: group[1], group: group, useGroupIfNeeded: true), [id(1), id(2)])
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: single, group: nil, useGroupIfNeeded: true), [id(5)])
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: single, group: [single], useGroupIfNeeded: true), [id(5)])
    }

    func testCopyTranscriptFormattingScheduledAndProtectionRecheck() {
        LinkHooks.install(.init(callbackLink: { text, _ in text }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text }))
        let manager = SelectManager()
        manager.add(range: NSRange(location: 0, length: 5), layout: TelegramTextLayout(NSAttributedString(string: "newer"), width: 200), header: "Newer:", stableId: 1, index: 0)
        manager.add(range: NSRange(location: 6, length: 5), layout: TelegramTextLayout(NSAttributedString(string: "prefixolder tail", attributes: [.underlineStyle: 1, TextInputAttributes.underline: true as NSNumber]), width: 200), header: "Older:", stableId: 2, index: 0)
        XCTAssertEqual(manager.selectedText, "Older:\n...older...\n\n\nNewer:\nnewer")
        XCTAssertTrue(manager.contains(NSRange(location: 6, length: 5), stableId: 2))
        XCTAssertFalse(manager.contains(NSRange(location: 6, length: 5), stableId: 1) || manager.contains(NSRange(location: 6, length: 4), stableId: 2))
        XCTAssertFalse(chatTextSelectionDidDrag(from: NSPoint(x: 10, y: 10), to: NSPoint(x: 6, y: 10)))
        XCTAssertTrue(chatTextSelectionDidDrag(from: NSPoint(x: 10, y: 10), to: NSPoint(x: 6, y: 9)))
        let copy = manager.renderSelectedText(copying: true)?.copy
        XCTAssertTrue(copy?.text == "Older:\n...older...\n\n\nNewer:\nnewer" && copy?.attributes.map(\.range) == [10 ..< 15])

        let s1 = message(1, text: "First", timestamp: scheduleWhenOnlineTimestamp), s2 = message(2, text: "Second", timestamp: scheduleWhenOnlineTimestamp)
        XCTAssertEqual(ChatSelectionCopyLoom.transcript([s1, s2], timeDifference: 0, threadId: nil), "> :\nFirst\n\n> :\nSecond")

        let selected = [message(1, text: "Can change"), message(2, text: "Visible", timestamp: scheduleWhenOnlineTimestamp), message(3, text: "Can also change")]
        let fetched = [message(1, text: "Can change", flags: [.CopyProtected]), selected[1], message(3, text: "Can also change", flags: [.CopyProtected])]
        var blocked: [MessageId] = []
        XCTAssertEqual(SelectManager.messagesAllowedForCopy(selected, cachedData: nil, onBlocked: { blocked.append($0.id) }).map(\.id), selected.map(\.id))
        XCTAssertTrue(blocked.isEmpty)
        let allowed = SelectManager.messagesAllowedForCopy(fetched, cachedData: nil, onBlocked: { blocked.append($0.id) })
        XCTAssertTrue(blocked == [id(1)] && allowed.map(\.id) == [id(2)] && ChatSelectionCopyLoom.transcript(allowed, timeDifference: 0, threadId: nil) == "> :\nVisible")
    }

    func testCopyTranscriptHidesPrivateChatProtectedReplyTextAndCrossChatBoundary() {
        let user = makeChatTestUser(id: peerId, firstName: "Ada", lastName: nil)
        let otherPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(99))
        let otherUser = makeChatTestUser(id: otherPeerId, firstName: "Other", lastName: nil)
        let lockedData = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)

        let sameChatReplyId = id(50)
        let sameChatReplied = Message(stableId: 50, stableVersion: 0, id: sameChatReplyId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "Secret line", attributes: [], media: [], peers: SimpleDictionary([peerId: user]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let quotingSame = Message(stableId: 51, stableVersion: 0, id: id(51), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 2, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "Response", attributes: [ReplyMessageAttribute(messageId: sameChatReplyId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [], peers: SimpleDictionary([peerId: user]), associatedMessages: SimpleDictionary([sameChatReplyId: sameChatReplied]), associatedMessageIds: [sameChatReplyId], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

        let openTranscript = ChatSelectionCopyLoom.transcript([quotingSame], timeDifference: 0, threadId: nil, cachedData: nil) ?? ""
        let lockedTranscript = ChatSelectionCopyLoom.transcript([quotingSame], timeDifference: 0, threadId: nil, cachedData: lockedData) ?? ""
        XCTAssertTrue(openTranscript.contains("Secret line"), openTranscript)
        XCTAssertFalse(lockedTranscript.contains("Secret line"), lockedTranscript)

        let otherReplyId = MessageId(peerId: otherPeerId, namespace: Namespaces.Message.Cloud, id: 60)
        let otherReplied = Message(stableId: 60, stableVersion: 0, id: otherReplyId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: otherUser, text: "Public line", attributes: [], media: [], peers: SimpleDictionary([otherPeerId: otherUser]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let quotingOther = Message(stableId: 61, stableVersion: 0, id: id(61), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 2, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "Response", attributes: [ReplyMessageAttribute(messageId: otherReplyId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [], peers: SimpleDictionary([peerId: user, otherPeerId: otherUser]), associatedMessages: SimpleDictionary([otherReplyId: otherReplied]), associatedMessageIds: [otherReplyId], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let crossChatTranscript = ChatSelectionCopyLoom.transcript([quotingOther], timeDifference: 0, threadId: nil, cachedData: lockedData) ?? ""
        XCTAssertTrue(crossChatTranscript.contains("Public line"), crossChatTranscript)
    }

    func testCopyProtectionAppliesToChannelCreatorAndAdmin() {
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))
        let channel = makeChatTestChannel(id: channelId, accessHash: nil, title: "Channel", username: nil, info: .broadcast(.init(flags: [])), flags: [.isCreator, .copyProtectionEnabled], adminRights: TelegramChatAdminRights(rights: [.canPostMessages]))
        let message = Message(stableId: 77, stableVersion: 0, id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: channel, text: "Locked", attributes: [], media: [], peers: SimpleDictionary([channelId: channel]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        var blocked: [MessageId] = []
        let allowed = SelectManager.messagesAllowedForCopy([message], cachedData: nil, onBlocked: { blocked.append($0.id) })
        XCTAssertTrue(channel.isCopyProtected(cachedData: nil))
        XCTAssertEqual(blocked, [message.id])
        XCTAssertTrue(allowed.isEmpty)
    }
}
