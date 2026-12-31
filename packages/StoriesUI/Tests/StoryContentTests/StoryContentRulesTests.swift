@_spi(Testing) import AccountTestSupport
import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoryContent

final class StoryContentRulesTests: StoryTestCase {
    private let ownerId = StoryTestCase.ownId

    private func row(_ owner: EnginePeer.Id, _ number: Int32) -> StoryListContext.State.Item {
        let id = EngineStoryId(peerId: owner, id: number)
        return StoryListContext.State.Item(id: id, storyItem: story(id: number).storyItem, peer: nil)
    }

    func testFullSizeStoryPreviewPreservesMediaReferenceAndDimensions() {
        let peer = PeerReference.channel(id: 8, accessHash: 9)
        let small = PixelDimensions(width: 20, height: 40), large = PixelDimensions(width: 120, height: 240)
        let resource = LocalFileMediaResource(fileId: 1)
        let representations = [small, large].map { TelegramMediaImageRepresentation(dimensions: $0, resource: resource, progressiveSizes: [], immediateThumbnailData: nil) }
        let photo = TelegramMediaImage(imageId: .init(namespace: 0, id: 1), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = TelegramMediaFile(fileId: .init(namespace: 0, id: 2), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1, attributes: [.Video(duration: 5, size: large, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        guard case let .photo(.story(photoPeer, photoId, photoMedia), photoSize)? = StoryPreviewMedia(peer: peer, storyId: 7, media: .image(photo)),
              case let .video(.story(videoPeer, videoId, videoMedia), videoSize)? = StoryPreviewMedia(peer: peer, storyId: 8, media: .file(video)) else { return XCTFail("Missing a full-size preview") }
        XCTAssertEqual([photoPeer, videoPeer], [peer, peer])
        XCTAssertEqual([photoId, videoId], [7, 8])
        XCTAssertTrue(photoMedia === photo && videoMedia === video)
        XCTAssertEqual([photoSize, videoSize], [small, large])
        XCTAssertNil(StoryPreviewMedia(peer: peer, storyId: 9, media: .unsupported(TelegramMediaUnsupported())))
        guard case .photo(_, nil)? = StoryPreviewMedia(peer: peer, storyId: 10, media: story().storyItem.media) else { return XCTFail("An image without dimensions must retain its preview") }
    }

    func testSubscriptionOrderRetainsSeenPeersAndKeepsTheAccountFirst() throws {
        let document = try storyStageDocument()
        func item(_ id: Int64, unseen: Bool = false, pending: Bool = false, marker: Int32 = 0) -> EngineStorySubscriptions.Item {
            .init(peer: author(id), hasUnseen: unseen, hasUnseenCloseFriends: false, hasLiveItems: false,
                  hasPending: pending, storyCount: 1, unseenCount: unseen ? 1 : 0, lastTimestamp: marker)
        }
        func updates(_ order: inout StorySubscriptionOrder, _ items: [EngineStorySubscriptions.Item], account: EngineStorySubscriptions.Item? = nil,
                     focus: EnginePeer.Id? = nil, single: Bool = false, hidden: Bool = false) -> [EngineStorySubscriptions.Item] {
            order.update(.init(accountItem: account, items: items, hasMoreToken: nil), focusedPeerId: focus, accountPeerId: ownerId,
                         singlePeer: single, isHidden: hidden).items
        }
        var order = StorySubscriptionOrder(document: document, fixedSubscriptionOrder: [author(3).id, author(2).id])
        let own = item(100, pending: true)
        XCTAssertEqual(updates(&order, [item(1), item(2, unseen: true), item(3)], account: own), [own, item(2, unseen: true)])
        XCTAssertEqual(updates(&order, [item(1), item(3, unseen: true), item(2)], account: item(100)), [item(100), item(2), item(3, unseen: true)])
        order = .init(document: document, fixedSubscriptionOrder: [author(3).id, author(3).id])
        XCTAssertEqual(updates(&order, [item(3), item(3, unseen: true, marker: 1), item(1)], focus: author(3).id), [item(3), item(3), item(1)])
        order = .init(document: document, fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1)], account: own, focus: ownerId, hidden: true), [])
        order = .init(document: document, fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1)], account: own, focus: ownerId), [own])
        XCTAssertEqual(updates(&order, [item(1)], account: item(100)), [item(100)])
        order = .init(document: document, fixedSubscriptionOrder: [])
        XCTAssertEqual(updates(&order, [item(1, unseen: true)], focus: ownerId, single: true), [item(1, unseen: true)])
        XCTAssertEqual(updates(&order, [item(2)], single: true), [item(2)])
    }

    func testStoredStoriesKeepTheChannelReferencePolicyAndResolvedPeers() throws {
        let owner = author(10)
        let channel = author(11)
        let missing = author(12)
        let media = story().storyItem.media
        let coordinates = MediaArea.Coordinates(x: 2, y: 4, width: 8, height: 16, rotation: 0, cornerRadius: nil)
        let area = MediaArea.channelMessage(coordinates: coordinates, messageId: .init(peerId: channel.id, namespace: 0, id: 21))
        let views = Stories.Item.Views(seenCount: 25, reactedCount: 4, forwardCount: 3, seenPeerIds: [channel.id, missing.id, owner.id], reactions: [], topReactors: [], paidUnlocksCount: 0, hasList: true)
        let privacy = Stories.Item.Privacy(base: .contacts, additionallyIncludePeers: [owner.id])
        func fixture(_ media: EngineMedia?, forward: Stories.Item.ForwardInfo? = nil) -> Stories.Item {
            .init(id: 7, timestamp: 2, expirationTimestamp: 5, media: media?._asMedia(), alternativeMediaList: [story(id: 2).storyItem.media._asMedia()],
                  mediaAreas: [area], text: "Caption", entities: [.init(range: 0 ..< 3, type: .Bold)], views: views, privacy: privacy,
                  isPinned: true, isExpired: false, isPublic: false, isCloseFriends: true, isContacts: true, isSelectedContacts: false,
                  isForwardingDisabled: true, isEdited: true, isMy: false, myReaction: .builtin("👍"), paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil,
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

        let forwarded = fixture(media, forward: .known(peerId: missing.id, storyId: 61, isModified: false))
        let missingId = EngineStoryId(peerId: missing.id, id: 61)
        let account = try OfflineAccount.open(at: root.path, server: server, ownId: Self.ownId) { $0.updatePeersInternal(Array(peers.values)) { $1 } }.account
        let dependencies = try first(loadStoryDependencies(engine: TelegramEngine(account: account), items: [forwarded]))
        XCTAssertEqual(Set(dependencies.peers.keys), Set(peers.keys))
        XCTAssertTrue(dependencies.cachedStories.keys.contains(missingId))
        XCTAssertNil(dependencies.cachedStories[missingId] ?? nil)
    }

    func testSearchFocusFollowsTheAuthorAcrossStepsAndReordering() {
        let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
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
        XCTAssertEqual(focus.update(rows, initialId: EngineStoryId(peerId: ownerId, id: 11)), 3)
    }

    func testStoryProgressUsesFocusedRowWhenDifferentAuthorsShareAnId() {
        let otherId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        func item(_ peer: EnginePeer.Id, _ id: Int32, _ timestamp: Int32) -> StoryListContext.State.Item {
            StoryListContext.State.Item(id: EngineStoryId(peerId: peer, id: id), storyItem: story(id: id, timestamp: timestamp).storyItem, peer: nil)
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
            StoryListContext.State.Item(id: EngineStoryId(peerId: peer.id, id: id), storyItem: story(id: id).storyItem, peer: includePeer ? peer : nil)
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

    func testStoryContentContextClaimMissingStoryKeysMarksKeysAsRequested() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(42))
        let keyA = StoryKey(peerId: peerId, id: 1)
        let keyB = StoryKey(peerId: peerId, id: 2)
        var requested = Set<StoryKey>()

        let first = StoryContentContextImpl.claimMissingStoryKeys([keyA, keyB], requested: &requested)
        XCTAssertEqual(first, Set([keyA, keyB]))
        XCTAssertEqual(requested, Set([keyA, keyB]))

        let second = StoryContentContextImpl.claimMissingStoryKeys([keyA, keyB], requested: &requested)
        XCTAssertTrue(second.isEmpty)
    }
}
