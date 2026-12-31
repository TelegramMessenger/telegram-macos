import Foundation
import InAppSettings
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import XCTest
@testable import StoriesUI
@testable import StoryContent

func testStory(id: Int32, owner: EnginePeer.Id) -> StoryContentItem {
    let peer = TelegramUser(id: owner, accessHash: nil, firstName: "Owner", lastName: nil, username: "storyowner", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    let media = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    let item = EngineStoryItem(id: id, timestamp: 0, expirationTimestamp: 3600, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
    return StoryContentItem(position: nil, dayCounters: nil, peer: .user(peer), storyItem: item, itemPeer: nil)
}

final class StoryInteractionTests: XCTestCase {
    func testRepliesLastOnlyForTheSignedInSession() {
        var drafts: AccountDrafts? = AccountDrafts()
        weak var session = drafts
        let viewer = StoryInteraction(drafts: drafts), owner = EnginePeer.Id(1)
        viewer.update { $0.inputs[owner] = .init(inputText: "pending", selectionRange: 0..<0, attributes: []); $0.closed = true }
        XCTAssertEqual(StoryInteraction(drafts: drafts).presentation.inputs[owner]?.inputText, "pending")
        drafts = nil
        XCTAssertNil(session)
        XCTAssertTrue(StoryInteraction(drafts: AccountDrafts()).presentation.inputs.isEmpty)
    }
    func testTheViewerPausesThePlayerOnceAndLetsItGoOnOnce() {
        let interaction = StoryInteraction()
        var pauses = 0, resumes = 0, playing = false
        func film() {
            interaction.quietAudio {
                guard playing else { return nil }
                playing = false
                pauses += 1
                return { resumes += 1 }
            }
        }
        film()
        interaction.resumeAudio()
        XCTAssertEqual([pauses, resumes], [0, 0])
        playing = true
        film()
        film()
        interaction.resumeAudio()
        interaction.resumeAudio()
        XCTAssertEqual([pauses, resumes], [1, 1])
    }

    func testSwitchingTheSoundOnBringsBackTheLevelFromBefore() {
        let settings = DesktopSettingsBackend.device, key = "kStoryVolumeRate"
        let saved = settings.value(key, as: Float.self), muted = settings.value("kStoryMuted", as: Bool.self)
        defer { settings.set(saved, for: key); settings.set(muted, for: "kStoryMuted") }
        let first = StoryInteraction()
        first.setVolume(0.3)
        first.keepVolume(0.3)
        first.toggleMuted()
        let next = StoryInteraction()
        XCTAssertTrue(next.presentation.isMuted)
        next.toggleMuted()
        XCTAssertEqual(next.presentation.volume, 0.3)
        next.setVolume(0.1)
        next.setVolume(0)
        next.keepVolume(0)
        XCTAssertTrue(StoryInteraction().presentation.isMuted)
        next.toggleMuted()
        XCTAssertEqual(next.presentation.volume, 0.3)
        settings.set(Float(0), for: key)
        DeviceSettings.storyIsMuted = true
        let old = StoryInteraction()
        old.toggleMuted()
        XCTAssertEqual(old.presentation.volume, 0.8)
    }

    func testTheShownVolumeSliderReachesTheStory() throws {
        var amounts: [Float] = [], kept: [Float] = []
        let presenter = LoomMenuPresenter(entries: [], style: .init(backdrop: .veil, dark: false, fill: .init(gray: 1, alpha: 1))) { _ in preconditionFailure() }
        StoryVolumeLoomMenu.listen(presenter, keep: { kept.append($0) }) { amounts.append($0) }
        let forwarded = try XCTUnwrap(presenter.onEvent)
        XCTAssertFalse(forwarded("change", [LoomCore.Value.double(0.3)]))
        XCTAssertFalse(forwarded("keep", [LoomCore.Value.double(0.3)]))
        XCTAssertEqual(amounts, [0.3])
        XCTAssertEqual(kept, [0.3])
    }

    private func author(_ id: Int64) -> EnginePeer {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        return .user(TelegramUser(id: peerId, accessHash: .personal(id), firstName: "Author", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    func testEqualStoryNumbersSwitchMediaAndInvalidateThePreviousAuthorsReply() {
        let group = author(100)
        let other = author(101)
        let source = testStory(id: 7, owner: group.id)
        func slice(_ peer: EnginePeer?) -> StoryContentContextState.FocusedSlice {
            let item = StoryContentItem(position: 0, dayCounters: nil, peer: peer ?? group, storyItem: source.storyItem, itemPeer: peer)
            let data = StoryContentContextState.AdditionalPeerData(areVoiceMessagesAvailable: false, canViewStats: false, premiumRequired: false, preferHighQualityStories: false, slowModeTimeout: nil, slowModeValidUntilTimestamp: nil, canAvoidRestrictions: false, paidMessage: nil)
            return .init(peer: group, additionalPeerData: data, item: item, totalCount: 2, previousItemId: nil, nextItemId: 7, allItems: [item], forwardInfoStories: [:])
        }
        let profile = slice(nil), search = slice(other)
        XCTAssertEqual(profile.mediaId, EngineStoryId(peerId: group.id, id: 7))
        XCTAssertEqual(search.mediaId, EngineStoryId(peerId: other.id, id: 7))
        XCTAssertEqual(search.mediaPeer, other)
        let interaction = StoryInteraction()
        func present(_ slice: StoryContentContextState.FocusedSlice) {
            interaction.update { value in
                value.entryId = slice.peer.id
                value.focusedStoryId = slice.mediaId
            }
        }
        present(profile)
        let canReply = interaction.captureReplyValidity()
        present(profile)
        XCTAssertTrue(canReply())
        present(search)
        XCTAssertFalse(canReply())
    }

    func testAnUnsentReplyIsThereWhenTheViewerIsOpenedAgain() {
        let drafts = AccountDrafts()
        func open() -> StoryInteraction {
            let viewer = StoryInteraction(drafts: drafts)
            viewer.update { $0.entryId = author(102).id }
            return viewer
        }
        let first = open()
        _ = first.appendText(.init(string: "hello"))
        first.update { $0.closed = true }
        let second = open()
        XCTAssertEqual(second.presentation.input.inputText, "hello")
        second.clearInput()
        second.update { $0.closed = true }
        XCTAssertEqual(open().presentation.input.inputText, "")
    }

    func testNestedInteractionUpdatePublishesBothSnapshotsInOrder() {
        let interaction = StoryInteraction()
        var updates: [StoryInteraction.Update] = []
        let disposable = interaction.presentationUpdates.start(next: { update in
            XCTAssertEqual(update.value, interaction.presentation)
            updates.append(update)
        })
        defer { disposable.dispose() }

        interaction.update(animated: false) { outer in
            interaction.update { inner in
                inner.longDown = true
            }
            XCTAssertTrue(interaction.presentation.longDown)
            outer.inputInFocus = true
        }
        interaction.update { _ in }

        XCTAssertEqual(updates.map { $0.value.longDown }, [false, true, false])
        XCTAssertEqual(updates.map { $0.value.inputInFocus }, [false, false, true])
        XCTAssertEqual(updates.map(\.animated), [false, true, false])
    }

    func testStoryInteractionReplyValidityAndLock() {
        let interaction = StoryInteraction(presentation: .init(isMuted: false))
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(101))
        interaction.update(animated: false) { current in
            current.entryId = peerId
            current.focusedStoryId = EngineStoryId(peerId: peerId, id: 1)
        }

        let validity = interaction.captureReplyValidity()
        let oneShot = interaction.captureReplyAction()
        XCTAssertTrue(validity())
        XCTAssertTrue(oneShot())
        XCTAssertFalse(oneShot())

        interaction.update { $0.lock = true; $0.messageStarPrice = 50 }
        interaction.update { $0.canViewStats = true }
        XCTAssertEqual(interaction.presentation.messageStarPrice, 50)

        interaction.update(animated: false) { current in
            current.focusedStoryId = EngineStoryId(peerId: peerId, id: 2)
        }
        XCTAssertFalse(validity())
        XCTAssertFalse(interaction.presentation.lock)
        XCTAssertNil(interaction.presentation.messageStarPrice)

        interaction.update(animated: false) { current in
            current.lock = true
        }
        XCTAssertTrue(interaction.presentation.inTransition)

        interaction.update(animated: false) { current in
            current.lock = false
        }
        XCTAssertFalse(interaction.presentation.inTransition)
    }

    func testOnlyTheReactionsWindowCountsAsAnOpenMenu() {
        let previous = Platform.current
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        defer { Platform.install(previous) }
        let reactions = NSObject(), other = NSObject()

        XCTAssertFalse(StoryInteraction.menuIsShown)
        windows.setName("sticker-picker", of: other)
        XCTAssertFalse(StoryInteraction.menuIsShown)
        windows.setName("reactions", of: reactions)
        XCTAssertTrue(StoryInteraction.menuIsShown)
        windows.close(reactions)
        XCTAssertFalse(StoryInteraction.menuIsShown)
    }

    func testAReleasedReactionsWindowNoLongerCountsAsAnOpenMenu() {
        let previous = Platform.current
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        defer { Platform.install(previous) }
        weak var released: NSObject?
        autoreleasepool {
            let reactions = NSObject()
            released = reactions
            windows.setName("reactions", of: reactions)
            XCTAssertTrue(StoryInteraction.menuIsShown)
        }
        XCTAssertNil(released)
        XCTAssertFalse(StoryInteraction.menuIsShown)
    }
}
