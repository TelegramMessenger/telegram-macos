import AppKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testReactedSubmenuShowsOwnProfilePhoto() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let avatarSize = NSSize(width: 18, height: 18)
        let dimensions = NSSize(width: avatarSize.width * System.backingScale, height: avatarSize.height * System.backingScale)
        let photo = try XCTUnwrap(generateImage(dimensions, scale: 1, rotatedContext: { size, drawing in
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
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .member,
                                  membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let reaction: MessageReaction.Reaction = .builtin("👍")
        let timestamp = context.timestamp
        let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: reaction, count: 2, chosenOrder: 0)], recentPeers: [
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: true, peerId: me.id, timestamp: timestamp),
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: false, peerId: author.id, timestamp: timestamp)
        ], topPeers: [])
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: author, text: "Group message", attributes: [reactions], media: [],
                              peers: SimpleDictionary([groupId: group, me.id: me, author.id: author]), associatedMessages: .init(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        XCTAssertTrue(MessageReadMenuItem.canViewReadStats(message: message, chatInteraction: interaction, appConfig: context.appConfiguration))

        let item = MessageReadMenuItem(context: context, chatInteraction: interaction, message: message, availableReactions: nil)
        _ = item.rowFields
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in item.submenu?.items.count == 2 }, object: nil)
        wait(for: [loaded], timeout: 5)

        XCTAssertEqual(item.title, "2 Reacted")
        let row = try XCTUnwrap(item.submenu?.items.first { $0.title == "Den S." } as? ReactionPeerMenu)
        let expected = try XCTUnwrap(NSImage(cgImage: photo, size: avatarSize).tiffRepresentation)
        XCTAssertEqual(try XCTUnwrap(row.image?.tiffRepresentation), expected, "The signed-in reactor should display their profile photo")
    }
}
