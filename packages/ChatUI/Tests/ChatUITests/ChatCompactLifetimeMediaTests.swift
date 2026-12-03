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
    private func lifetimePhoto(_ id: Int64) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id),
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation],
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func lifetimeVideo(_ id: Int64, round: Bool) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                          attributes: [.Video(duration: 6, size: PixelDimensions(width: 640, height: 360), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                          alternativeRepresentations: [])
    }

    func testExpiredMediaAndSelfDestructingPhotosBecomeCentredServiceLines() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let me = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let clear: [MessageAttribute] = [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)]
        let cases: [(Media, [MessageAttribute], Bool, String)] = [
            (TelegramMediaExpiredContent(data: .image), [], true, "Expired photo"),
            (TelegramMediaExpiredContent(data: .file), [], true, "Expired video"),
            (TelegramMediaExpiredContent(data: .voiceMessage), [], true, "voice message has expired"),
            (TelegramMediaExpiredContent(data: .videoMessage), [], false, "video message has expired"),
            (lifetimePhoto(1), clear, true, "Friend sent you a self-destructing photo. Please view it on your mobile."),
            (lifetimePhoto(2), clear, false, "Me sent a self-destructing photo."),
            (lifetimeVideo(3, round: false), clear, true, "Friend sent you a self-destructing video. Please view it on your mobile device."),
            (lifetimeVideo(4, round: false), clear, false, "Me sent a self-destructing video.")
        ]
        for (index, (media, attributes, incoming, expected)) in cases.enumerated() {
            let message = bubbleMessage(id: Int32(index + 1), flags: incoming ? [.Incoming] : [], peer: peer, author: incoming ? peer : me, media: [media], attributes: attributes)
            let entry = bubbleEntry(message)
            XCTAssertTrue(ChatLoomHistoryServiceItem.handles(entry), expected)
            let rows = prepareRows([entry], interaction: interaction)
            XCTAssertEqual(rows.count, 1)
            let row = try XCTUnwrap(rows.first as? ChatLoomHistoryServiceItem, expected)
            XCTAssertEqual(row.accessibilityLabel, expected)
        }
    }

    func testSelfDestructingRoundVideosAndOtherChatsKeepTheirOwnRows() throws {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let clear: [MessageAttribute] = [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)]
        let round = bubbleEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [lifetimeVideo(5, round: true)], attributes: clear))
        XCTAssertFalse(ChatLoomHistoryServiceItem.handles(round))
        let groupLike = user(PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), name: "Group")
        let inGroup = bubbleEntry(bubbleMessage(flags: [.Incoming], peer: groupLike, author: peer, media: [lifetimePhoto(6)], attributes: clear))
        XCTAssertFalse(ChatLoomHistoryServiceItem.handles(inGroup))
        let plain = bubbleEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [lifetimePhoto(7)]))
        XCTAssertFalse(ChatLoomHistoryServiceItem.handles(plain))
    }
}
