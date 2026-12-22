import Postbox
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class PullTextWebpageTests: XCTestCase {
    func testVideoLinkPreviewUsesTheVideoEmoji() {
        let text = pullText(from: message(previewing: file(mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])))
        XCTAssertEqual(text.string as String, "📹 https://example.com/clip")
    }

    func testImageFileLinkPreviewUsesTheImageEmoji() {
        let text = pullText(from: message(previewing: file(mimeType: "image/png", attributes: [])))
        XCTAssertEqual(text.string as String, "🖼 https://example.com/clip")
    }

    func testRoundVideoLinkPreviewHasNoEmoji() {
        let text = pullText(from: message(previewing: file(mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])))
        XCTAssertEqual(text.string as String, "https://example.com/clip")
    }

    func testTextModeKeepsTheLinkUnchanged() {
        let text = pullText(from: message(previewing: file(mimeType: "image/png", attributes: [])), mediaViewType: .text)
        XCTAssertEqual(text.string as String, "https://example.com/clip")
    }

    private func file(mimeType: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: 10, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(previewing file: TelegramMediaFile) -> Message {
        let content = TelegramMediaWebpageLoadedContent(url: "https://example.com/clip", displayUrl: "example.com/clip", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: file, story: nil, attributes: [], instantPage: nil)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 2), content: .Loaded(content))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                       flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil,
                       text: "https://example.com/clip", attributes: [], media: [webpage],
                       peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }
}
