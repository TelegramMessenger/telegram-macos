import Foundation
@testable import ChatHeaderPanels
import TelegramCore
import XCTest

final class ChatBotAdMediaTests: XCTestCase {
    func testBotAdPhotosAndVideosAreDrawnStillsAndNothingFallsBackToANativeView() {
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 31), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = file(31, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let gif = file(32, "video/mp4", [.Animated, .Video(duration: 2, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        XCTAssertEqual(ChatBotAdContent.drawnMedia(message(photo)), .image(photo))
        XCTAssertEqual(ChatBotAdContent.drawnMedia(message(video)), .file(video))
        XCTAssertNil(ChatBotAdContent.drawnMedia(message(nil)))
        XCTAssertTrue(ChatBotAdContent.showsPlay(.file(video)))
        XCTAssertFalse(ChatBotAdContent.showsPlay(.file(gif)))
        XCTAssertFalse(ChatBotAdContent.showsPlay(.image(photo)))
        XCTAssertEqual(ChatBotAdContent.mediaDimensions(.file(video)), CGSize(width: 640, height: 360))
    }

    func testSpoileredBotAdMediaIsHiddenUnderItsOwnImageKey() {
        let video = file(33, "video/mp4", [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let plain = message(video)
        let spoilered = message(video, attributes: [MediaSpoilerMessageAttribute()])
        XCTAssertFalse(ChatBotAdContent.hidesMedia(plain))
        XCTAssertTrue(ChatBotAdContent.hidesMedia(spoilered))
        XCTAssertNotEqual(ChatBotAdContent.mediaKey(plain, media: .file(video), hidden: false), ChatBotAdContent.mediaKey(spoilered, media: .file(video), hidden: true))
    }

    private func message(_ media: EngineRawMedia?, attributes: [EngineMessage.Attribute] = []) -> EngineMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        return EngineMessage(makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, flags: [.Incoming],
                                   attributes: attributes, media: media.map { [$0] } ?? []))
    }

    private func file(_ id: Int64, _ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil,
                          attributes: attributes, alternativeRepresentations: [])
    }
}
