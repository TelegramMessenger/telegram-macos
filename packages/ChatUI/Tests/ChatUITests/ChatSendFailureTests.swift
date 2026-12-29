import Foundation
import TelegramCore
import XCTest
@testable import ChatUI

final class ChatSendFailureTests: ChatEnglishUITestCase {
    func testPhotoFileName() {
        let photoTimestamp: Int32 = 1_700_000_000
        let photoFormatter = DateFormatter()
        photoFormatter.locale = Locale(identifier: "en_US_POSIX")
        photoFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let expectedPhotoName = "photo_\(photoFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(photoTimestamp))))_42.jpg"
        XCTAssertEqual(ChatPhotoSaveAction.fileName(timestamp: photoTimestamp, messageId: 42), expectedPhotoName)
    }

    func testChatPhotoSaveActionFiltersDeduplicatesSortsAndPicksLargestRepresentation() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let smallRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let largeRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 800, height: 600), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [smallRep, largeRep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

        func msg(id: Int32, timestamp: Int32, media: [EngineRawMedia] = [image], attrs: [EngineMessage.Attribute] = []) -> EngineRawMessage {
            makeChatTestMessage(
                stableId: UInt32(id), id: EngineMessage.Id(peerId: peerId, namespace: 0, id: id), timestamp: timestamp,
                attributes: attrs, media: media
            )
        }

        let m2 = msg(id: 2, timestamp: 200)
        let m1 = msg(id: 1, timestamp: 100)
        let dup = msg(id: 1, timestamp: 100)
        let noImage = msg(id: 3, timestamp: 150, media: [])
        let secret = msg(id: 4, timestamp: 160, attrs: [AutoremoveTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)])

        let items = ChatPhotoSaveAction.items(from: [m2, noImage, secret, m1, dup], cachedData: nil)
        XCTAssertEqual(items.map(\.message.id.id), [1, 2])
        XCTAssertEqual(items[0].representation.dimensions.width, 800)
        XCTAssertEqual(items[0].representation.dimensions.height, 600)
    }

    func testChatMessageTimecodeMediaDuration() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 10), partialReference: nil, resource: EmptyMediaResource(),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                      mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 125, size: PixelDimensions(width: 640, height: 480), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])
        let gif = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 11), partialReference: nil, resource: EmptyMediaResource(),
                                    previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                    mimeType: "video/mp4", size: 1024, attributes: [.Animated, .Video(duration: 10, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                    alternativeRepresentations: [])

        func msg(id: Int32, media: [EngineRawMedia], replyTo: EngineRawMessage? = nil) -> EngineRawMessage {
            var attrs: [EngineMessage.Attribute] = []
            var associated = EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>()
            if let replyTo {
                attrs.append(ReplyMessageAttribute(messageId: replyTo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                associated[replyTo.id] = replyTo
            }
            return makeChatTestMessage(
                stableId: UInt32(id), id: EngineMessage.Id(peerId: peerId, namespace: 0, id: id), timestamp: 100, attributes: attrs,
                media: media, associatedMessages: associated
            )
        }

        let videoMsg = msg(id: 1, media: [video])
        let gifMsg = msg(id: 2, media: [gif])
        let replyToVideo = msg(id: 3, media: [], replyTo: videoMsg)
        let plain = msg(id: 4, media: [])

        XCTAssertEqual(ChatMessageTimecode.mediaDuration(for: EngineMessage(videoMsg)), 125)
        XCTAssertNil(ChatMessageTimecode.mediaDuration(for: EngineMessage(gifMsg)))
        XCTAssertEqual(ChatMessageTimecode.mediaDuration(for: EngineMessage(replyToVideo)), 125)
        XCTAssertNil(ChatMessageTimecode.mediaDuration(for: EngineMessage(plain)))
    }
}
