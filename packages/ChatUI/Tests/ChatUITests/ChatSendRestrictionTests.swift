import XCTest
@testable import ChatPermissions
import TelegramCore
import InputView
import LoomCore
@testable import ChatUI
@testable import ChatInputPanel

final class ChatSendRestrictionTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
    private let fileMediaRights: TelegramChatBannedRightsFlags = [.banSendPhotos, .banSendVideos, .banSendFiles, .banSendMusic, .banSendGifs, .banSendStickers]

    private func rights(_ flags: TelegramChatBannedRightsFlags) -> TelegramChatBannedRights? {
        flags.isEmpty ? nil : TelegramChatBannedRights(flags: flags, untilDate: Int32.max)
    }

    private func channel(defaults: TelegramChatBannedRightsFlags = [], personal: TelegramChatBannedRightsFlags = [], admin: Bool = false, status: TelegramChannelParticipationStatus = .member) -> TelegramChannel {
        TelegramChannel(id: peerId, accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canBanUsers]) : nil, bannedRights: rights(personal), defaultBannedRights: rights(defaults), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(defaults: TelegramChatBannedRightsFlags) -> TelegramGroup {
        TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), title: "Group", photo: [], participantCount: 10, role: .member, membership: .Member, flags: [], defaultBannedRights: rights(defaults), migrationReference: nil, creationDate: 0, version: 0)
    }

    private func cached(required: Int32?, applied: Int32? = nil) -> CachedChannelData {
        CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied)
    }

    private func state(_ peer: EngineRawPeer, mode: ChatMode = .history, required: Int32? = nil, applied: Int32? = nil) -> ChatPresentationInterfaceState {
        ChatPresentationInterfaceState(chatLocation: .peer(peer.id), chatMode: mode)
            .updatingHeader { ($0.peer, $0.cachedData) = (peer, cached(required: required, applied: applied)) }
    }

    private func photo() -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(mimeType: String = "application/octet-stream", attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: 1, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(media: [EngineRawMedia] = []) -> EngineRawMessage {
        EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Existing message", attributes: [], media: media, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func isRestricted(_ state: ChatState) -> Bool { if case .restricted = state { return true }; return false }
    private func isAction(_ state: ChatState) -> Bool { if case .action = state { return true }; return false }

    func testPartialAndMediaBansKeepComposerAndFilterPickers() {
        let textPeer = channel(defaults: [.banSendText])
        let textState = state(textPeer)
        XCTAssertEqual(textState.state, .normal)
        XCTAssertNotNil(textState.textRestriction)
        XCTAssertTrue(textState.canAttach(.photosAndVideos) && textState.canAttach(.files) && textState.canAttach(.media))
        XCTAssertFalse(textState.canAttach(.location))
        XCTAssertFalse(textPeer.canSendMessage(cachedData: textState.cachedData))
        XCTAssertTrue(textPeer.canSendMessage(media: photo(), cachedData: textState.cachedData))
        XCTAssertEqual(textState.allowedSendingKinds, ["photo", "video", "voice", "round", "file", "music", "sticker"])

        let mediaState = state(channel(defaults: [.banSendPhotos, .banSendVideos]))
        XCTAssertEqual(mediaState.state, .normal)
        XCTAssertNil(mediaState.textRestriction)
        XCTAssertFalse(mediaState.canAttach(.photos) || mediaState.canAttach(.videos) || mediaState.canAttach(.photosAndVideos))
        XCTAssertNotNil(mediaState.attachRestrictionText(.photosAndVideos))
        XCTAssertTrue(mediaState.canAttach(.files) && mediaState.canAttach(.media) && mediaState.canAttach(.music))

        let musicOnly = state(channel(defaults: fileMediaRights.subtracting(.banSendMusic)))
        XCTAssertFalse(musicOnly.canAttach(.files))
        XCTAssertTrue(musicOnly.canAttach(.music) && musicOnly.canAttach(.media))

        let basicGroup = group(defaults: [.banSendText])
        XCTAssertFalse(basicGroup.canSendMessage())
        XCTAssertTrue(basicGroup.canSendMessage(media: photo()))
        XCTAssertFalse(group(defaults: [.banSendPhotos]).canSendMessage(media: photo()))
        XCTAssertTrue(state(basicGroup).canAttach(.photos))
    }

    func testFullBanCombinedRightsAndBoostBypassRules() {
        let everything = channel(defaults: sendingRightsFlags)
        XCTAssertTrue(isRestricted(state(everything).state))
        XCTAssertTrue(isRestricted(state(everything, required: 0).state))
        XCTAssertTrue(isAction(state(everything, required: 2, applied: 1).state))
        let boosted = state(everything, required: 2, applied: 2)
        XCTAssertEqual(boosted.state, .normal)
        XCTAssertNil(boosted.textRestriction)
        XCTAssertEqual(state(channel(defaults: sendingRightsFlags.subtracting(.banSendVoice))).state, .normal)
        XCTAssertTrue(isRestricted(state(group(defaults: sendingRightsFlags)).state))
        XCTAssertEqual(state(group(defaults: [.banSendText])).state, .normal)

        let combined = channel(defaults: [.banSendText], personal: sendingRightsFlags.union(.banSendGifs).subtracting(.banSendText))
        XCTAssertFalse(combined.canSendSomething())
        XCTAssertTrue(combined.canSendSomething(ignoreDefault: true))
        XCTAssertTrue(isRestricted(state(combined).state))
        XCTAssertTrue(isAction(state(combined, required: 2, applied: 1).state))
        let combinedBoosted = state(combined, required: 2, applied: 2)
        XCTAssertEqual(combinedBoosted.state, .normal)
        XCTAssertNil(combinedBoosted.textRestriction)
        XCTAssertFalse(combinedBoosted.canAttach(.media))

        XCTAssertEqual(state(channel(defaults: [.banSendText]), required: 2, applied: 1).textRestrictionBoosts, 2)
        XCTAssertNil(state(channel(defaults: [.banSendText]), required: 2, applied: 2).textRestriction)
        let personalBan = state(channel(personal: [.banSendText]), required: 2, applied: 2)
        XCTAssertNotNil(personalBan.textRestriction)
        XCTAssertNil(personalBan.textRestrictionBoosts)
        XCTAssertNil(state(channel(defaults: [.banSendText], personal: [.banSendText]), required: 2, applied: 1).textRestrictionBoosts)
        XCTAssertNil(state(group(defaults: [.banSendText]), required: 2).textRestrictionBoosts)
        XCTAssertNil(state(channel(defaults: [.banSendText]), required: 0).textRestrictionBoosts)

        for required: Int32? in [nil, 0] {
            let data = cached(required: required, applied: 5)
            XCTAssertFalse(canBypassChatRestrictions(data))
            XCTAssertNotNil(permissionText(from: everything, for: .banSendText, cachedData: data))
            XCTAssertFalse(everything.canSendMessage(media: photo(), cachedData: data))
        }
    }

    private func sendKind(_ facts: Value) -> String? {
        ChatInputRootPlanner.shared.resolve("sendUpdate", [facts, [:], 0], document: nil, cache: false)["kind"]?.asString
    }

    func testPaidSendCountsTextPartsAndForwards() {
        let paid = state(channel()).withUpdatedSendPaidMessageStars(StarsAmount(value: 10, nanos: 0))
        let full = String(repeating: "a", count: 4096)
        for (text, parts) in [(full, 1), (full + "b", 2), (full + String(repeating: " ", count: 4096) + "b", 2)] {
            let chat = paid.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: text)).withUpdatedForwardMessageIds([message().id]) }
            XCTAssertEqual(chat.paidTextMessageCount, parts)
            guard case let .record(facts) = ChatInputView.sendFacts(from: chat) else { return XCTFail() }
            XCTAssertEqual(facts["textCount"], .int(parts))
            XCTAssertEqual(facts["forwardCount"], .int(1))
        }
        let contents = AssistantContents(.aiAssistant(title: "Assistant", status: ""))
        let assistant = state(channel(), mode: .customChatContents(contents: contents))
        for (article, files, edit) in [(true, false, false), (true, true, false), (false, true, false), (true, false, true)] {
            contents.hasStagedFiles = files
            guard case let .record(facts) = ChatInputView.sendFacts(from: edit ? assistant.withEditMessage(message()) : assistant, hasRichDraft: article) else { return XCTFail() }
            XCTAssertEqual(facts["draft"], .bool(true))
            XCTAssertEqual(facts["article"], .bool(article && !files && !edit))
        }
    }

    func testDraftsEditingStickersAdminsAndNonMembers() {
        let draft = ChatTextInputState(inputText: "Saved draft")
        let locked = state(channel(defaults: [.banSendText])).updatedInterfaceState { $0.withUpdatedInputState(draft) }
        XCTAssertEqual(locked.effectiveInput, draft)
        XCTAssertTrue(locked.inputForSending.inputText.isEmpty)
        XCTAssertFalse(locked.abilityToSend)
        XCTAssertEqual(sendKind(ChatInputView.sendFacts(from: locked, hasRichDraft: true)), "voice")

        let forwarded = message(media: [photo()])
        let forwarding = locked.updatedInterfaceState { $0.withUpdatedForwardMessageIds([forwarded.id]).withUpdatedForwardMessages([forwarded]) }
        XCTAssertTrue(forwarding.abilityToSend)
        XCTAssertEqual(sendKind(ChatInputView.sendFacts(from: forwarding)), "send")

        let unlocked = locked.updatingHeader { $0.peer = channel() }
        XCTAssertEqual(unlocked.inputForSending, draft)
        XCTAssertTrue(unlocked.abilityToSend)

        let editing = state(channel(defaults: [.banSendText])).withEditMessage(message())
        XCTAssertNil(editing.textRestriction)
        XCTAssertNil(editing.textRestrictionBoosts)

        let sticker = TelegramMediaFileAttribute.Sticker(displayText: "", packReference: nil, maskData: nil)
        let video = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 64, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let filesBanned = channel(defaults: [.banSendFiles, .banSendVideos, .banSendGifs])
        let stickersBanned = channel(defaults: [.banSendStickers])
        for item in [file(mimeType: "image/webp", attributes: [sticker]), file(mimeType: "application/x-tgsticker", attributes: [.FileName(fileName: "sticker.tgs"), sticker]), file(mimeType: "video/webm", attributes: [sticker, video, .Animated])] {
            XCTAssertNil(state(filesBanned).sendRefusal(for: item))
            XCTAssertNotNil(state(stickersBanned).sendRefusal(for: item))
        }
        XCTAssertNotNil(state(filesBanned).sendRefusal(for: file()))
        XCTAssertNil(state(stickersBanned).sendRefusal(for: file()))

        let admin = state(channel(defaults: sendingRightsFlags, personal: sendingRightsFlags, admin: true))
        XCTAssertEqual(admin.state, .normal)
        XCTAssertNil(admin.textRestriction)
        XCTAssertTrue(admin.canAttach(.media))

        let kicked = channel(defaults: sendingRightsFlags, status: .kicked)
        XCTAssertNotNil(state(kicked, required: 2, applied: 2).sendRefusal(for: photo()))
        XCTAssertFalse(state(kicked, required: 2, applied: 2).canAttach(.media))
    }
}
