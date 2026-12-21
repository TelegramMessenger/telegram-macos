import AppKit
import InlineStickerLayer
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testReadMenuStackUpdatesInsideItsReservedSlot() throws {
        let stack = MessageMenuAvatars()
        let row = try XCTUnwrap(stack.row(width: 52, photos: nil, placeholder: .gray, count: 3))
        XCTAssertEqual(row.view.frame.size, NSMakeSize(52, 18))
        XCTAssertEqual(row.hitPolicy, .none)
        let view = try XCTUnwrap(row.view as? LoomView)
        view.updateNow()
        XCTAssertNotNil(view.element(id: "avatar2"))
        let photo = try makeChatTestImage(NSMakeSize(18, 18), gray: 0.4)
        XCTAssertTrue(stack.row(width: 52, photos: [photo, photo], placeholder: .gray, count: 3) === row)
        XCTAssertNil(view.element(id: "avatar2"))
        XCTAssertNotNil(view.element(id: "avatar1"))
        XCTAssertNotNil(view.element(id: "avatar0"))
        let single = try XCTUnwrap(stack.row(width: 18, photos: nil, placeholder: .gray, count: 1))
        XCTAssertEqual(single.view.frame.size, NSMakeSize(18, 18))
        XCTAssertNil(stack.row(width: 0, photos: [], placeholder: .gray, count: 0))
    }

    func testPeerMenuHostsItsNameMarkAsALoomLayer() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let verifiedID = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(116059))
        let verified = makeChatTestUser(id: verifiedID, firstName: "Verified", flags: [.isVerified])
        let item = ReactionPeerMenu(title: "Verified", handler: {}, peer: verified, context: context, reaction: nil)
        let mark = try XCTUnwrap(item.rowFields["nameMark"] as? [String: Any])
        let artwork = try XCTUnwrap(mark["layer"] as? LoomMenuLayerAccessory)
        XCTAssertNil(mark["view"])
        XCTAssertEqual(mark["label"] as? String, PremiumStatusControl.accessibilityLabel(verified, left: false))
        XCTAssertTrue((item.rowFields["nameMark"] as? [String: Any])?["layer"] as? LoomMenuLayerAccessory === artwork)

        let currentPeer = makeChatTestUser(id: context.peerId, firstName: "Current Peer", flags: [.isVerified])
        let ownItem = ReactionPeerMenu(title: "Current Peer", handler: {}, peer: currentPeer, context: context, reaction: nil)
        XCTAssertNil(ownItem.rowFields["nameMark"])
    }

    func testReactedSubmenuShowsOwnProfilePhoto() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let avatarSize = NSSize(width: 18, height: 18)
        let dimensions = NSSize(width: avatarSize.width * System.backingScale, height: avatarSize.height * System.backingScale)
        let photo = try XCTUnwrap(LoomRaster.image(in: dimensions.bounds, scale: 1, flipped: true, space: deviceColorSpace, draw: { [size = dimensions] drawing in
            drawing.clear(CGRect(origin: .zero, size: size))
            drawing.setFillColor(NSColor.systemGreen.cgColor)
            drawing.fillEllipse(in: CGRect(origin: .zero, size: size))
        }))
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160),
                                                               resource: LocalFileMediaResource(fileId: 116057),
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        let me = user(context.peerId, name: "Den S.").withUpdatedPhoto([representation])
        _ = cachePeerPhoto(image: photo, peerId: me.id, representation: representation, peerNameColor: nil,
                           size: dimensions, scale: 1, isForum: false, isMonoforum: false).start()

        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(116058)), name: "Sender")
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(116057))
        let group = makeChatTestGroup(id: groupId, title: "Group", participantCount: 2)
        let reaction: MessageReaction.Reaction = .builtin("👍")
        let timestamp = context.timestamp
        let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: reaction, count: 2, chosenOrder: 0)], recentPeers: [
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: true, peerId: me.id, timestamp: timestamp),
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: false, peerId: author.id, timestamp: timestamp)
        ], topPeers: [])
        let message = makeChatTestMessage(
            stableId: 1, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: timestamp,
            flags: [.Incoming], author: author, text: "Group message", attributes: [reactions],
            peers: SimpleDictionary([groupId: group, me.id: me, author.id: author])
        )
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        XCTAssertTrue(MessageReadMenuItem.canViewReadStats(message: message, chatInteraction: interaction, appConfig: context.appConfiguration))

        let item = MessageReadMenuItem(context: context, chatInteraction: interaction, message: message, availableReactions: nil)
        _ = item.rowFields
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in item.documentSubmenu?.items.count == 2 }, object: nil)
        wait(for: [loaded], timeout: 5)

        XCTAssertEqual(item.title, "2 Reacted")
        let row = try XCTUnwrap(item.documentSubmenu?.items.first { $0.title == "Den S." } as? ReactionPeerMenu)
        let expected = try XCTUnwrap(NSImage(cgImage: photo, size: avatarSize).tiffRepresentation)
        XCTAssertEqual(try XCTUnwrap(row.image?.tiffRepresentation), expected, "The signed-in reactor should display their profile photo")
    }
}
