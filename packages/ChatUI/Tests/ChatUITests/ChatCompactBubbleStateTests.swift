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
    func bubbleEntry(_ message: Message) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    func bubbleMessage(id: Int32 = 1, namespace: Int32 = Namespaces.Message.Cloud, flags: MessageFlags, peer: TelegramUser,
                       author: TelegramUser, media: [Media], attributes: [MessageAttribute] = [], forwardInfo: MessageForwardInfo? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        peers[author.id] = author
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: namespace, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: flags,
                       tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: "",
                       attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testCopyProtectedFileOffersNoShowInFinderLink() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 5), partialReference: nil,
                                     resource: LocalFileMediaResource(fileId: 5), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "application/zip", size: 2048,
                                     attributes: [.FileName(fileName: "report.zip")], alternativeRepresentations: [])
        for protected in [false, true] {
            let message = bubbleMessage(flags: protected ? [.Incoming, .CopyProtected] : [.Incoming], peer: peer, author: peer, media: [file])
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
            let item = try XCTUnwrap(ChatCompactAttachmentItem.make(NSMakeSize(460, 0), entry: bubbleEntry(message), interaction: interaction, presentation: theme))
            let label = try XCTUnwrap(item.finderLabel)
            var hasLink = false
            label.enumerateAttribute(.link, in: NSRange(location: 0, length: label.length)) { value, _, _ in
                if let link = value as? String, link.hasSuffix("finder") { hasLink = true }
            }
            XCTAssertEqual(hasLink, !protected, "protected \(protected)")
            XCTAssertEqual(item.parameters.isProtected, protected)
        }
    }
}
