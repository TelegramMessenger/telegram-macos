import AppKit
import Postbox
import TelegramCore
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatEphemeralMessageRenderingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testHistoryAdmitsPrivateMessagesAndKeepsTheirVisibilityLabels() {
        let incoming = message(namespace: Namespaces.Message.EphemeralLocal, incoming: true)
        let outgoing = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [
            EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 1, state: .sending)
        ])
        let delivered = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [
            EphemeralMessageAttribute(receiverId: botId.id._internalGetInt64Value())
        ])
        let welcome = message(namespace: Namespaces.Message.WelcomeMessageCloud, incoming: true)
        for item in [incoming, outgoing, delivered, welcome] {
            XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(item, mode: .history))
            XCTAssertFalse(ChatCompactTextEntry.admitsMessageId(item, mode: .scheduled))
        }
        XCTAssertEqual(ChatCompactVisibilityBadge.title(incoming, incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(outgoing, incoming: false), L.welcomeMessage.onlyVisibleTo("@helper_bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(delivered, incoming: false), L.welcomeMessage.onlyVisibleTo("bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(welcome, incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(message(namespace: Namespaces.Message.Cloud), incoming: false))
    }

    func testActiveReplacementShowsTheVisibilityLabelWhileRevertedReplacementClearsIt() {
        let replacement = message(namespace: Namespaces.Message.EphemeralAnchored, incoming: true)
        let active = message(namespace: Namespaces.Message.Cloud, attributes: [
            EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: replacement.id, receiverId: 0)
        ], associated: replacement)
        let reverted = message(namespace: Namespaces.Message.Cloud, attributes: [
            EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: replacement.id, receiverId: 0)
        ], associated: replacement)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(active, incoming: false), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(reverted, incoming: false))
        XCTAssertFalse(ChatCompactVisibilityBadge.allowsReply(active, accountPeerId: ownId))
    }

    func testDeliveryAndReplyFollowPrivateMessageState() {
        let incoming = message(namespace: Namespaces.Message.EphemeralLocal, incoming: true)
        let anchored = message(namespace: Namespaces.Message.EphemeralAnchored, incoming: true)
        let pending = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [
            EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 1, state: .sending)
        ])
        let failed = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [
            EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 2, state: .failed)
        ])
        XCTAssertTrue(ChatCompactVisibilityBadge.allowsReply(incoming, accountPeerId: ownId))
        XCTAssertFalse(ChatCompactVisibilityBadge.allowsReply(anchored, accountPeerId: ownId))
        XCTAssertFalse(ChatCompactVisibilityBadge.allowsReply(pending, accountPeerId: ownId))
        XCTAssertTrue(ChatCompactChrome.Delivery.state([pending], updating: false).sending)
        let failedGroup = ChatCompactChrome.Delivery.state([pending, failed], updating: false)
        XCTAssertTrue(failedGroup.failed)
        XCTAssertFalse(failedGroup.sending)
    }

    func testVisibilityBadgeFitsBeforeTheTextAndPhoto() throws {
        let label = "Only visible to @a_very_long_bot_username"
        let badge = ChatCompactVisibilityBadge.Layout(title: label, color: .systemGreen, maxWidth: 100, scale: 2)
        XCTAssertNotNil(badge.text)
        XCTAssertLessThanOrEqual(badge.size.width, 100)
        let row = ChatCompactRowGeometry(.init(rowWidth: 480, isIncoming: true, sideButtons: 0,
                                               text: .init(size: CGSize(width: 12, height: 14), lastLine: nil, forcesLine: false), right: nil,
                                               visibilityBadge: badge.size))
        let badgeFrame = try XCTUnwrap(row.visibilityBadgeFrame)
        XCTAssertLessThanOrEqual(badgeFrame.maxY, row.contentFrame.minY)
        XCTAssertLessThanOrEqual(badgeFrame.maxX, row.bubbleFrame.maxX)
        var chrome = ChatLoomDrawnRowChrome()
        badge.add(frame: badgeFrame, to: &chrome)
        let pill = try XCTUnwrap(chrome.boxes.first?.frame)
        XCTAssertEqual(pill.origin, badgeFrame.origin)
        XCTAssertEqual(pill.width, badgeFrame.width)
        XCTAssertEqual(pill.height, 20)
        XCTAssertEqual(badgeFrame.height, 30)
        XCTAssertEqual(chrome.marks.first?.frame.size, CGSize(width: 18, height: 18))
        XCTAssertLessThan(pill.maxY, row.contentFrame.minY)
        XCTAssertEqual(chrome.regions.first?.region, .guestBadge)
        XCTAssertEqual(chrome.parts.first?.text.layout.attributedString.string, label)

        let photo = ChatCompactMediaGeometry(width: 480, size: CGSize(width: 120, height: 60), incoming: true,
                                             hasBubble: true, blockWidth: 300, date: CGSize(width: 32, height: 12), state: nil, read: nil,
                                             caption: nil, chrome: .none, visibilityBadge: badge.size)
        XCTAssertLessThanOrEqual(try XCTUnwrap(photo.visibilityBadgeFrame).maxY, photo.media.minY)
    }

    func testCustomEmojiInALargeEmojiReplyReachesTheLoomTextHost() throws {
        let emoji = "🙂"
        let custom = MessageTextEntity(range: 0..<emoji.utf16.count, type: .CustomEmoji(stickerPack: nil, fileId: 701))
        let row = message(namespace: Namespaces.Message.Cloud, text: emoji, attributes: [TextEntitiesMessageAttribute(entities: [custom])])
        let layout = TextViewLayout(ChatCompactStickerItem.bigEmojiText(row, color: .labelColor, font: .systemFont(ofSize: 48)), alwaysStaticItems: true)
        layout.measure(width: 200, isBigEmoji: true)
        XCTAssertEqual(layout.embeddedItems.count, 1)
        let host = try XCTUnwrap(ChatLoomDrawnSticker.bigEmojiLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0))
        XCTAssertEqual(host.emojis.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(host.emojis.first).rect.width, 10)
    }

    private let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
    private let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(12))

    private func message(namespace: MessageId.Namespace, incoming: Bool = false, text: String = "Private message",
                         attributes: [MessageAttribute] = [], associated: Message? = nil) -> Message {
        let bot = TelegramUser(id: botId, accessHash: nil, firstName: "Helper", lastName: nil, username: "helper_bot", phone: nil, photo: [],
                               botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                               storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                               subscriberCount: nil, verificationIconFileId: nil)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[botId] = bot
        var associatedMessages = SimpleDictionary<MessageId, Message>()
        if let associated { associatedMessages[associated.id] = associated }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: botId, namespace: namespace, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: incoming ? [.Incoming] : [],
                       tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? bot : nil, text: text,
                       attributes: attributes, media: [], peers: peers, associatedMessages: associatedMessages,
                       associatedMessageIds: associated.map { [$0.id] } ?? [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
