import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

private final class StubModelPreviewView: NSView, ChatModelPreviewView {
    var openHandler: (() -> Void)?
    var fetchHandler: (() -> Void)?
    var fallbackHandler: (() -> Void)?
    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: NSColor, foregroundColor: NSColor, isDark: Bool) {}
}

extension ChatHistoryMediaModeTests {
    func testPreviewableModelFileKeepsItsFileRowInsteadOfASummaryBubble() throws {
        ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, _, _ in fileName == "ring.stl" },
                                                            makeView: { StubModelPreviewView() }, open: { _ in }))
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let model = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 21), partialReference: nil, resource: LocalFileMediaResource(fileId: 21),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "model/stl", size: 4096,
                                      attributes: [.FileName(fileName: "ring.stl")], alternativeRepresentations: [])
        XCTAssertTrue(ChatModelPreviewHooks.canPreview(model))
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [model])
        let entry: ChatHistoryEntry = .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
    }
}
