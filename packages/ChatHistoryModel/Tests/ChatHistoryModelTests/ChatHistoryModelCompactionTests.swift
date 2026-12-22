import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import InputView
@testable import TelegramCore
import TelegramUtils
@testable import ChatHistoryModel

final class ChatHistoryModelCompactionTests: XCTestCase {
    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10))
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func msgId(_ id: Int32, peer: PeerId? = nil) -> MessageId {
        MessageId(peerId: peer ?? peerId, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func makeMessage(
        _ id: Int32,
        peer: PeerId? = nil,
        timestamp: Int32 = 1_700_000_000,
        flags: MessageFlags = [.Incoming],
        author: Peer? = nil,
        text: String = "hello",
        attributes: [MessageAttribute] = [],
        media: [Media] = [],
        peers: [PeerId: Peer] = [:],
        groupingKey: Int64? = nil,
        groupInfo: MessageGroupInfo? = nil
    ) -> Message {
        Message(
            stableId: UInt32(id), stableVersion: 0, id: msgId(id, peer: peer),
            globallyUniqueId: nil, groupingKey: groupingKey, groupInfo: groupInfo, threadId: nil,
            timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [],
            forwardInfo: nil, author: author, text: text, attributes: attributes, media: media,
            peers: SimpleDictionary(peers), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
            associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
        )
    }

    func testPendingChatRemovalsToastDeadlineAndCodeSyntaxCache() {
        let theme = CodeSyntaxThemeKey(dark: false, textColor: 0xff000000, textFont: .init(name: "Menlo", size: 13), italicFont: .init(name: "Menlo", size: 13), mediumFont: .init(name: "Menlo", size: 13))
        var cache = CodeSyntaxCache(maximumCount: 2, maximumBytes: 10_000)
        let k1 = CodeSyntaxKey(messageId: msgId(1), range: NSRange(location: 0, length: 3), language: "swift", code: "abc", theme: theme)
        let r1 = CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff112233)]))
        let r2 = CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff445566)]))
        XCTAssertEqual(r1, CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff112233)])))
        XCTAssertNotEqual(r1, r2)
        cache.insert(r1, for: k1)
        XCTAssertEqual(cache.values[k1], r1)

        let removals = PendingChatRemovals()
        var toast: PendingChatRemovalToast?
        let disp = removals.toast.start(next: { toast = $0 })
        let before = ProcessInfo.processInfo.systemUptime
        removals.schedule(peerId: peerId, text: "Deleting") { .complete() }
        XCTAssertEqual(toast?.peerId, peerId)
        XCTAssertEqual(toast?.duration, PendingChatRemovals.timeout)
        XCTAssertGreaterThanOrEqual(toast?.deadline ?? 0, before + PendingChatRemovals.timeout - 0.1)
        removals.undo()
        XCTAssertNil(toast)
        disp.dispose()
    }

    func testChatInterfaceStateRoundTripAndTransitions() throws {
        let m1 = msgId(1), m2 = msgId(2), m3 = msgId(3)
        let scroll = ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(id: m1, timestamp: 500), relativeOffset: 12.5)
        let actions = ChatInterfaceMessageActionsState(closedButtonKeyboardMessageId: m2, processedSetupReplyMessageId: m3)
        let reply = EngineMessageReplySubject(messageId: m1, quote: nil, innerSubject: nil)
        let state = ChatInterfaceState(
            timestamp: 900,
            inputState: ChatTextInputState(inputText: "draft"),
            replyMessageId: reply,
            forwardMessageIds: [m1, m2],
            messageActionsState: actions,
            dismissedPinnedMessageId: [m3],
            composeDisableUrlPreview: "https://t.me",
            historyScrollState: scroll,
            dismissedForceReplyId: m2,
            hideSendersName: true,
            hideCaptions: true
        )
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
        XCTAssertEqual(editing.inputState.inputText, "draft")
        XCTAssertEqual(editing.editState?.inputState.inputText, "edited")
        XCTAssertEqual(editing.effectiveComposeDisableUrlPreview, "https://example.com")
        XCTAssertEqual(editing.composeDisableUrlPreview, "https://t.me")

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
        XCTAssertNil(updated.messageActionsState.closedButtonKeyboardMessageId)

        let editState = ChatEditState(message: message)
        XCTAssertFalse(editState.canEditMedia)
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let withMedia = editState.withUpdatedMedia(image).withUpdatedLoadingState(.progress(0.5)).withUpdatedEditedData(OpaqueEditedImageData(7)).withUpdatedInvertMedia(true)
        XCTAssertTrue(withMedia.canEditMedia)
        XCTAssertTrue(withMedia.addedMedia)
        XCTAssertEqual(withMedia.message.stableVersion, 1)
        XCTAssertEqual(withMedia.loadingState, .progress(0.5))
        XCTAssertEqual(withMedia.editedData?.unwrap(as: Int.self), 7)
        XCTAssertTrue(withMedia.invertMedia)
        XCTAssertNotEqual(editState, withMedia)
        XCTAssertEqual(ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(id: m1, timestamp: 1), relativeOffset: 1.5),
                       ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(id: m1, timestamp: 1), relativeOffset: 1.5))
        XCTAssertNotEqual(ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(id: m1, timestamp: 1), relativeOffset: 1.5),
                          ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(id: m1, timestamp: 1), relativeOffset: 2.5))
    }

    func testTranslationStateCodableAndStripCodeEdgeCases() throws {
        let original = ChatTranslationState(baseLang: "en", fromLang: "ru", toLang: "de", isEnabled: true, paywall: true, tone: .formal)
        let decoded = try JSONDecoder().decode(ChatTranslationState.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.baseLang, "en")
        XCTAssertEqual(decoded.fromLang, "ru")
        XCTAssertEqual(decoded.toLang, "de")
        XCTAssertEqual(decoded.isEnabled, true)
        XCTAssertTrue(decoded.paywall)
        XCTAssertEqual(decoded.tone, .formal)

        let legacy = try JSONDecoder().decode(ChatTranslationState.self, from: Data(#"{"baseLang":"en","fromLang":"fr"}"#.utf8))
        XCTAssertFalse(legacy.paywall)
        XCTAssertNil(legacy.tone)

        XCTAssertEqual(stripCodeEntitiesForLanguageDetection("plain", entities: nil), "plain")
        XCTAssertEqual(stripCodeEntitiesForLanguageDetection("plain", entities: [MessageTextEntity(range: 0 ..< 5, type: .Bold)]), "plain")
        XCTAssertEqual(stripCodeEntitiesForLanguageDetection("abcdef", entities: [
            MessageTextEntity(range: 4 ..< 10, type: .Code),
            MessageTextEntity(range: -2 ..< 2, type: .Pre(language: nil)),
        ]), "cd")
        XCTAssertEqual(ChatLiveTranslateContext.State.Result.loading(toLang: "es").toLang, "es")
        XCTAssertEqual(ChatLiveTranslateContext.State.TranscriptionResult.complete(toLang: "es", text: "hola").text, "hola")
        XCTAssertNil(ChatLiveTranslateContext.State.TranscriptionResult.loading(toLang: "es").text)
        XCTAssertEqual(ChatLiveTranslateContext.State.SummarizeResult.complete(toLang: "es").toLang, "es")
    }

    func testChatHistoryEntryAccessorsBubbleListAuthorAndMediaDateId() {
        let m1 = makeMessage(1, timestamp: 1_704_067_200, text: "a")
        let m2 = makeMessage(2, timestamp: 1_704_067_210, text: "b")
        let full: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)
        let d1 = ChatHistoryEntryData(nil, MessageEntryAdditionalData(isRevealed: true), nil, isFakeMessage: true, isBelow: true)
        let e1: ChatHistoryEntry = .MessageEntry(m1, m1.index, true, .bubble, full, nil, d1)
        let e2: ChatHistoryEntry = .MessageEntry(m2, m2.index, false, .bubble, full, nil, ChatHistoryEntryData())
        let group: ChatHistoryEntry = .groupedPhotos([e1, e2], groupInfo: MessageGroupInfo(stableId: 9))
        XCTAssertEqual(e1.message?.id, m1.id)
        XCTAssertNil(group.message)
        XCTAssertEqual(group.firstMessage?.id, m1.id)
        XCTAssertEqual(group.messages.map(\.id), [m1.id, m2.id])
        XCTAssertEqual(group.renderType, .bubble)
        XCTAssertTrue(group.isFakeMessage && group.isBelow && group.isRevealed)
        XCTAssertEqual(group.index, m2.index)
        XCTAssertEqual(group.withUpdatedRenderType(.list).renderType, .list)
        let action = TelegramMediaAction(action: .groupCreated(title: "x"))
        XCTAssertEqual(e1.withUpdatedMessageMedia(action).message?.media.count, 1)

        let groupPeer = TelegramChannel(id: groupId, accessHash: nil, title: "G", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let a1 = makeMessage(1, peer: groupId, author: groupPeer, attributes: [AuthorSignatureMessageAttribute(signature: "One")], peers: [groupId: groupPeer])
        let a2 = makeMessage(2, peer: groupId, author: groupPeer, attributes: [AuthorSignatureMessageAttribute(signature: "One")], peers: [groupId: groupPeer])
        let a3 = makeMessage(3, peer: groupId, author: groupPeer, attributes: [AuthorSignatureMessageAttribute(signature: "Two")], peers: [groupId: groupPeer])
        XCTAssertTrue(isSameListAuthor(upper: a1, lower: a2, accountPeerId: accountId))
        XCTAssertFalse(isSameListAuthor(upper: a1, lower: a3, accountPeerId: accountId))

        let jan1: Int32 = 1_704_110_400
        let jan20: Int32 = 1_705_752_000
        let feb10: Int32 = 1_707_566_400
        XCTAssertEqual(mediaDateId(for: jan1), mediaDateId(for: jan20))
        XCTAssertLessThan(mediaDateId(for: jan20), mediaDateId(for: feb10))
    }

    func testCacheVoiceTranscriptRemovalsAlbumsAndSpoiler() {
        let theme = CodeSyntaxThemeKey(dark: false, textColor: 0xff000000, textFont: .init(name: "Menlo", size: 13), italicFont: .init(name: "Menlo", size: 13), mediumFont: .init(name: "Menlo", size: 13))
        var cache = CodeSyntaxCache(maximumCount: 2, maximumBytes: 10_000)
        let k1 = CodeSyntaxKey(messageId: msgId(1), range: NSRange(location: 0, length: 3), language: "swift", code: "abc", theme: theme)
        let k2 = CodeSyntaxKey(messageId: msgId(2), range: NSRange(location: 0, length: 3), language: "swift", code: "def", theme: theme)
        let k3 = CodeSyntaxKey(messageId: msgId(3), range: NSRange(location: 0, length: 3), language: "swift", code: "ghi", theme: theme)
        let r = CodeSyntaxResult(highlight: ("abc", []))
        let colored = CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff112233)]))
        XCTAssertEqual(colored, CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff112233)])))
        XCTAssertNotEqual(colored, CodeSyntaxResult(highlight: ("abc", [(NSRange(location: 0, length: 3), 0xff445566)])))
        XCTAssertNotEqual(colored, r)
        cache.insert(r, for: k1)
        cache.insert(r, for: k2)
        XCTAssertTrue(cache.touch(k1))
        cache.insert(r, for: k3)
        XCTAssertNotNil(cache.values[k1])
        XCTAssertNil(cache.values[k2])
        XCTAssertNotNil(cache.values[k3])
        cache.insert(CodeSyntaxResult(highlight: nil), for: k1)
        XCTAssertNil(cache.values[k1])

        let voice = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 10, attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
        let video = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let round = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 3), partialReference: nil, resource: LocalFileMediaResource(fileId: 3), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        XCTAssertTrue(Sender.canHaveSpoiler(video))
        XCTAssertFalse(Sender.canHaveSpoiler(round))
        XCTAssertFalse(Sender.canHaveSpoiler(voice))

        let voiceMsg = makeMessage(9, attributes: [AudioTranscriptionMessageAttribute(id: 1, text: "hi", isPending: false, didRate: false, error: nil)], media: [voice])
        XCTAssertNotNil(LocalVoiceTranscript.voiceFile(in: voiceMsg))
        XCTAssertEqual(LocalVoiceTranscript.finishedCloud(in: voiceMsg, resourceId: "r1")?.text, "hi")
        XCTAssertTrue(MessageEntryAdditionalData(localVoiceTranscription: .revealed(.init(resourceId: "r1", text: "hi", words: []))).showsTranscript)
        XCTAssertFalse(MessageEntryAdditionalData(localVoiceTranscription: .collapsed(.init(resourceId: "r1", text: "hi", words: []))).showsTranscript)

        let removals = PendingChatRemovals()
        var committed: [PeerId] = []
        var hidden: Set<PeerId> = []
        var toast: PendingChatRemovalToast?
        let disp = removals.hiddenPeerIds.start(next: { hidden = $0 })
        let toastDisp = removals.toast.start(next: { toast = $0 })
        let before = ProcessInfo.processInfo.systemUptime
        removals.schedule(peerId: peerId, text: "Deleting") { committed.append(self.peerId); return .complete() }
        XCTAssertEqual(hidden, [peerId])
        XCTAssertNotNil(toast)
        if let toast {
            XCTAssertEqual(toast.duration, PendingChatRemovals.timeout)
            XCTAssertGreaterThanOrEqual(toast.deadline, before + PendingChatRemovals.timeout - 0.1)
        }
        removals.undo()
        XCTAssertNil(toast)
        XCTAssertTrue(hidden.isEmpty)
        XCTAssertTrue(committed.isEmpty)
        removals.schedule(peerId: peerId, text: "First") { committed.append(self.peerId); return .complete() }
        removals.schedule(peerId: groupId, text: "Second") { committed.append(self.groupId); return .complete() }
        XCTAssertEqual(committed, [peerId])
        removals.undo()
        disp.dispose()
        toastDisp.dispose()

        let items: [(Int, Int?)] = [(1, 10), (2, 10), (3, nil), (4, 20), (5, 20)]
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1], includeAlbums: true, id: \.0, groupId: \.1).map(\.0), [1, 2])
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1, 4], includeAlbums: true, id: \.0, groupId: \.1).map(\.0), [1, 4, 2, 5])
        XCTAssertEqual(selectedMessagesWithAlbums(from: items, ids: [1, 4], includeAlbums: false, id: \.0, groupId: \.1).map(\.0), [1, 4])
    }
}
