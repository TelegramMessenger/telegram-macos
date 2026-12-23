import Foundation
@testable import ChatHeaderPanels
import Postbox
import TelegramCore
import XCTest

final class ChatBotAdMediaTests: XCTestCase {
    func testBotAdPhotosAndVideosAreDrawnStillsAndNothingFallsBackToANativeView() {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 31), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = file(31, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let gif = file(32, "video/mp4", [.Animated, .Video(duration: 2, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertTrue(ChatBotAdContent.drawnMedia(message(photo)) is TelegramMediaImage)
        XCTAssertTrue(ChatBotAdContent.drawnMedia(message(video)) is TelegramMediaFile)
        XCTAssertNil(ChatBotAdContent.drawnMedia(message(nil)))
        XCTAssertTrue(ChatBotAdContent.showsPlay(video))
        XCTAssertFalse(ChatBotAdContent.showsPlay(gif))
        XCTAssertFalse(ChatBotAdContent.showsPlay(photo))
        XCTAssertEqual(ChatBotAdContent.mediaDimensions(video), CGSize(width: 640, height: 360))
    }

    func testSpoileredBotAdMediaIsHiddenUnderItsOwnImageKey() {
        let video = file(33, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let plain = message(video)
        let spoilered = message(video, attributes: [MediaSpoilerMessageAttribute()])
        XCTAssertFalse(ChatBotAdContent.hidesMedia(plain))
        XCTAssertTrue(ChatBotAdContent.hidesMedia(spoilered))
        XCTAssertNotEqual(ChatBotAdContent.mediaKey(plain, media: video, hidden: false), ChatBotAdContent.mediaKey(spoilered, media: video, hidden: true))
    }

    private func message(_ media: Media?, attributes: [MessageAttribute] = []) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        return makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, flags: [.Incoming],
                                   attributes: attributes, media: media.map { [$0] } ?? [])
    }

    private func file(_ id: Int64, _ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil,
                          attributes: attributes, alternativeRepresentations: [])
    }
}
