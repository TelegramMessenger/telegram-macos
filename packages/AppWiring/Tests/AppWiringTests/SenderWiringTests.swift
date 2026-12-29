import ChatCore
import ChatHistoryModel
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest

final class SenderWiringTests: WiringTestCase {
    func testEverythingIsSentAsTheChosenSender() throws {
        let context = try account(), group = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), sender = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))
        let chat = TelegramChannel(id: group, accessHash: .genericPublic(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let dice = TelegramMediaDice(emoji: "🎲", value: nil)
        func authors(sendingAs chosen: EnginePeer.Id?) -> [EnginePeer.Id?] {
            var authors: [EnginePeer.Id?] = []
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

    func testAMessageToAChatThatIsBeingDeletedStays() throws {
        let context = try account(), friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(13)), present = LoomAsk.presentProvider
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(.record(LoomRecord(["button": .string("ok")]))) }
        _ = context.account.postbox.transaction { $0.updatePeersInternal([wiringUser(context.peerId, "Me"), wiringUser(friend, "Ada")]) { $1 } }.start()
        var removed: Set<EnginePeer.Id> = [], ids: [EngineMessage.Id?] = [], kept: [Bool] = []
        let watching = PendingChatRemovals.get(context).hiddenPeerIds.start(next: { removed = $0 })
        defer { (LoomAsk.presentProvider, _) = (present, watching.dispose()) }
        func send(_ text: String, count: Int) {
            _ = (Sender.enqueue(input: .init(inputText: text), context: context, peerId: friend, replyId: nil, threadId: nil) |> deliverOnMainQueue).start(next: { ids += $0 })
            waitUntil("The message is queued") { ids.count == count }
        }
        send("before", count: 1)
        _ = removeChatInteractively(context: context, peerId: friend).start()
        waitUntil("The deletion waits") { removed == [friend] }
        send("after", count: 2)
        XCTAssertTrue(removed.isEmpty)
        _ = (context.account.postbox.transaction { transaction in ids.map { $0.flatMap(transaction.getMessage) != nil } } |> deliverOnMainQueue).start(next: { kept = $0 })
        waitUntil("Only the new message stays") { kept == [false, true] }
    }
}
