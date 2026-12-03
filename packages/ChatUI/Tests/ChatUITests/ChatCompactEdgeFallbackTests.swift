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
    func testSearchHighlightKeepsCaptionedMediaRowsAndMarksTheFoundText() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let document = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 41), partialReference: nil, resource: LocalFileMediaResource(fileId: 41),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: 4096,
                                         attributes: [.FileName(fileName: "report.pdf")], alternativeRepresentations: [])
        let base = bubbleMessage(id: 8, flags: [.Incoming], peer: peer, author: peer, media: [document])
        let message = Message(stableId: base.stableId, stableVersion: 0, id: base.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                              timestamp: base.timestamp, flags: base.flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                              text: "the quarterly report", attributes: [], media: [document], peers: base.peers, associatedMessages: SimpleDictionary(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let additional = MessageEntryAdditionalData(highlightFoundText: HighlightFoundText(query: "quarterly", isMessage: true))
        XCTAssertTrue(ChatCompactChrome.admitsLog(additional, interaction: interaction))
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, additional))
        XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))

        let caption = NSAttributedString(string: "the quarterly report")
        let marked = try XCTUnwrap(ChatCompactCaption.decorations(caption, presentation: theme, incoming: true, bubbled: true,
                                                                  interactions: TextViewInteractions(), searchQuery: "quarterly"))
        XCTAssertEqual(marked.highlight?.range, NSRange(location: 4, length: 9))
        XCTAssertNil(ChatCompactCaption.decorations(caption, presentation: theme, incoming: true, bubbled: true, interactions: TextViewInteractions()))
    }

    func testBigEmojiWithSpacesAndNewlinesStaysAStickerStyleRow() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let base = bubbleMessage(id: 9, flags: [.Incoming], peer: peer, author: peer, media: [])
        for text in ["😀 😀", "😀\n😀", "😀"] {
            let message = Message(stableId: base.stableId, stableVersion: 0, id: base.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                                  timestamp: base.timestamp, flags: base.flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                                  text: text, attributes: [], media: [], peers: base.peers, associatedMessages: SimpleDictionary(),
                                  associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            XCTAssertNotNil(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme), text)
        }
    }
}
