import XCTest
import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import TelegramTheme
@testable import StoriesUI
@testable import StoryContent

final class StorySharingTests: XCTestCase {
    private let ownerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))

    private static let retainedImages: [NSImage] = {
        return ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand"].map { name in
            if let image = NSImage(named: name) {
                return image
            }
            let image = StoriesTestTheme.image.copy() as! NSImage
            _ = image.setName(name)
            return image
        }
    }()

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        _ = StorySharingTests.retainedImages
        StoriesTestTheme.installWithApplication()
    }

    private final class DeferredStory: StoryLayoutView {
        let loaded = ValuePromise<Bool>(false, ignoreRepeated: true)

        override var getReady: Signal<Bool, NoError> {
            return loaded.get() |> filter { $0 } |> take(1)
        }
    }

    func testSkippingAnUnreadyStoryKeepsOnlyTheLastDisplayedMediaUntilItsReplacementIsReady() {
        let size = NSMakeSize(600, 700)
        let viewer = StoryListView(size: size)
        let host = NSView(frame: size.bounds)
        let controls = NSView(frame: host.bounds)
        host.addSubview(controls)
        let first = DeferredStory(frame: host.bounds)
        host.addSubview(first.surface)
        first.loaded.set(true)
        viewer.revealWhenReady(first, replacing: nil)
        var visible = first
        for _ in 0 ..< 80 {
            let skipped = DeferredStory(frame: host.bounds)
            host.addSubview(skipped.surface)
            viewer.revealWhenReady(skipped, replacing: visible)
            XCTAssertTrue(visible.surface.superview === host)
            let next = DeferredStory(frame: host.bounds)
            host.addSubview(next.surface)
            viewer.revealWhenReady(next, replacing: skipped)
            XCTAssertNil(skipped.surface.superview)
            skipped.loaded.set(true)
            XCTAssertTrue(visible.surface.superview === host)
            XCTAssertTrue(next.surface.superview === host)
            next.loaded.set(true)
            XCTAssertNil(visible.surface.superview)
            XCTAssertTrue(next.surface.superview === host)
            XCTAssertTrue(controls.superview === host)
            XCTAssertEqual(host.subviews.count, 2)
            visible = next
        }
    }

    private func story(id: Int32) -> StoryContentItem {
        let peer = TelegramUser(id: ownerId, accessHash: nil, firstName: "Owner", lastName: nil, username: "storyowner", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let item = EngineStoryItem(id: id, timestamp: 0, expirationTimestamp: 3600, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
        return StoryContentItem(position: nil, dayCounters: nil, peer: .user(peer), storyItem: item, itemPeer: nil)
    }

    private func author(_ id: Int64) -> EnginePeer {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        return .user(TelegramUser(id: peerId, accessHash: .personal(id), firstName: "Author", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    func testEqualStoryNumbersSwitchMediaAndInvalidateThePreviousAuthorsReply() {
        let group = author(100)
        let other = author(101)
        let source = story(id: 7)
        func slice(_ peer: EnginePeer?) -> StoryContentContextState.FocusedSlice {
            let item = StoryContentItem(position: 0, dayCounters: nil, peer: peer ?? group, storyItem: source.storyItem, itemPeer: peer)
            let data = StoryContentContextState.AdditionalPeerData(areVoiceMessagesAvailable: false, canViewStats: false, premiumRequired: false, preferHighQualityStories: false, slowModeTimeout: nil, slowModeValidUntilTimestamp: nil, canAvoidRestrictions: false, paidMessage: nil)
            return .init(peer: group, additionalPeerData: data, item: item, totalCount: 2, previousItemId: nil, nextItemId: 7, allItems: [item], forwardInfoStories: [:])
        }
        let profile = slice(nil)
        let search = slice(other)
        XCTAssertEqual(profile.mediaId, StoryId(peerId: group.id, id: 7))
        XCTAssertEqual(search.mediaId, StoryId(peerId: other.id, id: 7))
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

    func testListTransitionUsesTheFocusedAuthorsTileOnOpenAndClose() {
        let group = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        let message = MessageId(peerId: group, namespace: 0, id: 33)
        let groupTile = NSView(frame: NSRect(x: 12, y: 20, width: 90, height: 120))
        let authorTile = NSView(frame: NSRect(x: 104, y: 20, width: 90, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 180), styleMask: .borderless, backing: .buffered, defer: false)
        guard let host = window.contentView else { return XCTFail() }
        host.addSubview(groupTile)
        host.addSubview(authorTile)
        let source = story(id: 7)
        var focused: StoryContentItem? = StoryContentItem(position: 1, dayCounters: nil, peer: source.peer, storyItem: source.storyItem, itemPeer: source.peer)
        let transition = StoryViewerLoomLibrary.listTransition(.init(peerId: ownerId, id: 7, messageId: message, transitionSlot: { [ownerId] peerId, messageId, id in
            XCTAssertEqual(messageId, message)
            guard id == 7 else { return nil }
            return ObjectIdentifier(peerId == ownerId ? authorTile : groupTile)
        }), groupId: group, focused: { focused })

        func endpoint() -> NSRect? {
            guard let slot = transition?.transitionSlot?(group, message, 7), let tile = host.subviews.first(where: { ObjectIdentifier($0) == slot }) else { return nil }
            return StoryMorphEndpoint.resolve(tile, in: host)?.shape.rect
        }
        defer { window.orderOut(nil) }
        XCTAssertEqual(endpoint(), authorTile.frame)
        focused = story(id: 7)
        XCTAssertEqual(endpoint(), groupTile.frame)
        focused = nil
        XCTAssertNil(transition?.transitionSlot?(group, message, 8))
    }
}
