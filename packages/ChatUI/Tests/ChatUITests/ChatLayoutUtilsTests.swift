import Foundation
import TelegramCore
import TelegramMedia
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

final class ChatLayoutUtilsTests: XCTestCase {
    private let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "🙂", packReference: nil, maskData: nil)

    private func photo(_ width: Int32, _ height: Int32, id: Int64 = 1) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(_ mime: String = "application/octet-stream", size: Int64? = nil, attrs: [TelegramMediaFileAttribute] = [], preview: [TelegramMediaImageRepresentation] = []) -> TelegramMediaFile {
        makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), resource: LocalFileMediaResource(fileId: 1), previewRepresentations: preview, mimeType: mime, size: size, attributes: attrs)
    }

    private func videoAttr(_ w: Int32, _ h: Int32, flags: TelegramMediaVideoFlags = []) -> TelegramMediaFileAttribute {
        .Video(duration: 5, size: PixelDimensions(width: w, height: h), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)
    }

    func testIsChatStaticStickerBoundaries() {
        let cases: [(TelegramMediaFile, Bool)] = [
            (file("image/webp", size: nil, attrs: [stickerAttr]), true),
            (file("image/webp", size: 200 * 1024, attrs: [stickerAttr]), true),
            (file("image/webp", size: 512 * 1024, attrs: [stickerAttr]), true),
            (file("image/webp", size: 512 * 1024 + 1, attrs: [stickerAttr]), false),
            (file("image/png", size: 400 * 1024, attrs: [stickerAttr]), false),
            (file("image/webp", size: 400 * 1024), false),
            (file("image/webp", size: 400 * 1024, attrs: [stickerAttr, .Animated]), false),
            (file("image/webp", size: 400 * 1024, attrs: [stickerAttr, .Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)]), false),
            (file("image/webp", size: 400 * 1024, attrs: [stickerAttr, videoAttr(512, 512)]), false)
        ]
        for (item, expected) in cases { XCTAssertEqual(item.isChatStaticSticker, expected) }
    }

    func testContentSizeAcrossMediaKinds() {
        let emptyPhoto = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let thumb = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 90), resource: LocalFileMediaResource(fileId: 9), progressiveSizes: [], immediateThumbnailData: nil)
        let animSticker = file("application/x-tgsticker", attrs: [.FileName(fileName: "s.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 256))])
        let staticThin = file("image/webp", size: 50_000, attrs: [stickerAttr, .ImageSize(size: PixelDimensions(width: 500, height: 20))])
        let plainMap = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let paidPortrait = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: PixelDimensions(width: 1120, height: 2560), immediateThumbnailData: nil, videoDuration: nil)])
        let paidMulti = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: PixelDimensions(width: 400, height: 300), immediateThumbnailData: nil, videoDuration: nil), .preview(dimensions: PixelDimensions(width: 400, height: 300), immediateThumbnailData: nil, videoDuration: nil)])

        let cases: [(EngineRawMedia, CGFloat, Bool, Bool, CGSize)] = [
            (photo(1120, 2560), 500, false, false, CGSize(width: 140, height: 320)),
            (photo(1120, 2560), 500, true, false, CGSize(width: 320, height: 320)),
            (photo(40, 30), 500, false, false, CGSize(width: 200, height: 150)),
            (photo(20, 400), 500, false, false, CGSize(width: 100, height: 320)),
            (photo(200, 20), 500, false, false, CGSize(width: 200, height: 46)),
            (photo(800, 600), 200, false, false, CGSize(width: 200, height: 150)),
            (emptyPhoto, 500, false, false, CGSize(width: 320, height: 320)),
            (emptyPhoto, 180, false, false, CGSize(width: 180, height: 180)),
            (file("audio/ogg", attrs: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]), 380, false, false, CGSize(width: 380, height: 40)),
            (file("audio/mpeg", attrs: [.Audio(isVoice: false, duration: 120, title: "Song", performer: "Artist", waveform: nil)]), 380, false, false, CGSize(width: 380, height: 40)),
            (file("video/webm"), 500, false, false, CGSize(width: 208, height: 208)),
            (file("video/webm", attrs: [videoAttr(0, 0)]), 500, false, false, CGSize(width: 208, height: 208)),
            (file("video/webm", attrs: [videoAttr(512, 256)]), 500, false, false, CGSize(width: 208, height: 104)),
            (file("video/webm", attrs: [videoAttr(512, 256)]), 500, false, true, CGSize(width: 500, height: 70)),
            (file("video/webm", attrs: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "🙂", packReference: nil), .ImageSize(size: PixelDimensions(width: 100, height: 50))]), 500, false, false, CGSize(width: 112, height: 56)),
            (animSticker, 500, false, false, CGSize(width: 208, height: 104)),
            (animSticker, 500, false, true, CGSize(width: 500, height: 70)),
            (file("application/x-tgsticker", attrs: [.FileName(fileName: "e.tgs"), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "⭐", packReference: nil)]), 500, false, false, CGSize(width: 112, height: 112)),
            (file("image/webp", size: 50_000, attrs: [stickerAttr]), 500, false, false, CGSize(width: 208, height: 208)),
            (file("image/webp", size: 50_000, attrs: [stickerAttr, .FileName(fileName: "telegram-animoji.tgs")]), 500, false, false, CGSize(width: 112, height: 112)),
            (staticThin, 500, false, false, CGSize(width: 208, height: 40)),
            (staticThin, 500, false, true, CGSize(width: 500, height: 70)),
            (file("video/mp4", attrs: [videoAttr(384, 384, flags: [.instantRoundVideo])]), 500, false, false, CGSize(width: 280, height: 280)),
            (file("video/mp4", attrs: [videoAttr(640, 360)]), 500, false, false, CGSize(width: 420, height: 236)),
            (file("video/mp4", attrs: [videoAttr(640, 360)]), 300, false, false, CGSize(width: 300, height: 168)),
            (file("video/mp4", attrs: [videoAttr(360, 640)]), 500, false, false, CGSize(width: 180, height: 320)),
            (file("video/mp4", attrs: [videoAttr(360, 640)]), 500, true, false, CGSize(width: 320, height: 320)),
            (file("video/mp4", attrs: [videoAttr(200, 100)]), 500, false, false, CGSize(width: 420, height: 210)),
            (file("video/mp4", attrs: [videoAttr(20, 20)]), 500, false, false, CGSize(width: 320, height: 320)),
            (file("video/mp4", attrs: [.Animated]), 500, false, false, CGSize(width: 300, height: 300)),
            (file("image/GIF", attrs: [.Animated, .ImageSize(size: PixelDimensions(width: 200, height: 150))]), 350, false, false, CGSize(width: 350, height: 70)),
            (file("application/pdf", preview: [thumb]), 350, false, false, CGSize(width: 350, height: 70)),
            (file("application/pdf"), 350, false, false, CGSize(width: 350, height: 40)),
            (plainMap, 500, false, false, CGSize(width: 320, height: 120)),
            (plainMap, 200, false, false, CGSize(width: 200, height: 120)),
            (TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil)), 500, false, false, CGSize(width: 500, height: 60)),
            (TelegramMediaGame(gameId: 1, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: file("video/mp4", attrs: [videoAttr(640, 360)])), 500, false, false, CGSize(width: 420, height: 236)),
            (TelegramMediaGame(gameId: 2, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: nil), 500, false, false, CGSize(width: 500, height: 40)),
            (TelegramMediaDice(emoji: "🎲"), 500, false, false, CGSize(width: 128, height: 128)),
            (paidPortrait, 500, false, false, CGSize(width: 140, height: 320)),
            (paidPortrait, 500, true, false, CGSize(width: 320, height: 320)),
            (TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: PixelDimensions(width: 40, height: 30), immediateThumbnailData: nil, videoDuration: nil)]), 500, false, false, CGSize(width: 200, height: 150)),
            (TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)]), 500, false, false, CGSize(width: 320, height: 320)),
            (TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: photo(800, 600))]), 500, false, false, CGSize(width: 320, height: 240)),
            (paidMulti, 500, false, false, CGSize(width: 500, height: 40)),
            (TelegramMediaAction(action: .unknown), 310, false, false, CGSize(width: 310, height: 40))
        ]
        for (media, width, hasText, isFile, expected) in cases {
            XCTAssertEqual(ChatLayoutUtils.contentSize(for: media, with: width, hasText: hasText, isFile: isFile), expected)
        }

        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let grouped = GroupedLayout([1, 2].map { id in makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(id)), groupingKey: 1, timestamp: 0, flags: [.Incoming], media: [photo(800, 600, id: Int64(10 + id))]) })
        let groupedSize = ChatLayoutUtils.contentSize(for: paidMulti, with: 500, groupedLayout: grouped, spacing: 2)
        XCTAssertEqual(groupedSize, grouped.dimensions)
        XCTAssertTrue(groupedSize.width > 0 && groupedSize.height > 0)
    }

    func testContentKindAndLoomMediaViewKindSelection() {
        let video = file("video/mp4", attrs: [videoAttr(640, 360)])
        let animated = [TelegramMediaFileAttribute.Animated, videoAttr(320, 240)]
        XCTAssertFalse(ChatLoomVisualBubble.supports(file("image/GIF", attrs: animated)))
        XCTAssertTrue(ChatLoomVisualBubble.supports(file("video/mp4", attrs: animated)))
        let cases: [(EngineRawMedia, ChatMediaContentKind, ChatLoomMediaView.Kind)] = [
            (photo(400, 300), .interactive, .visual),
            (file("image/webp", size: 50_000, attrs: [stickerAttr]), .sticker, .sticker),
            (file("video/mp4", attrs: [videoAttr(384, 384, flags: [.instantRoundVideo])]), .instantVideo, .round),
            (video, .interactive, .visual),
            (file("video/mp4", attrs: [.Animated, videoAttr(320, 240)]), .interactive, .visual),
            (file("image/gif", attrs: [.Animated]), .file, .file),
            (file("audio/ogg", attrs: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]), .voice, .voice),
            (file("audio/mpeg", attrs: [.Audio(isVoice: false, duration: 120, title: "T", performer: "P", waveform: nil)]), .music, .music),
            (file("application/pdf"), .file, .file),
            (TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil), .map, .visual),
            (TelegramMediaDice(emoji: "🎲"), .unsupported, .none)
        ]
        for (media, contentKind, viewKind) in cases {
            XCTAssertEqual(ChatLayoutUtils.contentKind(for: media), contentKind)
            XCTAssertEqual(ChatLoomMediaView.kind(for: media), viewKind)
        }
        XCTAssertEqual(ChatLoomMediaView.kind(for: video, isFile: true), .file)
        XCTAssertEqual(ChatLoomMediaView.kind(for: TelegramMediaAction(action: .unknown)), .none)
    }
}
