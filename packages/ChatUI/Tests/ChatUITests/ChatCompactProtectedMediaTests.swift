import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func protectedTestDocument() -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_910_001), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_910_001),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: 1000,
                          attributes: [.FileName(fileName: "report.pdf")], alternativeRepresentations: [])
    }

    func testWebpageDocumentsAreCopyProtectedExactlyInProtectedChats() throws {
        installPreviewHooks()
        try cardContext { _, peer, interaction in
            for protected in [false, true] {
                var peers = SimpleDictionary<PeerId, Peer>()
                peers[peer.id] = peer
                let game = TelegramMediaGame(gameId: 9_910_010, accessHash: 1, name: "docgame", title: "Doc Game", description: "A game with a document", image: nil, file: protectedTestDocument())
                let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil,
                                      groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: protected ? [.Incoming, .CopyProtected] : [.Incoming],
                                      tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: [game], peers: peers,
                                      associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
                _ = item.makeSize(460, oldWidth: 0)
                let layout = try XCTUnwrap(item.webpageLayout as? WPMediaLayout, "protected \(protected)")
                let parameters = try XCTUnwrap(layout.parameters as? ChatFileLayoutParameters)
                XCTAssertEqual(parameters.isCopyProtected, protected)
                XCTAssertEqual(parameters.isProtected, protected)
            }
        }
    }
}
