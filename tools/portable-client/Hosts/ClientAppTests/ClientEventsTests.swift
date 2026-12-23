@testable import ClientApp
import Foundation
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ClientEventsTests: XCTestCase {
    private let own = SamplePeers.user(1, "Me"), ada = SamplePeers.user(2, "Ada"), bob = SamplePeers.user(3, "Bob"), bot = SamplePeers.user(4, "Helper", isBot: true)
    private let group = SamplePeers.group(9, members: 2), channel = SamplePeers.channel(8)
    private let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                         mimeType: "", size: nil, attributes: [], alternativeRepresentations: [])

    private var gift: StarGift {
        .generic(.init(id: 1, title: nil, file: file, price: 50, convertStars: 40, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil,
                       auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil))
    }

    private var unique: StarGift {
        .unique(.init(id: 1, giftId: 1, title: "Swan", number: 7, slug: "swan-7", owner: nil, attributes: [], availability: .init(issued: 1, total: 10), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                      valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
    }

    private func check(_ cases: [(TelegramMediaActionType, String)], in peer: Peer, by author: Peer, replying: Media? = nil, _ line: UInt = #line) throws {
        let labels = try SamplePeers.labels()
        for (action, expected) in cases {
            let message = SamplePeers.service(action, in: peer, by: author, with: [own, ada, bob, bot], replying: replying)
            XCTAssertEqual(labels.service(message), expected, "\(action)", line: line)
        }
    }

    func testALineAboutAMessageLeadsToIt() throws {
        let labels = try SamplePeers.labels(), message = ClientLink.message(MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: 2)), person = ClientLink.person + String(ada.id.toInt64())
        let bread = TelegramMediaTodo.Item(text: "Ada's bread", entities: [], id: 1), list = TelegramMediaTodo(flags: [], text: "Ada's list", textEntities: [], items: [bread])
        let option = TelegramMediaPollOption(text: "Ada", entities: [], opaqueIdentifier: Data(), date: nil, addedBy: nil)
        func check(_ action: TelegramMediaActionType, by author: Peer, _ replying: Media?, _ expected: [[String]], line: UInt = #line) {
            let event = labels.event(SamplePeers.service(action, in: group, by: author, replying: replying))
            XCTAssertEqual(event?.links.map { [String(event?.text[$0.words] ?? ""), $0.target] }, expected, event?.text ?? "", line: line)
        }
        check(.pinnedMessageUpdated, by: ada, list, [["☑️ Ada's list", message], ["Ada", person]])
        check(.todoCompletions(completed: [1], incompleted: []), by: ada, list, [["'Ada's bread'", message], ["Ada", person]])
        check(.todoAppendTasks([bread]), by: own, list, [["'Ada's bread'", message]])
        check(.pollOptionAppended(option), by: ada, file, [["'Ada'", message], ["Ada", person]])
        check(.pinnedMessageUpdated, by: ada, nil, [["Ada", person]])
        check(.titleUpdated(title: "Ada"), by: ada, list, [])
        let long = TelegramMediaTodo(flags: [], text: String(repeating: "word ", count: 9), textEntities: [], items: [])
        XCTAssertEqual(labels.event(SamplePeers.service(.pinnedMessageUpdated, in: group, by: ada, replying: long))?.text, "Ada pinned \"☑️ word word word word word ...\"")
    }

    func testALinkToAMessageIsReadBack() {
        let id = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 77)
        XCTAssertEqual(ClientLink.message(ClientLink.message(id)), id)
        for link in ["message:1:0", "message:1:0:x", "message:1:0:2:3", "https://example.org/1:0:2"] { XCTAssertNil(ClientLink.message(link)) }
    }

    func testChangesOfAChat() throws {
        let wallpaper = TelegramWallpaper.color(0xffffff)
        try check([
            (.setChatTheme(chatTheme: .emoticon("🎄")), "Ada changed the chat theme to 🎄"),
            (.setChatTheme(chatTheme: .emoticon("")), "Ada disabled the chat theme"),
            (.setChatTheme(chatTheme: .gift(unique, [])), "Ada set Swan #7 as a new theme for this chat."),
            (.setChatWallpaper(wallpaper: wallpaper, forBoth: false), "Ada set a new wallpaper for this chat"),
            (.setSameChatWallpaper(wallpaper: wallpaper), "Ada set the same wallpaper for this chat"),
            (.suggestedProfilePhoto(image: nil), "Ada suggests this photo for your Telegram profile"),
            (.suggestedBirthday(TelegramBirthday(day: 1, month: 2, year: nil)), "Ada suggested you add your birthday"),
            (.geoProximityReached(from: bob.id, to: own.id, distance: 120), "Bob is now within \(Platform.current.distanceString(meters: 120)) from you"),
            (.copyProtectionToggle(previousValue: false, newValue: true), "Ada disabled sharing in this chat"),
            (.copyProtectionRequest(hasExpired: true, previousValue: false, newValue: true), "Sharing request has expired"),
            (.phoneNumberRequest, "phone number request"),
            (.conferenceCall(.init(callId: 1, duration: nil, flags: [], otherParticipants: [])), "Incoming Group Call"),
            (.historyCleared, ""),
            (.unknown, "Message is not supported"),
        ], in: ada, by: ada)
        try check([
            (.setChatTheme(chatTheme: .emoticon("🎄")), "You changed the chat theme to 🎄"),
            (.setChatWallpaper(wallpaper: wallpaper, forBoth: true), "You set a new wallpaper for Ada and you"),
            (.suggestedBirthday(TelegramBirthday(day: 1, month: 2, year: nil)), "You suggested Ada to add a birthday"),
        ], in: ada, by: own)
    }

    func testMembersAndBots() throws {
        try check([
            (.joinedByRequest, "Ada was accepted to the group"),
            (.communityChanged(communityId: nil), "Removed from a community"),
            (.joinedViaCommunity(communityId: channel.id), "Ada joined the group via community"),
            (.groupCreatorChange(.init(kind: .applied, targetPeerId: bob.id)), "Ada has transferred ownership of the group to Bob."),
            (.boostsApplied(boosts: 1), "Ada boosted the group"),
            (.boostsApplied(boosts: 3), "Ada boosted the group 3 times"),
            (.managedBotCreated(botId: bot.id), "Ada created Helper"),
        ], in: group, by: ada)
        try check([(.joinedChannel, "You joined the channel")], in: channel, by: channel)
        try check([
            (.botAppAccessGranted(appName: "Shop", type: nil), "You allowed this bot to message you when you opened Shop."),
            (.attachMenuBotAllowed, "You allowed this bot to message you when you added it to your attachment menu."),
            (.webViewData("Send"), "Data from the \"Send\" button was transferred to the bot."),
            (.requestedPeer(buttonId: 1, peerIds: [ada.id, bob.id]), "You shared Ada, Bob with Helper."),
            (.botSentSecureValues(types: [.phone, .email]), "Helper received the following documents: Phone Number, Email Address"),
        ], in: bot, by: own)
        let game = TelegramMediaGame(gameId: 1, accessHash: 1, name: "Lumberjack", title: "", description: "", image: nil, file: nil)
        try check([(.gameScore(gameId: 1, score: 42), "Ada scored 42 in Lumberjack")], in: group, by: ada, replying: game)
    }

    func testTopicsListsAndPolls() throws {
        let option = TelegramMediaPollOption(text: "Blue", entities: [], opaqueIdentifier: Data(), date: nil, addedBy: nil)
        try check([
            (.topicEdited(components: [.title("Colors")]), "Ada changed the topic name to \"Colors\""),
            (.topicEdited(components: [.iconFileId(nil)]), "Ada removed the icon"),
            (.topicEdited(components: [.isClosed(true)]), "Ada closed the topic"),
            (.pollOptionAppended(option), "Ada added a new option: 'Blue'"),
        ], in: group, by: ada)
        let items = [TelegramMediaTodo.Item(text: "Milk", entities: [], id: 1), TelegramMediaTodo.Item(text: "Bread", entities: [], id: 2)]
        try check([
            (.todoCompletions(completed: [2], incompleted: []), "Ada marked 'Bread' as done."),
            (.todoAppendTasks([items[0]]), "Ada added a new task 'Milk' to 'Shopping'."),
        ], in: group, by: ada, replying: TelegramMediaTodo(flags: [], text: "Shopping", textEntities: [], items: items))
        let icon = SamplePeers.service(.topicEdited(components: [.iconFileId(77)]), in: group, by: ada), event = try XCTUnwrap(SamplePeers.labels().event(icon))
        XCTAssertEqual(event.text, "Ada changed topic icon to \u{fffc}")
        XCTAssertEqual(event.icon, 77)
        XCTAssertEqual(event.line, "Ada changed topic icon to")
        XCTAssertEqual(try SamplePeers.labels().line(icon, group: true)["text"], [["text": "Ada changed topic icon to "], ["text": "🤡", "emoji": "77"], ["text": ""]])
    }

    func testPaymentsAndGifts() throws {
        let stars = CurrencyAmount(amount: StarsAmount(value: 1500, nanos: 0), currency: .stars), grams = CurrencyAmount(amount: StarsAmount(value: 2_000_000_000, nanos: 0), currency: .ton)
        func given(separate: Bool = false, upgrade: Int64? = nil) -> TelegramMediaActionType {
            .starGift(gift: gift, convertStars: 40, text: nil, entities: nil, nameHidden: false, savedToProfile: false, converted: false, upgraded: false, canUpgrade: false, upgradeStars: upgrade, isRefunded: false, isPrepaidUpgrade: false, upgradeMessageId: nil,
                      peerId: nil, senderId: nil, savedId: nil, prepaidUpgradeHash: nil, giftMessageId: nil, upgradeSeparate: separate, isAuctionAcquired: false, toPeerId: nil, number: nil)
        }
        func collectible(upgraded: Bool = false, transferred: Bool = false, resale: CurrencyAmount? = nil, assigned: Bool = false, fromOffer: Bool = false) -> TelegramMediaActionType {
            .starGiftUnique(gift: unique, isUpgrade: upgraded, isTransferred: transferred, savedToProfile: false, canExportDate: nil, transferStars: nil, isRefunded: false, isPrepaidUpgrade: false, peerId: nil, senderId: nil, savedId: nil, resaleAmount: resale,
                            canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: assigned, fromOffer: fromOffer, canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: false)
        }
        try check([
            (.giftPremium(currency: "USD", amount: 1199, days: 90, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil), "Ada sent you a gift for $11.99"),
            (.giftPremium(currency: "XTR", amount: 1000, days: 90, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil), "Ada sent you a gift for 1000 Stars"),
            (.giftStars(currency: "JPY", amount: 500, count: 250, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil), "Ada sent you a gift for ¥500"),
            (.giftCode(slug: "", fromGiveaway: false, isUnclaimed: false, boostPeerId: nil, months: 3, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil), "You received a gift"),
            (given(), "Ada sent you a gift for 50 Stars"),
            (given(upgrade: 25), "Ada sent you a gift for 75 Stars"),
            (given(separate: true, upgrade: 25), "Ada sent you a gift for 50 Stars"),
            (collectible(), "Gift Swan #7"),
            (collectible(upgraded: true), "Ada turned the gift from you into a unique collectible"),
            (collectible(transferred: true), "Ada transferred a unique collectible to you"),
            (collectible(resale: stars), "Ada bought Swan #7 for 1,500 Stars and gifted it to you"),
            (.starGiftPurchaseOffer(gift: unique, amount: grams, expireDate: 0, isAccepted: false, isDeclined: false), "Ada offered you 2 TON for your gift Swan #7."),
            (.starGiftPurchaseOfferDeclined(gift: unique, amount: stars, hasExpired: true), "Ada didn't respond to your offer for Swan #7 - your 1,500 Stars have been refunded."),
            (.gramTransfer(amount: 1_000_000_000, peerAddress: "", transactionId: "", comment: nil, commentEncrypted: false), "Ada sent you 1 Gram"),
            (.walletTonConnectRequest(flags: 4, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: "Market"), "Wallet request from Market accepted"),
            (.paidMessagesPriceEdited(stars: 10, broadcastMessagesAllowed: false), "Ada changed price to 10 Stars per message"),
            (.noPaidMessagesTokenUsed, "Ada used your link to message you for free"),
        ], in: ada, by: ada)
        try check([
            (given(), "You sent a gift for 50 Stars"),
            (.paymentSent(currency: "USD", totalAmount: 500, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: false), "You have successfully transferred $5.00 to Ada"),
        ], in: ada, by: own)
        try check([(collectible(resale: grams, assigned: true, fromOffer: true), "You bought this gift for 2 Grams")], in: own, by: own)
        try check([(.paymentRefunded(peerId: bot.id, currency: "XTR", totalAmount: 1500, payload: nil, transactionId: ""), "Helper refunded 1,500 Stars")], in: bot, by: bot)
        try check([
            (.giveawayLaunched(stars: nil), "Channel just started a giveaway of Telegram Premium subscriptions for its followers."),
            (.giveawayResults(winners: 2, unclaimed: 0, stars: false), "2 winners of the giveaway were randomly selected by Telegram and received their gift links in private messages."),
            (.suggestedPostApprovalStatus(status: .approved(timestamp: nil, amount: nil)), "🤝 Post approved."),
            (.suggestedPostSuccess(amount: stars), "Channel received 1,500 Stars for publishing this post"),
            (.suggestedPostRefund(.init(isUserInitiated: false)), "Suggested post was refunded because the message was deleted"),
        ], in: channel, by: channel)
    }

    func testPricesFollowTheLanguage() throws {
        let labels = try SamplePeers.labels("de_DE")
        XCTAssertEqual(labels.money(1199, "USD"), "11,99\u{a0}$")
        XCTAssertEqual(labels.money(500, "JPY"), "500\u{a0}¥")
        for (currency, amount) in [("ALL", "1.000,00"), ("HUF", "1.000,00"), ("IQD", "100,000"), ("KHR", "100.000")] {
            XCTAssertEqual(labels.money(100_000, currency).filter { $0.isNumber || $0 == "." || $0 == "," }, amount, currency)
        }
    }

    func testClearedHistoryLeavesNoRowAndNamesKeepTheirStars() throws {
        let labels = try SamplePeers.labels(), text = TelegramMediaActionType.customText(text: "a **b**", entities: [], additionalAttributes: nil)
        XCTAssertEqual(labels.event(SamplePeers.service(.historyCleared, in: ada, by: ada))?.text, "")
        XCTAssertEqual(labels.service(SamplePeers.service(text, in: ada, by: ada)), "a **b**")
    }
}
