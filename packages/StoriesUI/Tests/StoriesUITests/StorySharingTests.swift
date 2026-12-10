import XCTest
import Cocoa
import Postbox
import TelegramCore
import TGUIKit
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

    private func story(isPublic: Bool = true, protected: Bool = false, username: String? = "storyowner", isMy: Bool = false, views: EngineStoryItem.Views? = nil) -> StoryContentItem {
        let peer = TelegramUser(id: ownerId, accessHash: nil, firstName: "Owner", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let item = EngineStoryItem(id: 1, timestamp: 0, expirationTimestamp: 3600, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: views, privacy: nil, isPinned: false, isExpired: false, isPublic: isPublic, isPending: false, isCloseFriends: !isPublic, isContacts: false, isSelectedContacts: false, isForwardingDisabled: protected, isEdited: false, isMy: isMy, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
        return StoryContentItem(position: nil, dayCounters: nil, peer: .user(peer), storyItem: item, entityFiles: [:], itemPeer: nil)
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

    func testChannelForwardAndRepostControlsStartHidden() {
        let model = StoryInputChannelModel()
        XCTAssertFalse(model.sharable)
        XCTAssertNil(model.forwardCount)
        XCTAssertFalse(model.hasReaction)
    }

    func testProtectedChannelStoryPublishesItsRawCountsWithSharingDisabled() {
        let views = EngineStoryItem.Views(seenCount: 8, reactedCount: 2, forwardCount: 3, seenPeers: [], reactions: [], hasList: false)
        let model = StoryInputChannelModel.make(story: story(protected: true, views: views))
        XCTAssertFalse(model.sharable)
        XCTAssertEqual(model.forwardCount, 3)
        XCTAssertEqual(model.reactedCount, 2)
    }

    func testPublicUnprotectedChannelStoryShowsBothActions() {
        XCTAssertTrue(StoryInputChannelModel.make(story: story()).sharable)
    }

    func testPrivateChannelStoryDoesNotOfferForwarding() {
        XCTAssertFalse(StoryInputChannelModel.make(story: story(isPublic: false)).sharable)
    }

    func testReusedChannelFooterUpdatesProtectionInBothDirections() {
        var model = StoryInputChannelModel()
        for protected in [false, true, false, true] {
            model = StoryInputChannelModel.make(story: story(protected: protected), previous: model)
            XCTAssertEqual(model.sharable, !protected)
        }
    }

    func testFooterModelDoesNotNeedInstalledArguments() {
        var model = StoryInputChannelModel.make(story: story())
        XCTAssertTrue(model.sharable)
        model = StoryInputChannelModel.make(story: story(protected: true), previous: model)
        XCTAssertFalse(model.sharable)
    }
}
