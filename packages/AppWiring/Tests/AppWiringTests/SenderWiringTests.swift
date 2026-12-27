import ChatHistoryModel
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class SenderWiringTests: WiringTestCase {
    func testEverythingIsSentAsTheChosenSender() throws {
        let context = try account(), group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), sender = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))
        let chat = TelegramChannel(id: group, accessHash: .genericPublic(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let dice = TelegramMediaDice(emoji: "🎲", value: nil)
        func authors(sendingAs chosen: PeerId?) -> [PeerId?] {
            var authors: [PeerId?] = []
            _ = context.account.postbox.transaction { transaction in
                transaction.updatePeersInternal([chat, wiringUser(context.peerId, "Me"), wiringUser(sender, "Channel")]) { $1 }
                transaction.updatePeerCachedData(peerIds: [group]) { _, _ in CachedChannelData().withUpdatedSendAsPeerId(chosen) }
            }.start()
            let signals = [Sender.enqueue(media: [dice], caption: .init(), context: context, peerId: group, replyId: nil, threadId: nil), Sender.shareContact(context: context, peerId: group, media: dice, replyId: nil, threadId: nil), Sender.enqueue(input: .init(inputText: "text"), context: context, peerId: group, replyId: nil, threadId: nil)]
            let queued = combineLatest(signals) |> mapToSignal { ids in
                context.account.postbox.transaction { transaction in ids.map { $0[0].flatMap(transaction.getMessage)?.author?.id } }
            }
            _ = (queued |> deliverOnMainQueue).start(next: { authors = $0 })
            waitUntil("The messages are queued") { authors.count == 3 }
            return authors
        }
        XCTAssertEqual(authors(sendingAs: sender), [sender, sender, sender])
        XCTAssertEqual(authors(sendingAs: nil), [context.peerId, context.peerId, context.peerId])
    }
}
