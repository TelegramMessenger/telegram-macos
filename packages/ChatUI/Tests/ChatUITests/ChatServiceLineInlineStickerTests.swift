import AppKit
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import LocalAnimations
import LockdownMode
import Postbox
import TelegramCore
import TelegramTheme
import TelegramMediaResources
import TelegramMediaUtils
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func storyMention(chat: Peer, incoming: Bool, expired: Bool) -> Message {
        let storyId = StoryId(peerId: chat.id, id: 5)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        var stories: [StoryId: CodableEntry] = [:]
        if expired { stories[storyId] = CodableEntry(data: Data()) }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? chat : nil, text: "", attributes: [],
                       media: [TelegramMediaStory(storyId: storyId, isMention: true)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: stories)
    }

    func testAnExpiredStoryMentionLineStartsWithTheAnimatedExpiredStoryIcon() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            for (incoming, expired) in [(true, true), (false, true), (true, false), (false, false)] {
                let entry = cardEntry(storyMention(chat: peer, incoming: incoming, expired: expired))
                let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true))
                let emojis = item.serviceText.host.emojis
                XCTAssertEqual(emojis.count, expired ? 1 : 0, "incoming \(incoming) expired \(expired)")
                if expired {
                    let icon = try XCTUnwrap(emojis.first)
                    XCTAssertEqual(icon.range, NSRange(location: 0, length: clown.utf16.count))
                    XCTAssertTrue(ChatLoomDrawnInlineEmoji.isRegistered(icon.id))
                    XCTAssertGreaterThan(icon.rect.width, 10)
                    XCTAssertGreaterThan(icon.rect.height, 10)
                    XCTAssertTrue((item.accessibilityLabel ?? "").contains("no longer available"))
                }
            }
        }
    }

    func testServiceLineAcceptsInlineStickersButNotOtherUnknownAttributes() {
        let file = LocalAnimatedSticker.expired_story.monochromeFile
        let item = InlineStickerItem(source: .attribute(.init(fileId: file.fileId.id, file: file, emoji: clown)))
        let plain = NSMutableAttributedString(string: clown + "text", attributes: [.font: NSFont.normal(13), .foregroundColor: NSColor.gray])
        XCTAssertTrue(ChatLoomHistoryServiceItem.supported(plain))
        plain.addAttribute(TextInputAttributes.embedded, value: item, range: NSRange(location: 0, length: clown.utf16.count))
        XCTAssertTrue(ChatLoomHistoryServiceItem.supported(plain))
        plain.addAttribute(NSAttributedString.Key("unknown"), value: "x", range: NSRange(location: 3, length: 2))
        XCTAssertFalse(ChatLoomHistoryServiceItem.supported(plain))
        let wrongValue = NSMutableAttributedString(string: "abc", attributes: [.font: NSFont.normal(13)])
        wrongValue.addAttribute(TextInputAttributes.embedded, value: "not a sticker", range: NSRange(location: 0, length: 1))
        XCTAssertFalse(ChatLoomHistoryServiceItem.supported(wrongValue))
    }
}

extension ChatHistoryMediaModeTests {
    private func embeddedItem(file: TelegramMediaFile?, fileId: Int64, emoji: String) -> InlineStickerItem {
        InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: emoji)))
    }

    private func embed(_ item: InlineStickerItem, in text: NSMutableAttributedString, at location: Int) {
        text.replaceCharacters(in: NSRange(location: location, length: 0), with: NSAttributedString(string: clown, attributes: [.font: NSFont.normal(13), .foregroundColor: NSColor.gray]))
        text.addAttribute(TextInputAttributes.embedded, value: item, range: NSRange(location: location, length: clown.utf16.count))
    }

    func testLockdownRemovesRemoteEmbeddingsFromAServiceLineRestoresTheirTextAndKeepsLocalOnes() {
        let bundled = LocalAnimatedSticker.expired_story.monochromeFile
        let topicResource = ForumTopicIconResource(title: "Topic", bgColors: [.red], strokeColors: [.blue], iconColor: 0)
        let topicFile = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 88), partialReference: nil, resource: topicResource, previewRepresentations: [], videoThumbnails: [],
                                          immediateThumbnailData: nil, mimeType: "image/png", size: nil, attributes: [], alternativeRepresentations: [])
        let remoteFile = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil, resource: LocalFileMediaResource(fileId: 77),
                                           previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil,
                                           attributes: [.Animated], alternativeRepresentations: [])
        let text = NSMutableAttributedString(string: "A B C D tail", attributes: [.font: NSFont.normal(13), .foregroundColor: NSColor.gray])
        embed(embeddedItem(file: nil, fileId: 1, emoji: "~~1~~"), in: text, at: 11)
        embed(embeddedItem(file: remoteFile, fileId: 77, emoji: "\u{1F381}"), in: text, at: 7)
        embed(embeddedItem(file: topicFile, fileId: 88, emoji: "~~88~~"), in: text, at: 5)
        embed(embeddedItem(file: bundled, fileId: bundled.fileId.id, emoji: clown), in: text, at: 0)
        ChatLoomHistoryServiceItem.removeRemoteEmbeddings(from: text)
        var kept: [Int64] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            if let item = value as? InlineStickerItem, case let .attribute(emoji) = item.source { kept.append(emoji.fileId) }
        }
        XCTAssertEqual(Set(kept), [bundled.fileId.id, 88])
        XCTAssertEqual(text.string.components(separatedBy: clown).count - 1, 2)
        XCTAssertTrue(text.string.contains("\u{1F381}"))
        XCTAssertFalse(text.string.contains("~~"))
        XCTAssertTrue(text.string.contains("\u{2026}"))
        XCTAssertEqual(text.string.replacingOccurrences(of: clown, with: "").replacingOccurrences(of: "\u{1F381}", with: "").replacingOccurrences(of: "\u{2026}", with: ""), "A B C D tail")
    }

    func testAnExpiredStoryMentionKeepsItsBundledIconUnderLockdown() throws {
        applyMacEnglishStrings()
        LockdownMode.isEnabled = true
        defer { LockdownMode.isEnabled = false }
        try cardContext { _, peer, interaction in
            let message = storyMention(chat: peer, incoming: true, expired: true)
            XCTAssertTrue(LockdownContentPolicy.restricts(message))
            let item = try XCTUnwrap(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme, anyAction: true))
            XCTAssertEqual(item.serviceText.host.emojis.count, 1)
        }
    }
}
