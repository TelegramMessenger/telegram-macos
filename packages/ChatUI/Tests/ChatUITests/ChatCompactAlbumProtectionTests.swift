import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testCopyProtectedFileAlbumMarksEveryTrackProtected() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let info = MessageGroupInfo(stableId: 9)
        for protected in [false, true] {
            let messages: [Message] = [41, 42].map { id in
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(id)), partialReference: nil,
                                             resource: LocalFileMediaResource(fileId: Int64(id)), previewRepresentations: [], videoThumbnails: [],
                                             immediateThumbnailData: nil, mimeType: "application/pdf", size: 4096,
                                             attributes: [.FileName(fileName: "report\(id).pdf")], alternativeRepresentations: [])
                var message = bubbleMessage(id: Int32(id), flags: protected ? [.Incoming, .CopyProtected] : [.Incoming], peer: peer, author: peer, media: [file])
                message = Message(stableId: message.stableId, stableVersion: 0, id: message.id, globallyUniqueId: nil, groupingKey: Int64(info.stableId), groupInfo: info,
                                  threadId: nil, timestamp: message.timestamp, flags: message.flags, tags: [], globalTags: [], localTags: [], customTags: [],
                                  forwardInfo: nil, author: peer, text: "", attributes: [], media: [file], peers: message.peers,
                                  associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                return message
            }
            let entry = ChatHistoryEntry.groupedPhotos(messages.map { bubbleEntry($0) }, groupInfo: info)
            let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme),
                                     "protected \(protected)")
            XCTAssertEqual(item.visualCells.count, 2)
            XCTAssertTrue(item.visualCells.allSatisfy { $0.parameters.isProtected == protected }, "protected \(protected)")
        }
    }
}
