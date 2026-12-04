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
    func testWebPDocumentsAndStickersUseTheirMediaRows() throws {
        try cardContext { _, peer, interaction in
            let limit: Int64 = 512 * 1024
            let sticker = TelegramMediaFileAttribute.Sticker(displayText: "", packReference: nil, maskData: nil)
            let dimensions = TelegramMediaFileAttribute.ImageSize(size: PixelDimensions(width: 512, height: 256))

            func check(_ bytes: Int64, _ attributes: [TelegramMediaFileAttribute], pending: Bool = false, expectsSticker: Bool) throws {
                let filename = "picture.webp"
                let file = TelegramMediaFile(fileId: MediaId(namespace: pending ? Namespaces.Media.LocalFile : Namespaces.Media.CloudFile, id: 7),
                                             partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: filename, randomId: 7, size: bytes),
                                             previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp",
                                             size: pending ? nil : bytes, attributes: attributes + [.FileName(fileName: filename)], alternativeRepresentations: [])
                let message = bubbleMessage(namespace: pending ? Namespaces.Message.Local : Namespaces.Message.Cloud,
                                            flags: pending ? [.Unsent] : [], peer: peer, author: peer, media: [file])
                for render in [ChatItemRenderType.bubble, .list] {
                    let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                    let row = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: 460).first)
                    if expectsSticker {
                        let stickerRow = try XCTUnwrap(row as? ChatCompactStickerItem, "\(render) returned \(type(of: row))")
                        XCTAssertEqual(stickerRow.staticSticker?.fileId, file.fileId)
                    } else {
                        let attachment = try XCTUnwrap(row as? ChatCompactAttachmentItem, "\(render) returned \(type(of: row))")
                        XCTAssertEqual(attachment.audioRow(width: 460, live: nil)?.kind, .file)
                        XCTAssertEqual(attachment.accessibilityLabel, filename)
                        XCTAssertEqual(attachment.file.fileId, file.fileId)
                    }
                }
            }

            try check(limit + 1, [dimensions, sticker], expectsSticker: false)
            try check(limit + 1, [dimensions, sticker], pending: true, expectsSticker: false)
            try check(limit, [dimensions, sticker], expectsSticker: true)
            try check(2048, [sticker], expectsSticker: true)
            try check(2048, [], expectsSticker: false)
        }
    }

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
