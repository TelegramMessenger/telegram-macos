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
    func testRoundVideoWithATranscriptionBecomesAVoiceStyleRow() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 7),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                                      attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round])
        func entry(_ state: TranscribeAudioState?) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil,
                          ChatHistoryEntryData(nil, MessageEntryAdditionalData(transribeState: state)))
        }
        XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: entry(nil), interaction: interaction, presentation: theme), "plain round")
        XCTAssertNil(ChatCompactAttachmentItem.make(size, entry: entry(nil), interaction: interaction, presentation: theme), "plain round is not an attachment")
        for state in [TranscribeAudioState.loading, .revealed(true), .revealed(false)] {
            XCTAssertNil(ChatCompactMediaAudioItem.make(size, entry: entry(state), interaction: interaction, presentation: theme), "\(state)")
            let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(state), interaction: interaction, presentation: theme), "\(state)")
            XCTAssertEqual(row.kind, .voice)
            XCTAssertNotNil(row.parameters.voice?.waveform, "\(state)")
            XCTAssertGreaterThan(row.height, 0)
        }
        XCTAssertNil(ChatCompactAttachmentItem.make(size, entry: entry(.collapsed(true)), interaction: interaction, presentation: theme), "collapsed keeps the round row")
    }

    func testRoundTranscriptionPendingFollowsTheMessageLikeRelease() {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        func message(pending: Bool?) -> Message {
            let base = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [])
            let attributes: [MessageAttribute] = pending.map { [AudioTranscriptionMessageAttribute(id: 1, text: "", isPending: $0, didRate: false, error: nil)] } ?? []
            return Message(stableId: base.stableId, stableVersion: 0, id: base.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                           timestamp: base.timestamp, flags: base.flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                           text: "", attributes: attributes, media: [], peers: base.peers, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        XCTAssertFalse(ChatCompactMediaAudioItem.roundTranscriptionPending(message(pending: true), state: nil))
        XCTAssertFalse(ChatCompactMediaAudioItem.roundTranscriptionPending(message(pending: nil), state: .collapsed(true)))
        XCTAssertTrue(ChatCompactMediaAudioItem.roundTranscriptionPending(message(pending: true), state: .collapsed(true)))
        XCTAssertFalse(ChatCompactMediaAudioItem.roundTranscriptionPending(message(pending: false), state: .collapsed(true)))
        XCTAssertTrue(ChatCompactMediaAudioItem.roundTranscriptionPending(message(pending: nil), state: .loading))
    }
}
