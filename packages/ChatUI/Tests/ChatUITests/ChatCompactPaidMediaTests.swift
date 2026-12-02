import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func paidMessage(chat: Peer, media: TelegramMediaPaidContent, incoming: Bool = true, text: String = "") -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: chat, text: text, attributes: [], media: [media], peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func preview(_ width: Int32, _ height: Int32, video: Int32? = nil) -> TelegramExtendedMedia {
        .preview(dimensions: PixelDimensions(width: width, height: height), immediateThumbnailData: Data([1, 20, 30, 7, 9, 11]), videoDuration: video)
    }

    func testPaidMediaPreviewsAreDustedTilesWithOneUnlockButtonAndNoBadge() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            for (count, name) in [(1, "single"), (2, "pair"), (3, "triple")] {
                let media = TelegramMediaPaidContent(amount: 50, extendedMedia: (0 ..< count).map { _ in preview(640, 480) })
                let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: cardEntry(paidMessage(chat: peer, media: media)), interaction: interaction, presentation: theme), name)
                _ = item.makeSize(460, oldWidth: 0)
                let paid = try XCTUnwrap(item.paidLayout, name)
                XCTAssertEqual(paid.previews.count, count, name)
                XCTAssertNotNil(paid.unlock, name)
                XCTAssertNil(paid.badge, name)
                XCTAssertNotNil(item.paidPreviewImage, name)
                XCTAssertTrue(paid.unlock?.attributedString.string.contains("50") ?? false, name)
            }
        }
    }

    func testAPaidVideoPreviewWithACaptionKeepsItsUnlockButton() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let video = TelegramMediaPaidContent(amount: 25, extendedMedia: [preview(480, 640, video: 12)])
            let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: cardEntry(paidMessage(chat: peer, media: video, text: "Caption")), interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertNotNil(item.paidLayout?.unlock)
            XCTAssertNotNil(item.caption)
        }
    }

    func testPaidMediaPreviewCountsPhotosAndVideosForThePurchase() {
        let media = TelegramMediaPaidContent(amount: 75, extendedMedia: [preview(640, 480), preview(640, 480, video: 3), preview(640, 480)])
        XCTAssertTrue(ChatCompactMediaItem.isPreview(media))
        XCTAssertTrue(ChatCompactMediaItem.supportsPaid(media))
        let videos = media.extendedMedia.filter { if case let .preview(_, _, duration) = $0 { return duration != nil }; return false }.count
        XCTAssertEqual(videos, 1)
        XCTAssertEqual(media.extendedMedia.count - videos, 2)
    }
}
