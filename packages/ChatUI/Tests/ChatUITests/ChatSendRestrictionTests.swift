import XCTest
import ChatPermissions
import Postbox
import TelegramCore
import TelegramUtils
import ChatModeTypes
import InputView
@testable import ChatUI

final class ChatSendRestrictionTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
    private let fileMediaRights: TelegramChatBannedRightsFlags = [.banSendPhotos, .banSendVideos, .banSendFiles, .banSendMusic, .banSendGifs, .banSendStickers]

    override func setUp() {
        super.setUp()
        let previous = ChatInterfaceHooks.isInstalled ? ChatInterfaceHooks.shared : nil
        addTeardownBlock {
            if let previous { ChatInterfaceHooks.install(previous) }
        }
        if !ChatInterfaceHooks.isInstalled {
            ChatInterfaceHooks.install(.init(executeUrl: { _, _ in }, executeConfirmedUrl: { _, _ in }, makeNewPollController: { _, _ in nil }, makeTopicIconFile: { _, _, _ in fatalError() }, peerIsForum: { _ in false }))
        }
    }

    private func rights(_ flags: TelegramChatBannedRightsFlags) -> TelegramChatBannedRights? {
        return flags.isEmpty ? nil : TelegramChatBannedRights(flags: flags, untilDate: Int32.max)
    }

    private func channel(defaults: TelegramChatBannedRightsFlags = [], personal: TelegramChatBannedRightsFlags = [], admin: Bool = false, status: TelegramChannelParticipationStatus = .member) -> TelegramChannel {
        return TelegramChannel(id: peerId, accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canBanUsers]) : nil, bannedRights: rights(personal), defaultBannedRights: rights(defaults), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(defaults: TelegramChatBannedRightsFlags) -> TelegramGroup {
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), title: "Group", photo: [], participantCount: 10, role: .member, membership: .Member, flags: [], defaultBannedRights: rights(defaults), migrationReference: nil, creationDate: 0, version: 0)
    }

    private func cached(required: Int32?, applied: Int32? = nil) -> CachedChannelData {
        return CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied)
    }

    private func state(_ peer: Peer, required: Int32? = nil, applied: Int32? = nil) -> ChatPresentationInterfaceState {
        return ChatPresentationInterfaceState(chatLocation: .peer(peer.id), chatMode: .history)
            .updatedPeer { _ in peer }
            .withUpdatedCachedData(cached(required: required, applied: applied))
    }

    private func photo() -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(mimeType: String = "application/octet-stream", attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: 1, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(media: [Media] = []) -> Message {
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Existing message", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func isRestricted(_ state: ChatState) -> Bool {
        if case .restricted = state { return true }
        return false
    }

    private func isAction(_ state: ChatState) -> Bool {
        if case .action = state { return true }
        return false
    }

    func testTextBanKeepsTheComposerForAllowedMedia() {
        let peer = channel(defaults: [.banSendText])
        let presentation = state(peer)
        XCTAssertEqual(presentation.state, .normal)
        XCTAssertNotNil(presentation.textRestriction)
        XCTAssertTrue(presentation.canAttach(.photosAndVideos))
        XCTAssertTrue(presentation.canAttach(.files))
        XCTAssertTrue(presentation.canAttach(.media))
        XCTAssertFalse(presentation.canAttach(.location))
        XCTAssertFalse(peer.canSendMessage(cachedData: presentation.cachedData))
        XCTAssertTrue(peer.canSendMessage(media: photo(), cachedData: presentation.cachedData))
        XCTAssertEqual(presentation.allowedSendingKinds, ["photo", "video", "voice", "round", "file", "music", "sticker"])
    }

    func testMediaBanKeepsTextAndHidesBannedPickers() {
        let presentation = state(channel(defaults: [.banSendPhotos, .banSendVideos]))
        XCTAssertEqual(presentation.state, .normal)
        XCTAssertNil(presentation.textRestriction)
        XCTAssertFalse(presentation.canAttach(.photos))
        XCTAssertFalse(presentation.canAttach(.videos))
        XCTAssertFalse(presentation.canAttach(.photosAndVideos))
        XCTAssertNotNil(presentation.attachRestrictionText(.photosAndVideos))
        XCTAssertTrue(presentation.canAttach(.files))
        XCTAssertTrue(presentation.canAttach(.media))
        XCTAssertTrue(presentation.canAttach(.music))

        let musicOnly = state(channel(defaults: fileMediaRights.subtracting(.banSendMusic)))
        XCTAssertFalse(musicOnly.canAttach(.files))
        XCTAssertTrue(musicOnly.canAttach(.music))
        XCTAssertTrue(musicOnly.canAttach(.media))
    }

    func testOnlyAFullBanReplacesTheComposer() {
        let everything = channel(defaults: sendingRightsFlags)
        XCTAssertTrue(isRestricted(state(everything).state))
        XCTAssertTrue(isRestricted(state(everything, required: 0).state))
        XCTAssertTrue(isAction(state(everything, required: 2, applied: 1).state))
        let boosted = state(everything, required: 2, applied: 2)
        XCTAssertEqual(boosted.state, .normal)
        XCTAssertNil(boosted.textRestriction)

        let allButVoice = channel(defaults: sendingRightsFlags.subtracting(.banSendVoice))
        XCTAssertEqual(state(allButVoice).state, .normal)

        XCTAssertTrue(isRestricted(state(group(defaults: sendingRightsFlags)).state))
        XCTAssertEqual(state(group(defaults: [.banSendText])).state, .normal)
    }

    func testDefaultAndPersonalBansCombine() {
        let peer = channel(defaults: [.banSendText], personal: sendingRightsFlags.union(.banSendGifs).subtracting(.banSendText))
        XCTAssertFalse(peer.canSendSomething())
        XCTAssertTrue(peer.canSendSomething(ignoreDefault: true))
        XCTAssertTrue(isRestricted(state(peer).state))
        XCTAssertTrue(isAction(state(peer, required: 2, applied: 1).state))
        let boosted = state(peer, required: 2, applied: 2)
        XCTAssertEqual(boosted.state, .normal)
        XCTAssertNil(boosted.textRestriction)
        XCTAssertFalse(boosted.canAttach(.media))
    }

    func testBoostsLiftOnlyDefaultBans() {
        let defaultBan = state(channel(defaults: [.banSendText]), required: 2, applied: 1)
        XCTAssertEqual(defaultBan.textRestrictionBoosts, 2)
        XCTAssertNil(state(channel(defaults: [.banSendText]), required: 2, applied: 2).textRestriction)

        let personalBan = state(channel(personal: [.banSendText]), required: 2, applied: 2)
        XCTAssertNotNil(personalBan.textRestriction)
        XCTAssertNil(personalBan.textRestrictionBoosts)
        XCTAssertNil(state(channel(defaults: [.banSendText], personal: [.banSendText]), required: 2, applied: 1).textRestrictionBoosts)
        XCTAssertNil(state(group(defaults: [.banSendText]), required: 2).textRestrictionBoosts)
        XCTAssertNil(state(channel(defaults: [.banSendText]), required: 0).textRestrictionBoosts)
    }

    func testMissingOrZeroBoostThresholdNeverBypassesBans() {
        let peer = channel(defaults: sendingRightsFlags)
        for required: Int32? in [nil, 0] {
            let data = cached(required: required, applied: 5)
            XCTAssertFalse(canBypassChatRestrictions(data))
            XCTAssertNotNil(permissionText(from: peer, for: .banSendText, cachedData: data))
            XCTAssertFalse(peer.canSendMessage(media: photo(), cachedData: data))
        }
    }

    func testBasicGroupMediaIsCheckedByItsOwnRight() {
        let peer = group(defaults: [.banSendText])
        XCTAssertFalse(peer.canSendMessage())
        XCTAssertTrue(peer.canSendMessage(media: photo()))
        XCTAssertFalse(group(defaults: [.banSendPhotos]).canSendMessage(media: photo()))
        XCTAssertTrue(state(peer).canAttach(.photos))
    }

    func testHiddenDraftIsKeptButNotSent() {
        let draft = ChatTextInputState(inputText: "Saved draft")
        let presentation = state(channel(defaults: [.banSendText]))
            .updatedInterfaceState { $0.withUpdatedInputState(draft) }
        XCTAssertEqual(presentation.effectiveInput, draft)
        XCTAssertTrue(presentation.inputForSending.inputText.isEmpty)
        XCTAssertFalse(presentation.abilityToSend)
        XCTAssertEqual(ChatInputView.sendButtonState(from: presentation, hasRichDraft: true).kind, .voice)

        let forwarded = message(media: [photo()])
        let forwarding = presentation.updatedInterfaceState {
            $0.withUpdatedForwardMessageIds([forwarded.id]).withUpdatedForwardMessages([forwarded])
        }
        XCTAssertTrue(forwarding.abilityToSend)
        XCTAssertEqual(ChatInputView.sendButtonState(from: forwarding).kind, .send)

        let unlocked = presentation.updatedPeer { _ in self.channel() }
        XCTAssertEqual(unlocked.inputForSending, draft)
        XCTAssertTrue(unlocked.abilityToSend)
    }

    func testEditingIsNotTextLocked() {
        let presentation = state(channel(defaults: [.banSendText])).withEditMessage(message())
        XCTAssertNil(presentation.textRestriction)
        XCTAssertNil(presentation.textRestrictionBoosts)
    }

    func testStickersUseTheStickerRight() {
        let sticker = TelegramMediaFileAttribute.Sticker(displayText: "", packReference: nil, maskData: nil)
        let video = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 64, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let stickers = [
            file(mimeType: "image/webp", attributes: [sticker]),
            file(mimeType: "application/x-tgsticker", attributes: [.FileName(fileName: "sticker.tgs"), sticker]),
            file(mimeType: "video/webm", attributes: [sticker, video, .Animated]),
        ]
        let filesBanned = channel(defaults: [.banSendFiles, .banSendVideos, .banSendGifs])
        let stickersBanned = channel(defaults: [.banSendStickers])
        for item in stickers {
            XCTAssertNil(checkMediaPermission(item, for: filesBanned))
            XCTAssertNotNil(checkMediaPermission(item, for: stickersBanned))
        }
        XCTAssertNotNil(checkMediaPermission(file(), for: filesBanned))
        XCTAssertNil(checkMediaPermission(file(), for: stickersBanned))
    }

    func testAdminsAndNonMembers() {
        let admin = state(channel(defaults: sendingRightsFlags, personal: sendingRightsFlags, admin: true))
        XCTAssertEqual(admin.state, .normal)
        XCTAssertNil(admin.textRestriction)
        XCTAssertTrue(admin.canAttach(.media))

        let kicked = channel(defaults: sendingRightsFlags, status: .kicked)
        XCTAssertFalse(kicked.canSendMessage(media: photo(), cachedData: cached(required: 2, applied: 2)))
        XCTAssertFalse(state(kicked, required: 2, applied: 2).canAttach(.media))
    }
}
