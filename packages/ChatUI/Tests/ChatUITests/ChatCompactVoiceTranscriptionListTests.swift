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

private final class PremiumTranscriptionTestContext: MediaModeTestContext {
    override var isPremium: Bool { true }
}

extension ChatHistoryMediaModeTests {
    func testListModeVoiceAndRoundTranscriptionGrowContentAndKeepReactionsClear() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let shared = try sharedCardAccount()
        let context = PremiumTranscriptionTestContext(account: shared.account, accountManager: shared.accountManager)
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let width: CGFloat = 460
        let size = CGSize(width: width, height: 0)
        let transcript = "This is a multi-line voice transcription used to verify that list mode grows the row and keeps reactions below the transcript."
        let transcriptionAttr = AudioTranscriptionMessageAttribute(id: 1, text: transcript, isPending: false, didRate: false, error: nil)
        let reactionsAttr = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)],
                                                      recentPeers: [], topPeers: [])
        let voice = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 101), partialReference: nil, resource: LocalFileMediaResource(fileId: 101),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 4096,
                                      attributes: [.Audio(isVoice: true, duration: 8, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))],
                                      alternativeRepresentations: [])
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 102), partialReference: nil, resource: LocalFileMediaResource(fileId: 102),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                                      attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])

        func entry(_ media: TelegramMediaFile, render: ChatItemRenderType, state: TranscribeAudioState?, reacted: Bool) -> ChatHistoryEntry {
            let attributes: [MessageAttribute] = [transcriptionAttr] + (reacted ? [reactionsAttr] : [])
            let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: attributes)
            return .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil,
                                 ChatHistoryEntryData(nil, MessageEntryAdditionalData(transribeState: state)))
        }

        let collapsed = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .list, state: .collapsed(true), reacted: false), interaction: interaction, presentation: theme))
        let revealed = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .list, state: .revealed(true), reacted: false), interaction: interaction, presentation: theme))
        let transcriptHeight = try XCTUnwrap(revealed.parameters.voice?.transcription?.size?.height)
        XCTAssertGreaterThan(transcriptHeight, 0)
        XCTAssertEqual(collapsed.contentFrame.height, 40, accuracy: 0.5)
        XCTAssertEqual(revealed.contentFrame.height, 40 + transcriptHeight + 5, accuracy: 0.5)
        XCTAssertEqual(revealed.height - collapsed.height, transcriptHeight + 5, accuracy: 0.5)

        let reactedCollapsed = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .list, state: .collapsed(true), reacted: true), interaction: interaction, presentation: theme))
        let reactedRevealed = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .list, state: .revealed(true), reacted: true), interaction: interaction, presentation: theme))
        let reactedDrawn = try XCTUnwrap(reactedRevealed.audioRow(width: width, live: nil))
        let transcriptRect = try XCTUnwrap(reactedDrawn.mediaRegions.first(where: { $0.0 == .transcription })?.1)
        let reactionsRect = try XCTUnwrap(reactedDrawn.reactions)
        XCTAssertEqual(reactedRevealed.height - reactedCollapsed.height, transcriptHeight + 5, accuracy: 0.5)
        XCTAssertLessThanOrEqual(transcriptRect.maxY, reactedRevealed.contentFrame.maxY + 0.5)
        XCTAssertGreaterThanOrEqual(reactionsRect.minY, transcriptRect.maxY)
        XCTAssertEqual(reactionsRect.minY - reactedRevealed.contentFrame.maxY, ChatCompactRowGeometry.reactionsInset, accuracy: 0.5)
        XCTAssertLessThanOrEqual(reactionsRect.maxY, reactedRevealed.height + 0.5)

        let roundRevealed = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(round, render: .list, state: .revealed(true), reacted: true), interaction: interaction, presentation: theme))
        let roundTranscriptHeight = try XCTUnwrap(roundRevealed.parameters.voice?.transcription?.size?.height)
        let roundDrawn = try XCTUnwrap(roundRevealed.audioRow(width: width, live: nil))
        let roundTranscriptRect = try XCTUnwrap(roundDrawn.mediaRegions.first(where: { $0.0 == .transcription })?.1)
        let roundReactionsRect = try XCTUnwrap(roundDrawn.reactions)
        XCTAssertEqual(roundRevealed.contentFrame.height, 40 + roundTranscriptHeight + 5, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(roundReactionsRect.minY, roundTranscriptRect.maxY)
        XCTAssertLessThanOrEqual(roundReactionsRect.maxY, roundRevealed.height + 0.5)

        let bubblePlain = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .bubble, state: .revealed(true), reacted: false), interaction: interaction, presentation: theme))
        let bubblePlainHeight = try XCTUnwrap(bubblePlain.parameters.voice?.transcription?.size?.height)
        XCTAssertEqual(bubblePlain.contentFrame.height, 40 + bubblePlainHeight + 5 + ChatCompactRowGeometry.rightHeight, accuracy: 0.5)

        let bubbleReacted = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry(voice, render: .bubble, state: .revealed(true), reacted: true), interaction: interaction, presentation: theme))
        let bubbleReactedHeight = try XCTUnwrap(bubbleReacted.parameters.voice?.transcription?.size?.height)
        let bubbleReactedDrawn = try XCTUnwrap(bubbleReacted.audioRow(width: width, live: nil))
        let bubbleReactionsRect = try XCTUnwrap(bubbleReactedDrawn.reactions)
        let bubbleTranscriptRect = try XCTUnwrap(bubbleReactedDrawn.mediaRegions.first(where: { $0.0 == .transcription })?.1)
        XCTAssertEqual(bubbleReacted.contentFrame.height, 40 + bubbleReactedHeight + 5, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(bubbleReactionsRect.minY, bubbleTranscriptRect.maxY)
    }
}
