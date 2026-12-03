import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListMediaPreviewNameTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func makePhoto(id: Int64, width: Int32 = 400, height: Int32 = 300) -> TelegramMediaImage {
        let rep = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: width, height: height),
            resource: LocalFileMediaResource(fileId: id),
            progressiveSizes: [],
            immediateThumbnailData: nil
        )
        return TelegramMediaImage(
            imageId: MediaId(namespace: 1, id: id),
            representations: [rep],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    }

    private func makeVideo(id: Int64, round: Bool = false) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: 2, id: id),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: id),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "video/mp4",
            size: 1024,
            attributes: [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
            alternativeRepresentations: []
        )
    }

    private func makeMessage(id: Int32, stableVersion: UInt32 = 7, media: [Media], attributes: [MessageAttribute] = []) -> Message {
        Message(
            stableId: UInt32(id),
            stableVersion: stableVersion,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1_700_000_000,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: attributes,
            media: media,
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testPreviewMediaNameEncodesRowIndexMessageMediaAndConcealment() {
        let photo = makePhoto(id: 99)
        let visible = makeMessage(id: 10, stableVersion: 3, media: [photo])
        let visibleName = ChatListLoomRows.previewMediaName(row: "chat:42", index: 0, message: visible, media: photo)
        XCTAssertEqual(visibleName, "chatlist-preview:chat:42#0#\(peerId.toInt64()).0.10.3.1.99.visible")

        let spoilered = makeMessage(id: 11, stableVersion: 4, media: [photo], attributes: [MediaSpoilerMessageAttribute()])
        let concealedName = ChatListLoomRows.previewMediaName(row: "chat:42", index: 2, message: spoilered, media: photo)
        XCTAssertEqual(concealedName, "chatlist-preview:chat:42#2#\(peerId.toInt64()).0.11.4.1.99.concealed")

        let noIdMedia = TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil)
        let noIdName = ChatListLoomRows.previewMediaName(row: "r", index: 1, message: visible, media: noIdMedia)
        XCTAssertEqual(noIdName, "chatlist-preview:r#1#\(peerId.toInt64()).0.10.3..visible")
    }

    func testChatListPreviewMediaFiltersLimitsAndOffsetsPaidMediaIds() {
        let p1 = makePhoto(id: 1)
        let v1 = makeVideo(id: 2)
        let round = makeVideo(id: 3, round: true)
        let p2 = makePhoto(id: 4)
        let spoilered = makeMessage(id: 100, media: [makePhoto(id: 5)], attributes: [MediaSpoilerMessageAttribute()])
        let paid = makeMessage(id: 200, media: [
            TelegramMediaPaidContent(amount: 10, extendedMedia: [
                .full(media: p1),
                .full(media: v1)
            ])
        ])
        let normal = makeMessage(id: 300, media: [round, p2])

        let all = chatListPreviewMedia([spoilered, paid, normal], size: ChatListLoomRows.previewMediaSize, limit: ChatListLoomRows.previewMediaLimit)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all[0].message.id.id, 200)
        XCTAssertEqual(all[0].media.id, p1.id)
        XCTAssertEqual(all[1].message.id.id, 201)
        XCTAssertEqual(all[1].media.id, v1.id)
        XCTAssertEqual(all[2].message.id.id, 300)
        XCTAssertEqual(all[2].media.id, p2.id)

        let capped = chatListPreviewMedia([paid, normal], size: ChatListLoomRows.previewMediaSize, limit: 2)
        XCTAssertEqual(capped.count, 2)
    }

    func testParsePreviewMediaNameValidatesPrefixFormatAndIndexBounds() {
        XCTAssertEqual(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#0#tail"), .init(row: "chat:42", index: 0))
        XCTAssertEqual(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:topic:9#2#a#b"), .init(row: "topic:9", index: 2))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("other:chat:42#0#tail"))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#-1#tail"))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#3#tail"))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#abc#tail"))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#0"))
        XCTAssertNil(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:#0#tail"))
    }

    func testMatchingPreviewMediaResolvesExactMatchAndRejectsStaleNames() throws {
        let p1 = makePhoto(id: 11)
        let p2 = makePhoto(id: 22)
        let msg1 = makeMessage(id: 1, stableVersion: 5, media: [p1])
        let msg2 = makeMessage(id: 2, stableVersion: 6, media: [p2])
        let validName = ChatListLoomRows.previewMediaName(row: "row-a", index: 1, message: msg2, media: p2)

        var requestedRow: String?
        let match = try XCTUnwrap(ChatListLoomRows.matchingPreviewMedia(for: validName) { row in
            requestedRow = row
            return row == "row-a" ? [msg1, msg2] : nil
        })
        XCTAssertEqual(requestedRow, "row-a")
        XCTAssertEqual(match.message.id, msg2.id)
        XCTAssertEqual(match.media.id, p2.id)

        XCTAssertNil(ChatListLoomRows.matchingPreviewMedia(for: validName) { _ in nil })
        XCTAssertNil(ChatListLoomRows.matchingPreviewMedia(for: validName) { _ in [msg1] })

        let stale = makeMessage(id: 2, stableVersion: 99, media: [p2])
        XCTAssertNil(ChatListLoomRows.matchingPreviewMedia(for: validName) { _ in [msg1, stale] })
    }
}
