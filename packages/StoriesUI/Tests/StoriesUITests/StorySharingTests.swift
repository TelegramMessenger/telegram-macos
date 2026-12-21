import XCTest
import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import TelegramTheme
@testable import StoriesUI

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
        StoriesTestTheme.install()
    }

    private final class DeferredStory: StoryLayoutView {
        let loaded = ValuePromise<Bool>(false, ignoreRepeated: true)

        override var getReady: Signal<Bool, NoError> {
            return loaded.get() |> filter { $0 } |> take(1)
        }
    }

    func testSkippingAnUnreadyStoryKeepsOnlyTheLastDisplayedMediaUntilItsReplacementIsReady() {
        let viewer = StoryListView(frame: NSMakeRect(0, 0, 600, 700))
        let host = NSView(frame: viewer.frame.size.bounds)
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

    private func story(id: Int32 = 1, timestamp: Int32 = 0, isPublic: Bool = true, protected: Bool = false, username: String? = "storyowner", isMy: Bool = false, views: EngineStoryItem.Views? = nil) -> StoryContentItem {
        let peer = TelegramUser(id: ownerId, accessHash: nil, firstName: "Owner", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let item = EngineStoryItem(id: id, timestamp: timestamp, expirationTimestamp: 3600, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: views, privacy: nil, isPinned: false, isExpired: false, isPublic: isPublic, isPending: false, isCloseFriends: !isPublic, isContacts: false, isSelectedContacts: false, isForwardingDisabled: protected, isEdited: false, isMy: isMy, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
        return StoryContentItem(position: nil, dayCounters: nil, peer: .user(peer), storyItem: item, itemPeer: nil)
    }

    private func author(_ id: Int64) -> EnginePeer {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        return .user(TelegramUser(id: peerId, accessHash: .personal(id), firstName: "Author", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    func testSubscriptionOrderRetainsSeenPeersAndKeepsTheAccountFirst() {
        func item(_ id: Int64, unseen: Bool = false, pending: Bool = false, marker: Int32 = 0) -> EngineStorySubscriptions.Item {
            .init(peer: author(id), hasUnseen: unseen, hasUnseenCloseFriends: false, hasLiveItems: false,
                  hasPending: pending, storyCount: 1, unseenCount: unseen ? 1 : 0, lastTimestamp: marker)
        }
        func updates(_ order: inout StorySubscriptionOrder, _ items: [EngineStorySubscriptions.Item], account: EngineStorySubscriptions.Item? = nil,
                     focus: PeerId? = nil, single: Bool = false, hidden: Bool = false) -> [EngineStorySubscriptions.Item] {
            order.update(.init(accountItem: account, items: items, hasMoreToken: nil), focusedPeerId: focus, accountPeerId: ownerId,
                         singlePeer: single, isHidden: hidden).items
        }
        var order = StorySubscriptionOrder(fixedSubscriptionOrder: [author(3).id, author(2).id])
        let own = item(100, pending: true)
        XCTAssertEqual(updates(&order, [item(1), item(2, unseen: true), item(3)], account: own), [own, item(2, unseen: true)])
        XCTAssertEqual(updates(&order, [item(1), item(3, unseen: true), item(2)], account: item(100)), [item(100), item(2), item(3, unseen: true)])
        order = .init(fixedSubscriptionOrder: [author(3).id, author(3).id])
        XCTAssertEqual(updates(&order, [item(3), item(3, unseen: true, marker: 1), item(1)], focus: author(3).id), [item(3), item(3), item(1)])
        order = .init(fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1)], account: own, focus: ownerId, hidden: true), [])
        order = .init(fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1)], account: own, focus: ownerId), [own])
        XCTAssertEqual(updates(&order, [item(1)], account: item(100)), [item(100)])
        order = .init(fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1, unseen: true)], focus: ownerId, single: true), [item(1, unseen: true)])
        XCTAssertEqual(updates(&order, [item(2)], single: true), [item(2)])
    }

    func testStoredStoriesKeepTheChannelReferencePolicyAndResolvedPeers() throws {
        let owner = author(10)
        let channel = author(11)
        let missing = author(12)
        let media = story().storyItem.media._asMedia()
        let coordinates = MediaArea.Coordinates(x: 2, y: 4, width: 8, height: 16, rotation: 0, cornerRadius: nil)
        let area = MediaArea.channelMessage(coordinates: coordinates, messageId: .init(peerId: channel.id, namespace: 0, id: 21))
        let views = Stories.Item.Views(seenCount: 25, reactedCount: 4, forwardCount: 3, seenPeerIds: [channel.id, missing.id, owner.id], reactions: [], hasList: true)
        let privacy = Stories.Item.Privacy(base: .contacts, additionallyIncludePeers: [owner.id])
        func fixture(_ media: Media?, forward: Stories.Item.ForwardInfo? = nil) -> Stories.Item {
            .init(id: 7, timestamp: 2, expirationTimestamp: 5, media: media, alternativeMediaList: [story(id: 2).storyItem.media._asMedia()],
                  mediaAreas: [area], text: "Caption", entities: [.init(range: 0 ..< 3, type: .Bold)], views: views, privacy: privacy,
                  isPinned: true, isExpired: false, isPublic: false, isCloseFriends: true, isContacts: true, isSelectedContacts: false,
                  isForwardingDisabled: true, isEdited: true, isMy: false, myReaction: .builtin("👍"),
                  forwardInfo: forward, music: nil, authorId: owner.id, folderIds: [3, 2])
        }
        let peers = [owner.id: owner._asPeer(), channel.id: channel._asPeer()]
        let item = fixture(media)
        let multi = try XCTUnwrap(projectStoredStory(from: item, peers: peers, includeChannelReference: true))
        let single = try XCTUnwrap(projectStoredStory(from: item, peers: peers, includeChannelReference: false))
        XCTAssertEqual(multi.forwardInfo, .known(peer: channel, storyId: 0, isModified: false))
        XCTAssertNil(single.forwardInfo)
        XCTAssertEqual(single.views?.seenPeers, [channel, owner])
        XCTAssertEqual(single.author, owner)
        XCTAssertEqual(single.asStoryItem().folderIds, item.folderIds)
        XCTAssertEqual(single.asStoryItem().privacy, item.privacy)
        XCTAssertEqual(single.entities, item.entities)
        XCTAssertEqual(single.myReaction, item.myReaction)
        XCTAssertTrue(single.isForwardingDisabled && single.isEdited && !single.isPending)
        XCTAssertNil(projectStoredStory(from: fixture(nil), peers: peers, includeChannelReference: true))
        let explicit = fixture(media, forward: .unknown(name: "Original", isModified: true))
        XCTAssertEqual(projectStoredStory(from: explicit, peers: peers, includeChannelReference: true)?.forwardInfo, .unknown(name: "Original", isModified: true))

        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: directory) } }
        let key = try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32)))
        let salt = try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: key, salt: salt)
        let postbox = openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration,
                                  encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: false,
                                  isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let forwarded = fixture(media, forward: .known(peerId: missing.id, storyId: 61, isModified: false))
        let missingId = StoryId(peerId: missing.id, id: 61)
        let resolved = postbox |> mapToSignal { result -> Signal<StoryDependencies, NoError> in
            guard case let .postbox(database) = result else { return .complete() }
            return database.mediaBox.cacheStorageBox.totalSize() |> take(1) |> mapToSignal { _ in
                database.transaction { transaction in
                    transaction.updatePeersInternal(Array(peers.values), update: { _, peer in peer })
                    var dependencies = StoryDependencies()
                    dependencies.add(forwarded, transaction: transaction)
                    return dependencies
                }
            }
        }
        let read = expectation(description: "Resolve stored story dependencies")
        let request = (resolved |> take(1) |> deliverOnMainQueue).start(next: { dependencies in
            XCTAssertEqual(Set(dependencies.peers.keys), Set(peers.keys))
            XCTAssertTrue(dependencies.cachedStories.keys.contains(missingId))
            XCTAssertNil(dependencies.cachedStories[missingId] ?? nil)
            read.fulfill()
        })
        defer { request.dispose() }
        wait(for: [read], timeout: 5)
    }

    private func row(_ owner: PeerId, _ number: Int32) -> StoryListContext.State.Item {
        let id = StoryId(peerId: owner, id: number)
        return StoryListContext.State.Item(id: id, storyItem: story(id: number).storyItem, peer: nil)
    }

    func testSearchFocusFollowsTheAuthorAcrossStepsAndReordering() {
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        let rows = [row(ownerId, 7), row(other, 7), row(other, 5), row(ownerId, 5)]
        var focus = PeerStoryListContentContextImpl.Focus()
        XCTAssertNil(focus.update([], initialId: rows[1].id))
        XCTAssertEqual(focus.update(rows, initialId: rows[1].id), 1)
        XCTAssertTrue(focus.navigate(.next))
        XCTAssertEqual(focus.update(rows, initialId: nil), 2)
        XCTAssertTrue(focus.navigate(.next))
        XCTAssertEqual(focus.update(rows, initialId: nil), 3)
        XCTAssertFalse(focus.navigate(.next))
        XCTAssertTrue(focus.navigate(.previous))
        XCTAssertEqual(focus.update(rows, initialId: nil), 2)
        XCTAssertTrue(focus.navigate(.previous))
        XCTAssertEqual(focus.update(rows, initialId: nil), 1)
        XCTAssertEqual(focus.update([rows[3], rows[0], rows[2], rows[1]], initialId: nil), 3)
    }

    func testDeletingFocusedStoryKeepsItsDisplayedNeighborAheadOfPinnedRows() {
        let rows = [12, 45, 20, 10].map { row(ownerId, Int32($0)) }
        var focus = PeerStoryListContentContextImpl.Focus()
        XCTAssertEqual(focus.update(rows, initialId: rows[2].id), 2)
        XCTAssertEqual(focus.update([rows[0], rows[1], rows[3]], initialId: nil), 2)
        XCTAssertEqual(focus.update(rows, initialId: nil), 3)
        XCTAssertEqual(focus.update(Array(rows.dropLast()), initialId: nil), 2)
        XCTAssertEqual(focus.update([rows[0], rows[1]], initialId: nil), 1)
        XCTAssertTrue(focus.navigate(.id(12)))
        XCTAssertEqual(focus.update(rows, initialId: nil), 0)
        XCTAssertFalse(focus.navigate(.previous))
        XCTAssertFalse(focus.navigate(.id(99)))
        XCTAssertNil(focus.update([], initialId: nil))
        XCTAssertFalse(focus.navigate(.next))
        XCTAssertEqual(focus.update(rows, initialId: StoryId(peerId: ownerId, id: 11)), 3)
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

    func testStoryProgressUsesFocusedRowWhenDifferentAuthorsShareAnId() {
        let otherId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        func item(_ peer: PeerId, _ id: Int32, _ timestamp: Int32) -> StoryListContext.State.Item {
            StoryListContext.State.Item(id: StoryId(peerId: peer, id: id), storyItem: story(id: id, timestamp: timestamp).storyItem, peer: nil)
        }
        let items = [item(ownerId, 7, 10), item(otherId, 7, 100000), item(ownerId, 9, 11), item(otherId, 9, 12)]
        func counters(_ index: Int) -> StoryContentItem.DayCounters {
            PeerStoryListContentContextImpl.dayCounters(in: items, focusedIndex: index) { $0 / 86400 }
        }

        XCTAssertEqual(counters(0), .init(position: 0, totalCount: 3))
        XCTAssertEqual(counters(1), .init(position: 0, totalCount: 1))
        XCTAssertEqual(counters(2), .init(position: 1, totalCount: 3))
        XCTAssertEqual(counters(3), .init(position: 2, totalCount: 3))
    }

    func testStorySearchPreloadsEachAuthorsMediaAndRefreshesOnlyOwnViews() {
        let account = author(100)
        let first = author(101)
        let second = author(102)
        func item(_ peer: EnginePeer, _ id: Int32, includePeer: Bool = true) -> StoryListContext.State.Item {
            StoryListContext.State.Item(id: StoryId(peerId: peer.id, id: id), storyItem: story(id: id).storyItem, peer: includePeer ? peer : nil)
        }
        let items = [item(first, 8), item(first, 7), item(second, 7), item(account, 3, includePeer: false), item(second, 5)]
        let window = PeerStoryListContentContextImpl.mediaWindow(in: items, focusedIndex: 0, group: account, accountPeerId: account.id, preferHighQualityStories: false)
        XCTAssertEqual(window.preloads.map { $0.peer.id }, [first.id, second.id, account.id])
        XCTAssertEqual(window.preloads.map { $0.storyId }, [7, 7, 3])
        XCTAssertEqual(window.preloads.map { $0.priority }, [.top(position: 0), .top(position: 1), .top(position: 2)])
        XCTAssertEqual(window.refresh, [StoryKey(peerId: account.id, id: 3)])

        let last = PeerStoryListContentContextImpl.mediaWindow(in: items, focusedIndex: 4, group: account, accountPeerId: account.id, preferHighQualityStories: true)
        XCTAssertTrue(last.preloads.isEmpty)
        XCTAssertTrue(last.refresh.isEmpty)

        let unresolved = [item(account, 1, includePeer: false), item(first, 2, includePeer: false)]
        let partial = PeerStoryListContentContextImpl.mediaWindow(in: unresolved, focusedIndex: 0, group: account, accountPeerId: account.id, preferHighQualityStories: false)
        XCTAssertTrue(partial.preloads.isEmpty)
        XCTAssertEqual(partial.refresh, [StoryKey(peerId: account.id, id: 1)])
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

    func testForwardingRequiresPublicStoryAndPermission() {
        for isPublic in [false, true] {
            for protected in [false, true] {
                XCTAssertEqual(story(isPublic: isPublic, protected: protected).sharable, isPublic && !protected)
            }
        }
    }

    func testPublicProtectedStoryKeepsItsCopyableLink() {
        let value = story(protected: true)
        XCTAssertFalse(value.sharable)
        XCTAssertTrue(value.canCopyLink)
    }

    func testCopyLinkStillRequiresPublicStoryAndUsername() {
        for isPublic in [false, true] {
            for username: String? in [nil, "storyowner"] {
                for protected in [false, true] {
                    XCTAssertEqual(story(isPublic: isPublic, protected: protected, username: username).canCopyLink, isPublic && username != nil)
                }
            }
        }
    }

    func testOwnStoryDoesNotOverrideForwardingProtection() {
        XCTAssertFalse(story(protected: true, isMy: true).sharable)
        XCTAssertTrue(story(isMy: true).sharable)
    }
}
