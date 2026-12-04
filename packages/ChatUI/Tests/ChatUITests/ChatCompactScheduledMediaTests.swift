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
    func testVoiceMessagesAndFilesAppearInScheduledMessages() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let scheduled = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .scheduled)
        let history = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        func file(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096,
                              attributes: attributes, alternativeRepresentations: [])
        }
        let voice = file(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let document = file(2, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
        for (media, name) in [(voice, "voice"), (document, "file")] {
            for (namespace, timestamp, flags) in [(Namespaces.Message.ScheduledCloud, Int32(1_800_000_000), MessageFlags()),
                                                  (Namespaces.Message.ScheduledLocal, scheduleWhenOnlineTimestamp, MessageFlags.Unsent)] {
                var peers = SimpleDictionary<PeerId, Peer>()
                peers[peer.id] = peer
                let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: namespace, id: 1), globallyUniqueId: nil, groupingKey: nil,
                                      groupInfo: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [],
                                      forwardInfo: nil, author: nil, text: "", attributes: [], media: [media], peers: peers, associatedMessages: SimpleDictionary(),
                                      associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let entry = bubbleEntry(message)
                let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry, interaction: scheduled, presentation: theme), "\(name) \(namespace)")
                XCTAssertGreaterThan(row.height, 0)
                if timestamp == scheduleWhenOnlineTimestamp {
                    XCTAssertFalse(row.fullDate.isEmpty)
                }
                XCTAssertNil(ChatCompactAttachmentItem.make(size, entry: entry, interaction: history, presentation: theme), "\(name) scheduled message in a normal chat")
            }
        }
    }
}
