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
    private func protectedPhoto(_ id: Int64) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id),
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation],
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func protectedMessage(_ id: Int32, peer: TelegramUser, media: Media, protected: Bool, group: MessageGroupInfo? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000,
                       flags: protected ? [.Incoming, .CopyProtected] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                       author: peer, text: "", attributes: [], media: [media], peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testCopyProtectedPhotosAlbumsAndRoundVideosAreMarkedProtected() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 90), partialReference: nil, resource: LocalFileMediaResource(fileId: 90),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                                      attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])
        for protected in [false, true] {
            let single = bubbleEntry(protectedMessage(1, peer: peer, media: protectedPhoto(1), protected: protected))
            let photo = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: single, interaction: interaction, presentation: theme))
            XCTAssertTrue(photo.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "photo \(protected)")

            let info = MessageGroupInfo(stableId: 5)
            let album = ChatHistoryEntry.groupedPhotos([2, 3].map { bubbleEntry(protectedMessage(Int32($0), peer: peer, media: protectedPhoto(Int64($0)), protected: protected, group: info)) }, groupInfo: info)
            let grouped = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: album, interaction: interaction, presentation: theme))
            XCTAssertEqual(grouped.visualCells.count, 2)
            XCTAssertTrue(grouped.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "album \(protected)")

            let video = bubbleEntry(protectedMessage(4, peer: peer, media: round, protected: protected))
            let circle = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: video, interaction: interaction, presentation: theme))
            XCTAssertEqual(circle.parameters.isProtected, protected, "round \(protected)")
        }
    }
}
