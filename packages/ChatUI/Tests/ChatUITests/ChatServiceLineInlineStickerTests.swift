import Foundation
import ChatModeTypes
import InlineStickerLayer
import LocalAnimations
import LockdownMode
import TelegramCore
import TelegramTheme
import TelegramMediaResources
import TelegramMedia
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import InputView
import InputTextView
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func storyMention(chat: EngineRawPeer, incoming: Bool, expired: Bool) -> EngineRawMessage {
        let storyId = EngineStoryId(peerId: chat.id, id: 5)
        let stories: [EngineStoryId: EngineCodableEntry] = expired ? [storyId: EngineCodableEntry(data: Data())] : [:]
        return makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], author: incoming ? chat : nil, media: [TelegramMediaStory(storyId: storyId, isMention: true)], peers: EngineSimpleDictionary([chat.id: chat]), associatedStories: stories)
    }

    private func iconServiceMessage(chat: EngineRawPeer, action: TelegramMediaActionType, incoming: Bool) -> EngineRawMessage {
        makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], author: incoming ? chat : nil, media: [TelegramMediaAction(action: action)], peers: EngineSimpleDictionary([chat.id: chat]))
    }

    func testServiceLineInlineStickersStoryTopicPaymentAndLockdown() throws {
        applyMacEnglishStrings()
        let bundled = LocalAnimatedSticker.expired_story.monochromeFile
        let spanText = ChatTextComposer("text", color: PlatformColor(white: 0.5, alpha: 1), font: .normal(13))
        spanText.insert(.sticker(InlineStickerItem(source: .attribute(.init(fileId: bundled.fileId.id, file: bundled, emoji: clown))), color: PlatformColor(white: 0.5, alpha: 1), font: .normal(13)), at: 0)
        let spans = spanText.spans(color: PlatformColor(white: 0.5, alpha: 1))
        XCTAssertTrue(spans.string == clown + "text" && spans.emojis.map(\.range) == [NSRange(location: 0, length: clown.utf16.count)] && spans.emojis.first?.fileId == bundled.fileId.id)

        let topicFile = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 88), resource: ForumTopicIconResource(title: "Topic", bgColors: [PlatformColor(0xff0000)], strokeColors: [PlatformColor(0x0000ff)], iconColor: 0), mimeType: "image/png", size: nil, attributes: [])
        let remoteFile = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 77), resource: LocalFileMediaResource(fileId: 77), mimeType: "application/x-tgsticker", size: nil, attributes: [.Animated])
        let lockdownText = ChatTextComposer("A B C D tail", color: PlatformColor(white: 0.5, alpha: 1), font: .normal(13))
        for (file, id, emoji, loc) in [(nil as TelegramMediaFile?, Int64(1), "~~1~~", 11), (remoteFile, 77, "\u{1F381}", 7), (topicFile, 88, "~~88~~", 5), (bundled, bundled.fileId.id, clown, 0)] {
            lockdownText.insert(.sticker(InlineStickerItem(source: .attribute(.init(fileId: id, file: file, emoji: emoji))), color: PlatformColor(white: 0.5, alpha: 1), font: .normal(13)), at: loc)
        }
        ChatLoomHistoryServiceItem.removeRemoteEmbeddings(from: lockdownText)
        XCTAssertEqual(Set(lockdownText.spans(color: PlatformColor(white: 0.5, alpha: 1)).emojis.map(\.fileId)), [bundled.fileId.id, 88])
        XCTAssertTrue(lockdownText.string.components(separatedBy: clown).count - 1 == 2 && lockdownText.string.contains("\u{1F381}") && !lockdownText.string.contains("~~") && lockdownText.string.contains("\u{2026}") && lockdownText.string.replacingOccurrences(of: clown, with: "").replacingOccurrences(of: "\u{1F381}", with: "").replacingOccurrences(of: "\u{2026}", with: "") == "A B C D tail")

        try cardContext { _, peer, interaction in
            for (incoming, expired) in [(true, true), (false, true), (true, false), (false, false)] {
                let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(storyMention(chat: peer, incoming: incoming, expired: expired), isRead: false), interaction: interaction, presentation: theme, anyAction: true))
                XCTAssertEqual(item.serviceText.host.emojis.count, expired ? 1 : 0)
                if expired {
                    let icon = try XCTUnwrap(item.serviceText.host.emojis.first)
                    XCTAssertTrue(icon.range == NSRange(location: 0, length: clown.utf16.count) && ChatLoomDrawnInlineEmoji.isRegistered(icon.id) && icon.rect.width > 10 && icon.rect.height > 10 && (item.accessibilityLabel ?? "").contains("no longer available"))
                }
            }

            let actions: [(TelegramMediaActionType, Bool)] = [
                (.topicCreated(title: "News", iconColor: 0, iconFileId: 5_300_001), true),
                (.topicEdited(components: [.iconFileId(5_300_002)]), true),
                (.topicEdited(components: [.iconFileId(5_300_002)]), false),
                (.paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1"), true)
            ]
            for (action, incoming) in actions {
                let entry = bubbleTestEntry(iconServiceMessage(chat: peer, action: action, incoming: incoming), isRead: false)
                let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true))
                let icon = try XCTUnwrap(item.serviceText.host.emojis.first)
                XCTAssertTrue(item.serviceText.host.emojis.count == 1 && ChatLoomDrawnInlineEmoji.isRegistered(icon.id) && icon.rect.width > 10)
            }
            XCTAssertNotNil(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(iconServiceMessage(chat: peer, action: .paymentSent(currency: "XTR", totalAmount: 50, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: false), incoming: true), isRead: false), interaction: interaction, presentation: theme, anyAction: true))

            let refundEntry = bubbleTestEntry(iconServiceMessage(chat: peer, action: .paymentRefunded(peerId: peer.id, currency: "XTR", totalAmount: 50, payload: nil, transactionId: "t1"), incoming: true), isRead: false)
            let refundItem = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: refundEntry, interaction: interaction, presentation: theme, anyAction: true))
            let refundText = refundItem.serviceText, table = ChatLoomTextBubble.links(refundText, prefix: "s")
            XCTAssertFalse(table.ranges.isEmpty)
            let admitted = try XCTUnwrap(ChatLoomDrawnService.selectableHostLayout(refundText.host, value: refundText.value, links: table.ranges, palette: 0))
            XCTAssertTrue(admitted.emojis.count == 1 && admitted.emojis.first?.range == refundText.host.emojis.first?.range)
            let mention = NSMutableAttributedString(attributedString: refundText.attributedString)
            mention.addAttribute(TextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: peer.id), range: NSRange(location: 0, length: 1))
            XCTAssertNil(ChatLoomDrawnService.selectableHostLayout(refundText.host, value: ChatAttributedTextValue(mention), links: table.ranges, palette: 0))

            LockdownMode.isEnabled = true; defer { LockdownMode.isEnabled = false }
            let storyMsg = storyMention(chat: peer, incoming: true, expired: true)
            XCTAssertTrue(LockdownContentPolicy.restricts(storyMsg))
            XCTAssertEqual(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(storyMsg, isRead: false), interaction: interaction, presentation: theme, anyAction: true)?.serviceText.host.emojis.count, 1)
            let topicItem = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(iconServiceMessage(chat: peer, action: .topicCreated(title: "News", iconColor: 0, iconFileId: 5_300_001), incoming: true), isRead: false), interaction: interaction, presentation: theme, anyAction: true))
            XCTAssertTrue(topicItem.serviceText.host.emojis.isEmpty && (topicItem.accessibilityLabel ?? "").contains("News"))
            XCTAssertEqual(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: refundEntry, interaction: interaction, presentation: theme, anyAction: true)?.serviceText.host.emojis.count, 1)
        }
    }
}
