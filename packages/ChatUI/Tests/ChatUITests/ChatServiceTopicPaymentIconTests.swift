import AppKit
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import LockdownMode
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func iconServiceMessage(chat: Peer, action: TelegramMediaActionType, incoming: Bool) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? chat : nil, text: "", attributes: [],
                       media: [TelegramMediaAction(action: action)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testTopicIconAndStarsPaymentLinesDrawTheirInlineIcons() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let cases: [(String, TelegramMediaActionType, Bool)] = [
                ("topic created", .topicCreated(title: "News", iconColor: 0, iconFileId: 5_300_001), true),
                ("topic edited", .topicEdited(components: [.iconFileId(5_300_002)]), true),
                ("topic edited by you", .topicEdited(components: [.iconFileId(5_300_002)]), false),
                ("stars refund", .paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1"), true)
            ]
            for (name, action, incoming) in cases {
                let entry = cardEntry(iconServiceMessage(chat: peer, action: action, incoming: incoming))
                let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true), name)
                let emojis = item.serviceText.host.emojis
                XCTAssertEqual(emojis.count, 1, name)
                for icon in emojis {
                    XCTAssertTrue(ChatLoomDrawnInlineEmoji.isRegistered(icon.id), name)
                    XCTAssertGreaterThan(icon.rect.width, 10, name)
                }
            }
        }
    }

    func testALinkedServiceLineKeepsItsInlineIconWhenItIsAdmittedForDrawing() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let entry = cardEntry(iconServiceMessage(chat: peer, action: .paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1"), incoming: true))
            let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true))
            let text = item.serviceText
            let table = ChatLoomTextBubble.links(text, prefix: "s")
            XCTAssertFalse(table.ranges.isEmpty, "the refund line links to the transaction")
            XCTAssertEqual(text.host.emojis.count, 1)
            let admitted = try XCTUnwrap(ChatLoomDrawnService.selectableHostLayout(text.host, string: text.attributedString, links: table.ranges, palette: 0))
            XCTAssertEqual(admitted.emojis.count, 1)
            XCTAssertEqual(admitted.emojis.first?.range, text.host.emojis.first?.range)
            let foreign = NSMutableAttributedString(attributedString: text.attributedString)
            foreign.addAttribute(TextInputAttributes.embedded, value: "not a sticker", range: NSRange(location: foreign.length - 1, length: 1))
            XCTAssertNil(ChatLoomDrawnService.selectableHostLayout(text.host, string: foreign, links: table.ranges, palette: 0))
        }
    }

    func testTopicAndStarsPaymentMessagesAreServiceRowsInTheHistory() throws {
        try cardContext { _, peer, _ in
            let actions: [TelegramMediaActionType] = [
                .topicCreated(title: "News", iconColor: 0, iconFileId: 5_300_001),
                .topicEdited(components: [.iconFileId(5_300_002)]),
                .paymentSent(currency: "XTR", totalAmount: 50, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: false),
                .paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1")
            ]
            for action in actions {
                XCTAssertTrue(ChatLoomHistoryServiceItem.handles(cardEntry(iconServiceMessage(chat: peer, action: action, incoming: true))), "\(action)")
            }
        }
    }

    func testLockdownDropsTheTopicIconButKeepsTheBundledStarsIcon() throws {
        applyMacEnglishStrings()
        LockdownMode.isEnabled = true
        defer { LockdownMode.isEnabled = false }
        try cardContext { _, peer, interaction in
            let topic = cardEntry(iconServiceMessage(chat: peer, action: .topicCreated(title: "News", iconColor: 0, iconFileId: 5_300_001), incoming: true))
            let topicItem = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: topic, interaction: interaction, presentation: theme, anyAction: true))
            XCTAssertEqual(topicItem.serviceText.host.emojis.count, 0)
            XCTAssertTrue((topicItem.accessibilityLabel ?? "").contains("News"))
            let refund = cardEntry(iconServiceMessage(chat: peer, action: .paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1"), incoming: true))
            let refundItem = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: refund, interaction: interaction, presentation: theme, anyAction: true))
            XCTAssertEqual(refundItem.serviceText.host.emojis.count, 1)
        }
    }
}
