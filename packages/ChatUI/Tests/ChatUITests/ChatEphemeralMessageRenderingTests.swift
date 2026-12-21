import AppKit
import InlineStickerLayer
import Postbox
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatEphemeralMessageRenderingTests: XCTestCase {
    private let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
    private let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(12))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func message(namespace: MessageId.Namespace, incoming: Bool = false, text: String = "Private message", attributes: [MessageAttribute] = [], associated: Message? = nil) -> Message {
        let bot = makeChatTestUser(id: botId, firstName: "Helper", username: "helper_bot", botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil))
        var associatedMessages = SimpleDictionary<MessageId, Message>()
        if let associated { associatedMessages[associated.id] = associated }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: botId, namespace: namespace, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? bot : nil, text: text, attributes: attributes, media: [], peers: SimpleDictionary([botId: bot]), associatedMessages: associatedMessages, associatedMessageIds: associated.map { [$0.id] } ?? [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testEphemeralAdmissionVisibilityBadgesDeliveryAndGeometry() throws {
        let incoming = message(namespace: Namespaces.Message.EphemeralLocal, incoming: true)
        let anchored = message(namespace: Namespaces.Message.EphemeralAnchored, incoming: true)
        let pending = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 1, state: .sending)])
        let failed = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 2, state: .failed)])
        let delivered = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralMessageAttribute(receiverId: botId.id._internalGetInt64Value())])
        let welcome = message(namespace: Namespaces.Message.WelcomeMessageCloud, incoming: true)
        for item in [incoming, pending, delivered, welcome] {
            XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(item, mode: .history) && !ChatCompactTextEntry.admitsMessageId(item, mode: .scheduled))
        }
        XCTAssertEqual(ChatCompactVisibilityBadge.title(incoming, incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(pending, incoming: false), L.welcomeMessage.onlyVisibleTo("@helper_bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(delivered, incoming: false), L.welcomeMessage.onlyVisibleTo("bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(welcome, incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(message(namespace: Namespaces.Message.Cloud), incoming: false))

        let active = message(namespace: Namespaces.Message.Cloud, attributes: [EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: anchored.id, receiverId: 0)], associated: anchored)
        let reverted = message(namespace: Namespaces.Message.Cloud, attributes: [EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: anchored.id, receiverId: 0)], associated: anchored)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(active, incoming: false), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(reverted, incoming: false))
        XCTAssertTrue(ChatCompactVisibilityBadge.allowsReply(incoming, accountPeerId: ownId))
        for blocked in [active, anchored, pending] { XCTAssertFalse(ChatCompactVisibilityBadge.allowsReply(blocked, accountPeerId: ownId)) }
        XCTAssertTrue(ChatCompactChrome.Delivery.state([pending], updating: false).sending)
        let failedGroup = ChatCompactChrome.Delivery.state([pending, failed], updating: false)
        XCTAssertTrue(failedGroup.failed && !failedGroup.sending)

        let label = "Only visible to @a_very_long_bot_username"
        let badge = ChatCompactVisibilityBadge.Layout(title: label, incoming: false, maxWidth: 100)
        XCTAssertTrue(badge.size.width > 28 && badge.size.width <= 100)
        let row = ChatCompactRowGeometry(.init(rowWidth: 480, isIncoming: true, sideButtons: 0, text: .init(size: CGSize(width: 12, height: 14), lastLine: nil, forcesLine: false), right: nil, visibilityBadge: badge.size))
        let badgeFrame = try XCTUnwrap(row.visibilityBadgeFrame)
        XCTAssertTrue(badgeFrame.maxY <= row.contentFrame.minY && badgeFrame.maxX <= row.bubbleFrame.maxX && badgeFrame.height == 30)
        var chrome = ChatLoomDrawnRowChrome()
        badge.add(frame: badgeFrame, to: &chrome)
        let pill = try XCTUnwrap(chrome.regions.first?.frame)
        XCTAssertTrue(pill.origin == badgeFrame.origin && pill.width == badgeFrame.width && pill.height == 20 && pill.maxY < row.contentFrame.minY && chrome.marks.isEmpty && chrome.boxes.isEmpty && chrome.parts.isEmpty && chrome.regions.first?.region == .guestBadge && chrome.visibility?["title"]?.asString == label)
        let photo = ChatCompactMediaGeometry(width: 480, size: CGSize(width: 120, height: 60), incoming: true, hasBubble: true, blockWidth: 300, date: CGSize(width: 32, height: 12), state: nil, read: nil, caption: nil, chrome: .none, visibilityBadge: badge.size)
        XCTAssertLessThanOrEqual(try XCTUnwrap(photo.visibilityBadgeFrame).maxY, photo.media.minY)
    }

    func testLargeEmojiCustomEmojiHostAndRangesAcrossSizes() throws {
        let single = message(namespace: Namespaces.Message.Cloud, text: "🙂", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 701))])])
        let singleLayout = ChatCompactStickerItem.bigEmojiText(single, color: .labelColor, font: .systemFont(ofSize: 48)).layout(width: 200, isBigEmoji: true).selectable(alwaysStaticItems: true)
        let host = try XCTUnwrap(ChatLoomDrawnSticker.embeddedLayout(singleLayout, drawingSize: singleLayout.layoutSize, paletteIdentity: 0))
        let firstEmoji = try XCTUnwrap(host.emojis.first)
        XCTAssertTrue(singleLayout.embeddedItems.count == 1 && host.emojis.count == 1 && firstEmoji.rect.width > 10)

        let texts: [(String, [MessageTextEntity])] = [
            ("🙂", []), ("🙂", [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 701))]),
            ("👍🏽🔥", [.init(range: 4 ..< 6, type: .CustomEmoji(stickerPack: nil, fileId: 702))]),
            ("❤️❤️❤️", [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 703)), .init(range: 4 ..< 6, type: .CustomEmoji(stickerPack: nil, fileId: 704))]),
            ("🎉🎉", [.init(range: 0 ..< 4, type: .Bold)])
        ]
        for (text, entities) in texts {
            let row = message(namespace: Namespaces.Message.Cloud, text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)])
            let expected = entities.filter { if case .CustomEmoji = $0.type { return true }; return false }
            for size: CGFloat in [26, 48, 104] {
                let spans = ChatCompactStickerItem.bigEmojiText(row, color: .labelColor, font: .normal(size))
                for width: CGFloat in [60, 200, 400] {
                    let layout = spans.layout(width: width, isBigEmoji: true)
                    XCTAssertEqual(layout.embeddedItems.map(\.range), expected.map { NSRange($0.range) })
                    for (item, entity) in zip(layout.embeddedItems, expected) {
                        if case let .CustomEmoji(_, id) = entity.type {
                            let emoji = (item.value as? InlineStickerItem)?.customEmojiAttribute
                            XCTAssertTrue(emoji?.fileId == id && emoji?.emoji == (text as NSString).substring(with: NSRange(entity.range)))
                        }
                    }
                }
            }
        }
    }
}
