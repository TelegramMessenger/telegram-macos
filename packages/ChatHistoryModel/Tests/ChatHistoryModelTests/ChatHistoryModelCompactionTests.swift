import Foundation
import XCTest
import SwiftSignalKit
import InputView
@testable import TelegramCore
import TelegramUtils
@testable import ChatHistoryModel

final class ChatHistoryModelCompactionTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func msgId(_ id: Int32, peer: EnginePeer.Id? = nil) -> EngineMessage.Id {
        EngineMessage.Id(peerId: peer ?? peerId, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func makeMessage(
        _ id: Int32,
        peer: EnginePeer.Id? = nil,
        timestamp: Int32 = 1_700_000_000,
        flags: EngineMessage.Flags = [.Incoming],
        author: EngineRawPeer? = nil,
        text: String = "hello",
        attributes: [EngineMessage.Attribute] = [],
        media: [EngineRawMedia] = [],
        peers: [EnginePeer.Id: EngineRawPeer] = [:],
        groupingKey: Int64? = nil,
        groupInfo: EngineMessage.GroupInfo? = nil
    ) -> EngineRawMessage {
        EngineRawMessage(
            stableId: UInt32(id), stableVersion: 0, id: msgId(id, peer: peer),
            globallyUniqueId: nil, groupingKey: groupingKey, groupInfo: groupInfo, threadId: nil,
            timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [],
            forwardInfo: nil, author: author, text: text, attributes: attributes, media: media,
            peers: EngineSimpleDictionary(peers), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [],
            associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
        )
    }

    func testChatInterfaceStateRoundTripAndTransitions() throws {
        let m1 = msgId(1), m2 = msgId(2), m3 = msgId(3)
        let scroll = ChatInterfaceHistoryScrollState(messageIndex: EngineMessage.Index(id: m1, timestamp: 500), relativeOffset: 12.5)
        let actions = ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: m2, processedSetupReplyMessageId: m3)
        let reply = EngineMessageReplySubject(messageId: m1, quote: nil, innerSubject: nil)
        let state = ChatInterfaceState()
            .withUpdatedTimestamp(900)
            .withUpdatedInputState(ChatTextInputState(inputText: "draft"))
            .withUpdatedReplyMessageId(reply)
            .withUpdatedForwardMessageIds([m1, m2])
            .withUpdatedMessageActionsState { _ in actions }
            .withAddedDismissedPinnedIds([m3])
            .withUpdatedEffectiveComposeDisableUrlPreview("https://t.me")
            .withUpdatedHistoryScrollState(scroll)
            .withUpdatedDismissedForceReplyId(m2)
            .withUpdatedHideSendersName(true, saveTempValue: false)
            .withUpdatedHideCaption(true)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(ChatInterfaceState.self, from: data)
        XCTAssertEqual(decoded.timestamp, 900)
        XCTAssertEqual(decoded.inputState.inputText, "draft")
        XCTAssertEqual(decoded.replyMessageId, reply)
        XCTAssertEqual(decoded.forwardMessageIds, [m1, m2])
        XCTAssertEqual(decoded.messageActionsState, actions)
        XCTAssertEqual(decoded.dismissedPinnedMessageId, [m3])
        XCTAssertEqual(decoded.composeDisableUrlPreview, "https://t.me")
        XCTAssertEqual(decoded.historyScrollState, scroll)
        XCTAssertEqual(decoded.dismissedForceReplyId, m2)
        XCTAssertTrue(decoded.hideSendersName && decoded.hideCaptions)
        XCTAssertEqual(decoded, state)
        let moved = state.withUpdatedLinkBelowMessage(false).withUpdatedLargeMedia(false)
        XCTAssertEqual(try JSONDecoder().decode(ChatInterfaceState.self, from: JSONEncoder().encode(moved)), moved)

        let emptyJson = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatInterfaceState())) as? [String: Any])
        for key in ["as", "dup", "hss"] {
            XCTAssertTrue(emptyJson[key] is NSNull, key)
        }

        let message = makeMessage(5, text: "abc", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 10, type: .Bold)])])
        XCTAssertEqual(state.withUpdatedReplyMessage(message), state)
        XCTAssertNil(state.withUpdatedReplyMessage(message).withUpdatedReplyMessageId(reply).replyMessage)

        let editing = state
            .withUpdatedSuggestPost(.init(amount: nil, date: 100, mode: .edit(m1)))
            .withEditMessage(message)
            .withUpdatedInputState(ChatTextInputState(inputText: "edited"))
            .withUpdatedEffectiveComposeDisableUrlPreview("https://example.com")
            .withUpdatedLinkBelowMessage(false)
        XCTAssertEqual(editing.inputState.inputText, "draft")
        XCTAssertEqual(editing.editState?.inputState.inputText, "edited")
        XCTAssertEqual(editing.effectiveComposeDisableUrlPreview, "https://example.com")
        XCTAssertEqual(editing.composeDisableUrlPreview, "https://t.me")
        XCTAssertFalse(editing.effectiveLinkBelowMessage)
        XCTAssertTrue(editing.linkBelowMessage)

        let exited = editing.withoutEditMessage()
        XCTAssertNil(exited.editState)
        XCTAssertNil(exited.suggestPost)
        let keptNew = state.withUpdatedSuggestPost(.init(amount: nil, date: 100, mode: .new)).withEditMessage(message).withoutEditMessage()
        XCTAssertEqual(keptNew.suggestPost?.mode, .new)

        let updated = state
            .withAddedDismissedPinnedIds([m3, m1])
            .withUpdatedDismissedForceReplyId(m1)
            .withUpdatedThemeEditing(true)
            .withRevealedSpoiler(m2)
            .withUpdatedLinkBelowMessage(false)
            .withUpdatedLargeMedia(true)
            .withUpdatedMessageActionsState { $0.withUpdatedClosedButtonKeyboardMessageId(nil) }
        XCTAssertEqual(updated.dismissedPinnedMessageId, [m3, m1])
        XCTAssertEqual(updated.dismissedForceReplyId, m1)
        XCTAssertTrue(updated.themeEditing)
        XCTAssertTrue(updated.revealedSpoilers.contains(m2))
        XCTAssertFalse(updated.linkBelowMessage)
        XCTAssertEqual(updated.largeMedia, true)
        XCTAssertNil(updated.withEditMessage(message).effectiveLargeMedia)
        XCTAssertNil(updated.messageActionsState.closedButtonKeyboardMessageId)

        let editState = ChatEditState(message: message)
        XCTAssertEqual([[], [TelegramMediaPaidContent(amount: 1, extendedMedia: [])], [TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 4), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: nil, attributes: [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])]].map { ChatEditState(message: message.withUpdatedMedia($0)) }.map { [$0.takesNewMedia, $0.canEditMedia] }, [[true, false], [false, false], [false, false]])
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let sent = ChatEditState(message: message.withUpdatedMedia([image]))
        XCTAssertEqual([sent, sent.withUpdatedInvertMedia(true), sent.withUpdatedLinkBelowMessage(false), sent.withUpdatedLargeMedia(true)].map(\.hasUnsavedChanges), [false, true, true, true])
        XCTAssertTrue(sent.withUpdatedMedia(image) === sent)
        let replacement = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let replaced = sent.withUpdatedMedia(replacement)
        XCTAssertTrue(replaced.hasUnsavedChanges)
        XCTAssertTrue(replaced.originalMedia === replacement)
        let withMedia = editState.withUpdatedMedia(image, editedData: OpaqueEditedImageData(7))
            .withUpdatedLoadingState(.progress(0.5)).withUpdatedInvertMedia(true)
        XCTAssertTrue(replaced.withUpdatedMedia(image, editedData: withMedia.editedData).originalMedia === replacement)
        XCTAssertNil(withMedia.withUpdatedMedia(replacement).editedData)
        XCTAssertNil(withMedia.withUpdatedMedia(image).editedData)
        XCTAssertTrue(withMedia.canEditMedia)
        XCTAssertTrue(withMedia.addedMedia)
        XCTAssertEqual(withMedia.message.stableVersion, 1)
        XCTAssertEqual(withMedia.loadingState, .progress(0.5))
        XCTAssertEqual(withMedia.editedData?.unwrap(as: Int.self), 7)
        XCTAssertTrue(withMedia.invertMedia)
        XCTAssertNotEqual(editState, withMedia)
        let input = ChatTextInputState(inputText: "Wednesday", selectionRange: 3 ..< 6, attributes: [.bold(0 ..< 9)])
        let typed = ChatEditState(message: message.withUpdatedMedia([TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 3), content: .Pending(0, nil))])).withUpdated(state: input).withUpdatedDisableUrlPreview("https://example.com").withUpdatedLinkBelowMessage(false).withUpdatedLargeMedia(true)
        XCTAssertTrue(typed.hasUnsavedChanges)
        XCTAssertEqual(typed.withUpdatedMedia(image).withoutAddedMedia(), typed)
        XCTAssertEqual([typed, typed.withUpdatedMedia(image), typed.withUpdatedMedia(image).withoutAddedMedia()].map { [$0.takesNewMedia, $0.canEditMedia, $0.addedMedia, $0.message.media.last is TelegramMediaWebpage] }, [[true, false, false, true], [false, true, true, true], [true, false, false, true]])
        XCTAssertEqual(ChatInterfaceHistoryScrollState(messageIndex: EngineMessage.Index(id: m1, timestamp: 1), relativeOffset: 1.5),
                       ChatInterfaceHistoryScrollState(messageIndex: EngineMessage.Index(id: m1, timestamp: 1), relativeOffset: 1.5))
        XCTAssertNotEqual(ChatInterfaceHistoryScrollState(messageIndex: EngineMessage.Index(id: m1, timestamp: 1), relativeOffset: 1.5),
                          ChatInterfaceHistoryScrollState(messageIndex: EngineMessage.Index(id: m1, timestamp: 1), relativeOffset: 2.5))
    }

    func testSynchronizeableInputStateUpdatesTimestamp() {
        let initial = ChatInterfaceState().withUpdatedTimestamp(100)
        let sync = SynchronizeableChatInputState(replySubject: nil, text: "draft", entities: [], timestamp: 999, textSelection: nil, messageEffectId: nil, suggestedPost: .init(price: .init(amount: .init(value: 500, nanos: 0), currency: .stars), timestamp: 100))
        let updated = initial.withUpdatedSynchronizeableInputState(sync)
        XCTAssertEqual(updated.timestamp, 999)
        XCTAssertEqual(updated.synchronizeableInputState?.suggestedPost, sync.suggestedPost)
        XCTAssertNil(updated.withUpdatedSynchronizeableInputState(nil).suggestPost)
        XCTAssertNil(ChatInterfaceState().withUpdatedInputState(ChatTextInputState(inputText: " \t\n")).synchronizeableInputState)
    }
    func testChatHistoryEntryAccessors() {
        let m1 = makeMessage(1, timestamp: 1_704_067_200, text: "a")
        let m2 = makeMessage(2, timestamp: 1_704_067_210, text: "b")
        let full: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)
        let d1 = ChatHistoryEntryData(nil, MessageEntryAdditionalData(isRevealed: true), nil, isFakeMessage: true, isBelow: true)
        let e1: ChatHistoryEntry = .MessageEntry(m1, m1.index, true, .bubble, full, nil, d1)
        let e2: ChatHistoryEntry = .MessageEntry(m2, m2.index, false, .bubble, full, nil, ChatHistoryEntryData())
        let group: ChatHistoryEntry = .groupedPhotos([e1, e2], groupInfo: EngineMessage.GroupInfo(stableId: 9))
        XCTAssertEqual(e1.message?.id, m1.id)
        XCTAssertNil(group.message)
        XCTAssertEqual(group.firstMessage?.id, m1.id)
        XCTAssertEqual(group.messages.map(\.id), [m1.id, m2.id])
        XCTAssertEqual(group.renderType, .bubble)
        XCTAssertTrue(group.isFakeMessage && group.isBelow && group.isRevealed)
        XCTAssertEqual(group.index, m2.index)
        XCTAssertEqual(group.withUpdatedRenderType(.list).renderType, .list)
    }

    func testASongOnlyNamesATitleAndAPerformerItHas() {
        for (title, performer, shown, by) in [("", "", nil, nil), ("", "Lab", nil, "Lab"), ("  ", "Lab", nil, "Lab"), ("A", " ", "A", nil), ("A", "Lab", "A", "Lab")] as [(String, String, String?, String?)] {
            XCTAssertEqual(Sender.songAttribute(.init(duration: 3.5, title: title, performer: performer)), .Audio(isVoice: false, duration: 3, title: shown, performer: by, waveform: nil))
        }
    }

    func testVoiceTranscriptAlbumsAndSpoiler() {
        let voice = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 10, attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
        let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let round = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 3), partialReference: nil, resource: LocalFileMediaResource(fileId: 3), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        XCTAssertTrue(Sender.canHaveSpoiler(video))
        XCTAssertFalse(Sender.canHaveSpoiler(round))
        XCTAssertFalse(Sender.canHaveSpoiler(voice))

        let voiceMsg = makeMessage(9, attributes: [AudioTranscriptionMessageAttribute(id: 1, text: "hi", isPending: false, didRate: false, error: nil)], media: [voice])
        XCTAssertNotNil(LocalVoiceTranscript.voiceFile(in: voiceMsg))
        XCTAssertEqual(LocalVoiceTranscript.finishedCloud(in: voiceMsg, resourceId: "r1")?.text, "hi")
        XCTAssertTrue(MessageEntryAdditionalData(localVoiceTranscription: .revealed(.init(resourceId: "r1", text: "hi", words: []))).showsTranscript)
        XCTAssertFalse(MessageEntryAdditionalData(localVoiceTranscription: .collapsed(.init(resourceId: "r1", text: "hi", words: []))).showsTranscript)

        let items: [(Int, Int?)] = [(1, 10), (2, 10), (3, nil), (4, 20), (5, 20)]
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1], includeAlbums: true, id: \.0, groupId: \.1).map(\.0), [1, 2])
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1, 4], includeAlbums: true, id: \.0, groupId: \.1).map(\.0), [1, 4, 2, 5])
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1, 4], includeAlbums: false, id: \.0, groupId: \.1).map(\.0), [1, 4])
    }
}
