import Cocoa
import FoundationUtils
import Postbox
import TelegramCore
import TelegramMediaUtils
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatLayoutUtilsTests: XCTestCase {
    private func makePhoto(width: Int32, height: Int32, id: Int64 = 1) -> TelegramMediaImage {
        let rep = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: width, height: height),
            resource: LocalFileMediaResource(fileId: id),
            progressiveSizes: [],
            immediateThumbnailData: nil
        )
        return TelegramMediaImage(
            imageId: MediaId(namespace: 0, id: id),
            representations: [rep],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    }

    private func makeFile(
        id: Int64 = 1,
        mimeType: String = "application/octet-stream",
        size: Int64? = nil,
        attributes: [TelegramMediaFileAttribute] = [],
        previewRepresentations: [TelegramMediaImageRepresentation] = []
    ) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: 0, id: id),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: id),
            previewRepresentations: previewRepresentations,
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: size,
            attributes: attributes,
            alternativeRepresentations: []
        )
    }

    private func makeMessage(id: Int32, media: Media) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        return Message(
            stableId: UInt32(id),
            stableVersion: 0,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: 1,
            groupInfo: nil,
            threadId: nil,
            timestamp: 0,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: [],
            media: [media],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testIsChatStaticStickerBoundaries() {
        let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "🙂", packReference: nil, maskData: nil)
        XCTAssertTrue(makeFile(mimeType: "image/webp", size: nil, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertTrue(makeFile(mimeType: "image/webp", size: 200 * 1024, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertTrue(makeFile(mimeType: "image/webp", size: 300 * 1024, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertTrue(makeFile(mimeType: "image/webp", size: 512 * 1024, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/webp", size: 512 * 1024 + 1, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/png", size: 400 * 1024, attributes: [stickerAttr]).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/webp", size: 400 * 1024, attributes: []).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/webp", size: 400 * 1024, attributes: [stickerAttr, .Animated]).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/webp", size: 400 * 1024, attributes: [stickerAttr, .Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)]).isChatStaticSticker)
        XCTAssertFalse(makeFile(mimeType: "image/webp", size: 400 * 1024, attributes: [stickerAttr, .Video(duration: 1, size: PixelDimensions(width: 512, height: 512), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]).isChatStaticSticker)
    }

    func testImageContentSize() {
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 1120, height: 2560), with: 500), NSSize(width: 140, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 1120, height: 2560), with: 500, hasText: true), NSSize(width: 320, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 40, height: 30), with: 500), NSSize(width: 200, height: 150))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 20, height: 400), with: 500), NSSize(width: 100, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 200, height: 20), with: 500), NSSize(width: 200, height: 46))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: makePhoto(width: 800, height: 600), with: 200), NSSize(width: 200, height: 150))

        let emptyPhoto = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: emptyPhoto, with: 500), NSSize(width: 320, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: emptyPhoto, with: 180), NSSize(width: 180, height: 180))
    }

    func testStickerAndAudioFileContentSize() {
        let voice = makeFile(mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: voice, with: 380), NSSize(width: 380, height: 40))

        let music = makeFile(mimeType: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 120, title: "Song", performer: "Artist", waveform: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: music, with: 380), NSSize(width: 380, height: 40))

        let webmNoDim = makeFile(mimeType: "video/webm")
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: webmNoDim, with: 500), NSSize(width: 208, height: 208))

        let webmZeroDim = makeFile(mimeType: "video/webm", attributes: [.Video(duration: 2, size: PixelDimensions(width: 0, height: 0), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: webmZeroDim, with: 500), NSSize(width: 208, height: 208))

        let webmSized = makeFile(mimeType: "video/webm", attributes: [.Video(duration: 2, size: PixelDimensions(width: 512, height: 256), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: webmSized, with: 500), NSSize(width: 208, height: 104))

        let customEmojiWebm = makeFile(mimeType: "video/webm", attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "🙂", packReference: nil), .ImageSize(size: PixelDimensions(width: 100, height: 50))])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: customEmojiWebm, with: 500), NSSize(width: 112, height: 56))

        let animSticker = makeFile(mimeType: "application/x-tgsticker", attributes: [.FileName(fileName: "s.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 256))])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: animSticker, with: 500), NSSize(width: 208, height: 104))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: animSticker, with: 500, webpIsFile: true), NSSize(width: 500, height: 70))

        let animCustomEmoji = makeFile(mimeType: "application/x-tgsticker", attributes: [.FileName(fileName: "e.tgs"), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "⭐", packReference: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: animCustomEmoji, with: 500), NSSize(width: 112, height: 112))

        let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "🙂", packReference: nil, maskData: nil)
        let staticNoDim = makeFile(mimeType: "image/webp", size: 50_000, attributes: [stickerAttr])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: staticNoDim, with: 500), NSSize(width: 208, height: 208))

        let staticAnimoji = makeFile(mimeType: "image/webp", size: 50_000, attributes: [stickerAttr, .FileName(fileName: "telegram-animoji.tgs")])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: staticAnimoji, with: 500), NSSize(width: 112, height: 112))

        let staticThin = makeFile(mimeType: "image/webp", size: 50_000, attributes: [stickerAttr, .ImageSize(size: PixelDimensions(width: 500, height: 20))])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: staticThin, with: 500), NSSize(width: 208, height: 40))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: staticThin, with: 500, webpIsFile: true), NSSize(width: 500, height: 70))
    }

    func testVideoAnimatedAndDocumentFileContentSize() {
        let roundVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 10, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: roundVideo, with: 500), NSSize(width: 280, height: 280))

        let landscapeVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 10, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: landscapeVideo, with: 500), NSSize(width: 420, height: 236))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: landscapeVideo, with: 300), NSSize(width: 300, height: 168))

        let portraitVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 10, size: PixelDimensions(width: 360, height: 640), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: portraitVideo, with: 500), NSSize(width: 180, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: portraitVideo, with: 500, hasText: true), NSSize(width: 320, height: 320))

        let smallVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 4, size: PixelDimensions(width: 200, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: smallVideo, with: 500), NSSize(width: 420, height: 210))

        let tinyVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 4, size: PixelDimensions(width: 20, height: 20), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: tinyVideo, with: 500), NSSize(width: 320, height: 320))

        let zeroDimAnimated = makeFile(mimeType: "video/mp4", attributes: [.Animated])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: zeroDimAnimated, with: 500), NSSize(width: 300, height: 300))

        let gifFile = makeFile(mimeType: "image/GIF", attributes: [.Animated, .ImageSize(size: PixelDimensions(width: 200, height: 150))])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: gifFile, with: 350), NSSize(width: 350, height: 70))

        let thumbRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 90), resource: LocalFileMediaResource(fileId: 9), progressiveSizes: [], immediateThumbnailData: nil)
        let previewDoc = makeFile(mimeType: "application/pdf", previewRepresentations: [thumbRep])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: previewDoc, with: 350), NSSize(width: 350, height: 70))

        let plainDoc = makeFile(mimeType: "application/pdf")
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: plainDoc, with: 350), NSSize(width: 350, height: 40))
    }

    func testMapGameDicePaidAndFallbackContentSize() {
        let plainMap = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: plainMap, with: 500), NSSize(width: 320, height: 120))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: plainMap, with: 200), NSSize(width: 200, height: 120))

        let venueMap = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: venueMap, with: 500), NSSize(width: 500, height: 60))

        let gameFile = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 3, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let gameWithFile = TelegramMediaGame(gameId: 1, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: gameFile)
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: gameWithFile, with: 500), NSSize(width: 420, height: 236))

        let gameNoFile = TelegramMediaGame(gameId: 2, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: nil)
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: gameNoFile, with: 500), NSSize(width: 500, height: 40))

        let dice = TelegramMediaDice(emoji: "🎲")
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: dice, with: 500), NSSize(width: 128, height: 128))

        let paidPreviewPortrait = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: PixelDimensions(width: 1120, height: 2560), immediateThumbnailData: nil, videoDuration: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidPreviewPortrait, with: 500), NSSize(width: 140, height: 320))
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidPreviewPortrait, with: 500, hasText: true), NSSize(width: 320, height: 320))

        let paidPreviewSmall = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: PixelDimensions(width: 40, height: 30), immediateThumbnailData: nil, videoDuration: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidPreviewSmall, with: 500), NSSize(width: 200, height: 150))

        let paidPreviewNil = TelegramMediaPaidContent(amount: 10, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidPreviewNil, with: 500), NSSize(width: 320, height: 320))

        let paidFull = TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: makePhoto(width: 800, height: 600))])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidFull, with: 500), NSSize(width: 320, height: 240))

        let paidMulti = TelegramMediaPaidContent(amount: 10, extendedMedia: [
            .preview(dimensions: PixelDimensions(width: 400, height: 300), immediateThumbnailData: nil, videoDuration: nil),
            .preview(dimensions: PixelDimensions(width: 400, height: 300), immediateThumbnailData: nil, videoDuration: nil)
        ])
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: paidMulti, with: 500), NSSize(width: 500, height: 40))

        let grouped = GroupedLayout([
            makeMessage(id: 1, media: makePhoto(width: 800, height: 600, id: 10)),
            makeMessage(id: 2, media: makePhoto(width: 800, height: 600, id: 11))
        ])
        let groupedSize = ChatLayoutUtils.contentSize(for: paidMulti, with: 500, groupedLayout: grouped, spacing: 2)
        XCTAssertEqual(groupedSize, grouped.dimensions)
        XCTAssertGreaterThan(groupedSize.width, 0)
        XCTAssertGreaterThan(groupedSize.height, 0)

        let unknown = TelegramMediaAction(action: .unknown)
        XCTAssertEqual(ChatLayoutUtils.contentSize(for: unknown, with: 310), NSSize(width: 310, height: 40))
    }

    func testContentNodeSelection() {
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: makePhoto(width: 400, height: 300)) == ChatInteractiveContentView.self)

        let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "🙂", packReference: nil, maskData: nil)
        let staticSticker = makeFile(mimeType: "image/webp", size: 50_000, attributes: [stickerAttr])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: staticSticker) == StickerMediaContentView.self)

        let roundVideo = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: roundVideo) == ChatVideoMessageContentView.self)

        let video = makeFile(mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: video) == ChatInteractiveContentView.self)

        let mp4Animation = makeFile(mimeType: "video/mp4", attributes: [.Animated, .Video(duration: 3, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: mp4Animation) == ChatInteractiveContentView.self)

        let gifAnimation = makeFile(mimeType: "image/gif", attributes: [.Animated])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: gifAnimation) == ChatFileContentView.self)

        let voice = makeFile(mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: voice) == ChatVoiceContentView.self)

        let music = makeFile(mimeType: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 120, title: "T", performer: "P", waveform: nil)])
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: music) == ChatMusicContentView.self)

        let plain = makeFile(mimeType: "application/pdf")
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: plain) == ChatFileContentView.self)

        let map = TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: map) == ChatMapContentView.self)

        XCTAssertTrue(ChatLayoutUtils.contentNode(for: TelegramMediaDice(emoji: slotsEmoji)) == SlotsMediaContentView.self)
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: TelegramMediaDice(emoji: "🎲")) == ChatDiceContentView.self)

        let gameWithFile = TelegramMediaGame(gameId: 1, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: video)
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: gameWithFile) == ChatInteractiveContentView.self)

        let gameNoFile = TelegramMediaGame(gameId: 2, accessHash: 1, name: "g", title: "G", description: "D", image: nil, file: nil)
        XCTAssertTrue(ChatLayoutUtils.contentNode(for: gameNoFile) == ChatMediaContentView.self)

        XCTAssertTrue(ChatLayoutUtils.contentNode(for: TelegramMediaAction(action: .unknown)) == ChatMediaContentView.self)
    }

    func testContentSizeBenchmark() {
        let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "🙂", packReference: nil, maskData: nil)
        let samples: [Media] = [
            makePhoto(width: 1120, height: 2560, id: 1),
            makePhoto(width: 40, height: 30, id: 2),
            makeFile(id: 3, mimeType: "video/mp4", attributes: [.Video(duration: 12, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]),
            makeFile(id: 4, mimeType: "video/mp4", attributes: [.Video(duration: 8, size: PixelDimensions(width: 360, height: 640), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]),
            makeFile(id: 5, mimeType: "application/x-tgsticker", attributes: [.FileName(fileName: "s.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512))]),
            makeFile(id: 6, mimeType: "image/webp", size: 400_000, attributes: [stickerAttr, .ImageSize(size: PixelDimensions(width: 512, height: 384))]),
            makeFile(id: 7, mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]),
            TelegramMediaPaidContent(amount: 25, extendedMedia: [.preview(dimensions: PixelDimensions(width: 800, height: 1200), immediateThumbnailData: nil, videoDuration: nil)]),
            TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil),
            TelegramMediaDice(emoji: "🎲")
        ]
        var checksum: Int64 = 0
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< 5_000 {
            for media in samples {
                let s = ChatLayoutUtils.contentSize(for: media, with: 420, hasText: false)
                checksum &+= Int64(s.width) &+ Int64(s.height) * 7
            }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print(String(format: "ChatLayoutUtilsBench elapsed=%.4fs checksum=%lld", elapsed, checksum))
        XCTAssertEqual(checksum, 82_120_000)
    }
}
