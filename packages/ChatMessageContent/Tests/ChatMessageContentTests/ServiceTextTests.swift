import ChatModeTypes
import Foundation
import LoomCore
import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatMessageContent

final class ServiceTextTests: XCTestCase {
    private let me = user(1, "Alex")
    private let ada = user(2, "Ada")
    private let echo = user(3, "Echo")
    private let telegram = TelegramUser(id: servicePeerId, firstName: "Telegram")
    private let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Rowers", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    private let channel = TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5)), accessHash: nil, title: "News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    private let missing = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6))

    override func setUpWithError() throws {
        try super.setUpWithError()
        try applyEnglishStrings()
    }

    func testJoiningByALinkNamesTheOneWhoJoined() {
        for inviter in [ada.id, me.id] {
            check(.joinedByLink(inviter: inviter), by: ada, in: group, "Ada joined the group via invite link", "memberNotice", ["kind": .string("joinedByLink")])
        }
        check(.joinedByLink(inviter: ada.id), by: me, in: group, "You joined the group via invite link", "memberNotice", ["kind": .string("joinedByLink")])
    }

    func testACommunityWithoutANameIsNotARemoval() {
        check(.communityChanged(communityId: missing), by: ada, in: group, "", "communityChanged", ["linked": .bool(true), "title": .null])
        check(.communityChanged(communityId: nil), by: ada, in: group, "Removed from a community", "communityChanged", ["linked": .bool(false)])
    }

    func testAnUpgradedGroupSaysSo() {
        let text = "This group was upgraded to a supergroup"
        check(.groupMigratedToChannel(channelId: channel.id), by: ada, in: group, text, "migrated")
        check(.channelMigratedFromGroup(title: "Rowers", groupId: group.id), by: ada, in: group, text, "migrated")
    }

    func testAutoDeleteNamesThePlaceAndNotItsAuthor() {
        func timer(_ seconds: Int32, by author: EngineRawPeer?, in chat: EngineRawPeer, all: Bool = false, _ text: String, line: UInt = #line) {
            check(.messageAutoremoveTimeoutUpdated(period: seconds, autoSettingSource: all ? author?.id : nil), by: author, in: chat, text, "timer", [
                "seconds": .int(Int(seconds)), "hasAuthor": .bool(author != nil), "global": .bool(all),
                "group": .bool(chat.id == group.id), "channel": .bool(chat.id == channel.id)
            ], line: line)
        }
        timer(86400, by: channel, in: channel, "Messages in this channel will be automatically deleted after 1 day")
        timer(0, by: channel, in: channel, "Messages in this channel will no longer be automatically deleted")
        timer(86400, by: ada, in: group, "A group admin set messages to auto-delete after 1 day")
        timer(0, by: ada, in: group, "A group admin disabled the auto-delete timer")
        timer(604800, by: me, in: group, "You set messages to auto-delete after 1 week")
        timer(0, by: me, in: ada, "You disabled the auto-delete timer")
        timer(86400, by: ada, in: ada, "Ada set messages to auto-delete after 1 day")
        timer(0, by: ada, in: ada, "Ada disabled the auto-delete timer")
        timer(86400, by: ada, in: ada, all: true, "Ada uses a self-destruct timer for all chats. All new messages in this chat will be automatically deleted after 1 day they are sent.")
        timer(86400, by: me, in: ada, all: true, "You set a self-destruct timer for all chats. All new messages in this chat will be automatically deleted 1 day after they're sent.")
        timer(86400, by: nil, in: ada, "")
    }

    func testAWallpaperForBothSidesNamesTheOtherSide() {
        for (forBoth, text) in [(true, "You set a new wallpaper for Ada and you"), (false, "You set a new wallpaper for this chat")] {
            check(.setChatWallpaper(wallpaper: .color(0), forBoth: forBoth), by: me, in: ada, text, "wallpaper", ["forBoth": .bool(forBoth), "same": .bool(false)])
        }
        check(.setChatWallpaper(wallpaper: .color(0), forBoth: true), by: ada, in: ada, "Ada set a new wallpaper for this chat", "wallpaper", ["forBoth": .bool(true), "same": .bool(false)])
    }

    func testAThemeFromAGiftNamesTheGift() {
        let picture = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 10, attributes: [], alternativeRepresentations: [])
        for attributes in [[], [.model(name: "Calendar", file: picture, rarity: .permille(5), crafted: false)]] as [[StarGift.UniqueGift.Attribute]] {
            let gift = StarGift.UniqueGift(id: 1, giftId: 1, title: "Desk Calendar", number: 12, slug: "DeskCalendar-12", owner: .name("Ada"), attributes: attributes, availability: .init(issued: 1, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
            for (author, text) in [(ada, "Ada set Desk Calendar #12 as a new theme for this chat."), (me, "You set Desk Calendar #12 as a new theme for this chat.")] {
                check(.setChatTheme(chatTheme: .gift(.unique(gift), [])), by: author, in: ada, text, "giftTheme", ["title": .string(gift.title), "number": .int(12), "incoming": .bool(author === ada)])
            }
        }
    }

    func testAPersonWhoIsNotLoadedLeavesNoHoleInTheSentence() {
        check(.requestedPeer(buttonId: 0, peerIds: [missing]), by: me, in: echo, "", "requestedPeer", ["bot": .string("Echo"), "names": .list([.null])])
        check(.requestedPeer(buttonId: 0, peerIds: [ada.id]), by: me, in: echo, "You shared Ada with Echo.", "requestedPeer", ["bot": .string("Echo"), "names": .list([.string("Ada")])])
    }

    func testAGiveawayOfStarsDoesNotPromisePremium() {
        for (stars, text) in [(nil, "Telegram Premium subscriptions"), (1, "1 Telegram Star"), (500, "500 Telegram Stars")] as [(Int64?, String)] {
            check(.giveawayLaunched(stars: stars), by: channel, in: channel, "News just started a giveaway of \(text) for its followers.", "giveawayStarted", ["stars": stars.map { .int(Int($0)) } ?? .null])
        }
    }

    func testAGiftFromTheServiceAccountHasAnUnknownSender() {
        let text = "Unknown user sent you a gift for $4.99", facts: [String: Value] = ["kind": .string("stars"), "stars": .int(250), "amount": .string("$4.99"), "servicePeer": .bool(true)]
        check(.giftStars(currency: "USD", amount: 499, count: 250, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil), by: telegram, in: telegram, text, "currencyGift", facts)
        check(.giftTon(currency: "USD", amount: 499, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil), by: telegram, in: telegram, text, "currencyGift", facts)
    }

    func testGramsBoughtFromAProviderAreNotAPresent() {
        for (provider, text) in [("Example", "You bought 5 Grams via Example"), (nil, "Someone sent you 5 Grams")] as [(String?, String)] {
            let action = TelegramMediaActionType.gramTransfer(amount: 5_000_000_000, peerAddress: "", transactionId: "", comment: nil, commentEncrypted: false, onrampProviderName: provider)
            check(action, by: telegram, in: telegram, reply: true, text, "gramTransfer", ["amount": .string("5 Grams"), "incoming": .bool(true), "unknown": .bool(true), "provider": provider.map(Value.string) ?? .null])
        }
    }

    private func check(_ action: TelegramMediaActionType, by author: EngineRawPeer?, in chat: EngineRawPeer, reply: Bool = false, _ text: String, _ handler: String, _ facts: [String: Value] = [:], line: UInt = #line) {
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        for peer in [me, ada, echo, telegram, group, channel] as [EngineRawPeer] { peers[peer.id] = peer }
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: author?.id == me.id ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        XCTAssertEqual(chatListPreviewText(accountPeerId: me.id, for: message, isReplied: reply).text, text, "in the list", line: line)

        let byAccount = author?.id == me.id
        let common: [String: Value] = ["author": .string(byAccount ? "You" : author?.debugDisplayTitle ?? ""), "byAccount": .bool(byAccount), "peer": .string(chat.debugDisplayTitle)]
        let output = ChatServicePresentation.resolve(handler, common.merging(facts) { $1 })
        var chatText = ChatServicePresentation.plain(output)
        if case let .record(record)? = output { chatText = ChatServicePresentation.plain(record["text"]) }
        XCTAssertEqual((chatText ?? "").replacingOccurrences(of: "\n", with: " "), text, "in the chat", line: line)
    }
}

private func user(_ id: Int64, _ name: String) -> TelegramUser {
    TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), firstName: name)
}

private extension TelegramUser {
    convenience init(id: EnginePeer.Id, firstName: String) {
        self.init(id: id, accessHash: nil, firstName: firstName, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
