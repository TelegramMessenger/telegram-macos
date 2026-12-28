import Foundation
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func paidPreview(_ width: Int32, _ height: Int32, video: Int32? = nil) -> TelegramExtendedMedia {
        .preview(dimensions: PixelDimensions(width: width, height: height), immediateThumbnailData: Data([1, 20, 30, 7, 9, 11]), videoDuration: video)
    }

    func testPaidMessageStarsShowAcrossRowKindsAlbumsAndRenderModes() throws {
        let context = try sharedCardAccount()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let group = makeChatTestGroup(id: groupId, title: "Group", participantCount: 3)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let stars = PaidStarsMessageAttribute(stars: StarsAmount(value: 3, nanos: 0), postponeSending: false)
        let peers = SimpleDictionary<PeerId, Peer>([groupId: group, author.id: author])

        func msg(_ id: Int32, media: Media?, paid: Bool, text: String = "", group info: MessageGroupInfo? = nil) -> Message {
            makeChatTestMessage(
                stableId: UInt32(id), id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id),
                groupingKey: info.map { Int64($0.stableId) }, groupInfo: info, timestamp: 1_800_000_000,
                flags: [.Incoming], author: author, text: text, attributes: paid ? [stars] : [], media: media.map { [$0] } ?? [], peers: peers
            )
        }
        func entry(_ message: Message, _ render: ChatItemRenderType) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }

        let round = localTestFile(1, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let sticker = localTestFile(2, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        let doc = localTestFile(3, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        let voice = localTestFile(4, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let music = localTestFile(5, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let venue = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil))

        for render: ChatItemRenderType in [.bubble, .list] {
            let photoPaid = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: entry(msg(10, media: localTestPhoto(10), paid: true), render), interaction: interaction, presentation: theme))
            let photoPlain = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: entry(msg(11, media: localTestPhoto(11), paid: false), render), interaction: interaction, presentation: theme))
            XCTAssertEqual((render == .bubble ? photoPaid.mediaChrome?.marks?.paid : photoPaid.listChrome?.marks.paid)?.count.attributedString.string, "3", "photo \(render)")
            XCTAssertNil((render == .bubble ? photoPlain.mediaChrome?.marks?.paid : photoPlain.listChrome?.marks.paid)?.count)

            for (media, name) in [(round, "round"), (music, "music")] {
                let paid = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(msg(12, media: media, paid: true), render), interaction: interaction, presentation: theme), "\(name) \(render)")
                let plain = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(msg(13, media: media, paid: false), render), interaction: interaction, presentation: theme))
                XCTAssertEqual((render == .bubble ? paid.mediaChrome?.marks?.paid : paid.listChrome?.marks.paid)?.count.attributedString.string, "3", "\(name) \(render)")
                XCTAssertNil((render == .bubble ? plain.mediaChrome?.marks?.paid : plain.listChrome?.marks.paid)?.count)
            }

            for (media, name) in [(doc, "file"), (voice, "voice")] {
                let paid = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(msg(14, media: media, paid: true), render), interaction: interaction, presentation: theme), "\(name) \(render)")
                let plain = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(msg(15, media: media, paid: false), render), interaction: interaction, presentation: theme))
                XCTAssertEqual((render == .bubble ? paid.mediaChrome?.marks?.paid : paid.listChrome?.marks.paid)?.count.attributedString.string, "3", "\(name) \(render)")
                XCTAssertNil((render == .bubble ? plain.mediaChrome?.marks?.paid : plain.listChrome?.marks.paid)?.count)
            }

            let stickerPaid = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(msg(16, media: sticker, paid: true), render), interaction: interaction, presentation: theme))
            let stickerPlain = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(msg(17, media: sticker, paid: false), render), interaction: interaction, presentation: theme))
            XCTAssertEqual(stickerPaid.marks.paid?.count.attributedString.string, "3", "sticker \(render)")
            XCTAssertNil(stickerPlain.marks.paid)
            XCTAssertGreaterThan(stickerPaid.stampParts.size.width, stickerPlain.stampParts.size.width)

            for (media, name) in [(map, "map"), (venue, "venue")] {
                let row = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: entry(msg(18, media: media, paid: true), render), interaction: interaction, presentation: theme), "\(name) \(render)")
                XCTAssertEqual(row.marks.paid?.count.attributedString.string, "3", "\(name) \(render)")
            }

            let text = try XCTUnwrap(ChatCompactTextItem(size, entry: entry(msg(19, media: nil, paid: true, text: "Hello"), render), interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertEqual(text.paid?.count.attributedString.string, "3", "text \(render)")
        }

        let info = MessageGroupInfo(stableId: 4)
        let album = ChatHistoryEntry.groupedPhotos([msg(20, media: music, paid: true, group: info), msg(21, media: music, paid: true, group: info)].map { bubbleTestEntry($0) }, groupInfo: info)
        let albumRow = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album, interaction: interaction, presentation: theme))
        XCTAssertEqual(albumRow.mediaChrome?.marks?.paid?.count.attributedString.string, "6")
    }

    func testMessageEffectMarkShowsAcrossRowKindsAndRenderModes() throws {
        try cardContext { _, peer, interaction in
            let file = localTestFile(9, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
            let voice = localTestFile(4, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
            let effect = AvailableMessageEffects.MessageEffect(id: 7, isPremium: false, emoticon: "🎉", staticIcon: nil, effectSticker: .init(file), effectAnimation: .init(file))
            let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
            for (index, media) in ([localTestPhoto(10), file, voice, contact] as [Media]).enumerated() {
                for render: ChatItemRenderType in [.bubble, .list] {
                    let message = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: .Incoming, author: peer, media: [media], peers: SimpleDictionary([peer.id: peer]))
                    let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(messageEffect: effect)))
                    let item = try XCTUnwrap(ChatLoomHistoryItems.compact(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil) as? any ChatCompactListRow)
                    _ = item.makeSize(460, oldWidth: 0)
                    let chrome = item.listChrome?.drawing(row: item, header: nil, stamp: .zero) ?? (item as? any ChatCompactMediaChromeRow)?.drawnMediaChrome
                    XCTAssertEqual((chrome?.families ?? (item as? ChatCompactCardItem)?.drawnBubble(width: 460, textOffset: 0, backingScale: 2)?.families)?.contains(.effects), true, "\(index) \(render)")
                }
            }
        }
    }

    func testPaidMediaPreviewsAreDustedTilesWithUnlockButtonAndCaptionSupport() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            func paidMsg(_ media: TelegramMediaPaidContent, text: String = "") -> Message {
                makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                    flags: [.Incoming], author: peer, text: text, media: [media], peers: SimpleDictionary([peer.id: peer]))
            }
            for (count, name) in [(1, "single"), (2, "pair"), (3, "triple")] {
                let media = TelegramMediaPaidContent(amount: 50, extendedMedia: (0 ..< count).map { _ in paidPreview(640, 480) })
                XCTAssertTrue(ChatCompactMediaItem.isPreview(media))
                XCTAssertTrue(ChatCompactMediaItem.supportsPaid(media))
                let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(paidMsg(media), isRead: false), interaction: interaction, presentation: theme), name)
                _ = item.makeSize(460, oldWidth: 0)
                let paid = try XCTUnwrap(item.paidLayout, name)
                XCTAssertEqual(paid.previews.count, count, name)
                let overlay = try XCTUnwrap(paid.overlay, name)
                XCTAssertTrue(overlay.unlock, name)
                XCTAssertEqual(overlay.frame, item.geometry.media.roundedCenter(CGSize(width: overlay.text.layoutSize.width + 20, height: 30)), name)
                XCTAssertEqual(overlay.radius, 15, name)
                XCTAssertNotNil(item.paidPreviewImage, name)
                XCTAssertTrue(overlay.text.attributedString.string.contains("50"), name)
                let drawn = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: count, store: ChatLoomVisualStore(owner: nil), textOffset: 0), name)
                XCTAssertEqual(drawn.cells.map(\.frame), paid.previews.map { $0.rect.offsetBy(dx: item.geometry.media.minX, dy: item.geometry.media.minY) }, name)
                XCTAssertEqual(drawn.plates.first?.frame, overlay.frame, name)
            }

            let video = TelegramMediaPaidContent(amount: 25, extendedMedia: [paidPreview(480, 640, video: 12)])
            let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(paidMsg(video, text: "Caption"), isRead: false), interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertEqual(item.paidLayout?.overlay?.unlock, true)
            XCTAssertNotNil(item.caption)
        }
    }

    func testAMediaRowGoesAwayAfterItsGalleryParametersWereUsed() throws {
        try cardContext { _, peer, interaction in
            func released(_ media: Media, _ name: String, use: (ChatCompactMediaItem) -> [ChatMediaGalleryParameters]) throws {
                let message = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                                  flags: [.Incoming], author: peer, text: "", media: [media], peers: SimpleDictionary([peer.id: peer]))
                weak var row: ChatCompactMediaItem?
                try autoreleasepool {
                    let item = try XCTUnwrap(ChatCompactMediaItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme), name)
                    row = item
                    _ = item.makeSize(460, oldWidth: 0)
                    let parameters = use(item)
                    XCTAssertFalse(parameters.isEmpty, name)
                    for parameter in parameters { XCTAssertNotNil(parameter.bubbleCorners(), name) }
                }
                XCTAssertNil(row, name)
            }
            try released(localTestPhoto(1), "photo") { $0.cellParameters }
            try released(TelegramMediaPaidContent(amount: 5, extendedMedia: [.full(media: localTestPhoto(2))]), "paid") { $0.paidParameters }
        }
    }
}
