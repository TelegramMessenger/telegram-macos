import TelegramCore
import XCTest
@testable import ChatModeTypes

final class PullTextWebpageTests: XCTestCase {
    func testLinkPreviewEmojiFollowsTheFileAndTheMediaViewType() {
        func video(_ flags: TelegramMediaVideoFlags) -> [TelegramMediaFileAttribute] { [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)] }
        func shown(_ mimeType: String, _ attributes: [TelegramMediaFileAttribute], _ type: MessageTextMediaViewType = .emoji) -> String { pullText(from: message(previewing: file(mimeType: mimeType, attributes: attributes)), mediaViewType: type).string as String }
        XCTAssertEqual(shown("video/mp4", video([])), "📹 https://example.com/clip")
        XCTAssertEqual(shown("image/png", []), "🖼 https://example.com/clip")
        XCTAssertEqual(shown("video/mp4", video([.instantRoundVideo])), "https://example.com/clip")
        XCTAssertEqual(shown("image/png", [], .text), "https://example.com/clip")
    }

    private func file(mimeType: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: 10, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(previewing file: TelegramMediaFile) -> EngineRawMessage {
        let content = TelegramMediaWebpageLoadedContent(url: "https://example.com/clip", displayUrl: "example.com/clip", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: file, story: nil, attributes: [], instantPage: nil)
        let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 2), content: .Loaded(content))
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        return MessageTextTestFixtures.message(peerId: peerId, text: "https://example.com/clip", media: [webpage])
    }
}
