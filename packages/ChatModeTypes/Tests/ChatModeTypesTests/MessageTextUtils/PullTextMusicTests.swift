import Postbox
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class PullTextMusicTests: XCTestCase {
    func testTaggedTrackShowsTitleAndPerformer() {
        XCTAssertEqual(preview(title: "Yesterday", performer: "The Beatles"), "🎵 Yesterday - The Beatles")
    }

    func testMissingTagsLeaveTheOtherTagOrTheFileName() {
        for missing: String? in [nil, "", " \t", "\n", "\u{00A0}"] {
            XCTAssertEqual(preview(title: missing, performer: missing), "🎵 track01.mp3")
            XCTAssertEqual(preview(title: "Yesterday", performer: missing), "🎵 Yesterday")
            XCTAssertEqual(preview(title: missing, performer: "The Beatles"), "🎵 The Beatles")
        }
        XCTAssertEqual(preview(title: " \t", performer: "\u{00A0}"), "🎵 track01.mp3")
        XCTAssertEqual(preview(title: "🎼  No. 5", performer: nil), "🎵 🎼  No. 5")
    }

    private func preview(title: String?, performer: String?) -> String {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 10,
                                     attributes: [.FileName(fileName: "track01.mp3"), .Audio(isVoice: false, duration: 180, title: title, performer: performer, waveform: nil)], alternativeRepresentations: [])
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil,
                              text: "", attributes: [], media: [file],
                              peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                              associatedThreadInfo: nil, associatedStories: [:])
        return pullText(from: message).string as String
    }
}
