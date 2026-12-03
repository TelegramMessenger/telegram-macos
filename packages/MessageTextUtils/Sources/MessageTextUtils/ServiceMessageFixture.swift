#if DEBUG
import Cocoa
import Postbox
import TelegramCore
import TelegramUtils

public enum ServiceMessageFixture {
    private static func peerId(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
        return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
    }

    private static func user(_ id: PeerId, _ firstName: String, _ lastName: String? = nil) -> TelegramUser {
        return TelegramUser(id: id, accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func channel(_ id: Int64, _ title: String, info: TelegramChannelInfo, flags: TelegramChannelFlags = [], linkedMonoforumId: PeerId? = nil) -> TelegramChannel {
        return TelegramChannel(id: peerId(Namespaces.Peer.CloudChannel, id), accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: linkedMonoforumId)
    }

    private static let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 77), partialReference: nil, resource: LocalFileMediaResource(fileId: 77), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])

    private static func genericGift(price: Int64, upgradeStars: Int64? = nil) -> StarGift {
        return .generic(StarGift.Gift(id: 1, title: "Rose", file: file, price: price, convertStars: 10, availability: nil, soldOut: nil, flags: [], upgradeStars: upgradeStars, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil))
    }

    private static func uniqueGift(model: Bool) -> StarGift {
        let attributes: [StarGift.UniqueGift.Attribute] = model ? [.model(name: "Pepe", file: file, rarity: .rare, crafted: false)] : []
        return .unique(StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: attributes, availability: .init(issued: 10, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
    }

    private static func starGift(_ gift: StarGift, upgradeStars: Int64? = nil, isPrepaidUpgrade: Bool = false, peerId: PeerId? = nil, senderId: PeerId? = nil, upgradeSeparate: Bool = false, auction: Bool = false) -> TelegramMediaActionType {
        return .starGift(gift: gift, convertStars: nil, text: nil, entities: nil, nameHidden: false, savedToProfile: false, converted: false, upgraded: false, canUpgrade: false, upgradeStars: upgradeStars, isRefunded: false, isPrepaidUpgrade: isPrepaidUpgrade, upgradeMessageId: nil, peerId: peerId, senderId: senderId, savedId: nil, prepaidUpgradeHash: nil, giftMessageId: nil, upgradeSeparate: upgradeSeparate, isAuctionAcquired: auction, toPeerId: nil, number: nil)
    }

    private static func uniqueGiftAction(isUpgrade: Bool = false, isTransferred: Bool = false, isPrepaidUpgrade: Bool = false, senderId: PeerId? = nil, isCrafted: Bool = false, text: String? = nil) -> TelegramMediaActionType {
        return .starGiftUnique(gift: uniqueGift(model: false), isUpgrade: isUpgrade, isTransferred: isTransferred, savedToProfile: false, canExportDate: nil, transferStars: nil, isRefunded: false, isPrepaidUpgrade: isPrepaidUpgrade, peerId: nil, senderId: senderId, savedId: nil, resaleAmount: nil, canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: isCrafted, text: text, entities: nil, nameHidden: false)
    }

    private struct Variant {
        let name: String
        let action: TelegramMediaActionType?
        var media: Media? = nil
        var reply: Message? = nil
        var timestamp: Int32 = 1_700_000_000
    }

    public static func messages(accountPeerId: PeerId) -> [(String, Message)] {
        let me = user(accountPeerId, "Me", "Myself")
        let alice = user(peerId(Namespaces.Peer.CloudUser, 9_000_001), "Alice", "Liddell")
        let bob = user(peerId(Namespaces.Peer.CloudUser, 9_000_002), "Bob")
        let carol = user(peerId(Namespaces.Peer.CloudUser, 9_000_003), "Carol", "Ann")
        let bot = user(peerId(Namespaces.Peer.CloudUser, 9_000_004), "Helper Bot")
        let service = user(servicePeerId, "Telegram")
        let unknownId = peerId(Namespaces.Peer.CloudUser, 9_000_999)
        let group = TelegramGroup(id: peerId(Namespaces.Peer.CloudGroup, 9_100_001), title: "Book Club", photo: [], participantCount: 5, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let supergroup = channel(9_200_001, "Hiking Friends", info: .group(TelegramChannelGroupInfo(flags: [])))
        let broadcast = channel(9_200_002, "Daily News", info: .broadcast(TelegramChannelBroadcastInfo(flags: [])))
        let ownedBroadcast = channel(9_200_004, "Morning Post", info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasMonoforum])), flags: [.isCreator])
        let monoforum = channel(9_200_003, "Morning Post Direct", info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isMonoforum], linkedMonoforumId: ownedBroadcast.id)
        let community = TelegramCommunity(id: peerId(Namespaces.Peer.CloudChannel, 9_300_001), accessHash: nil, title: "Outdoor Network", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)

        var peers = SimpleDictionary<PeerId, Peer>()
        for peer in [me, alice, bob, carol, bot, service, group, supergroup, broadcast, ownedBroadcast, monoforum, community] as [Peer] {
            peers[peer.id] = peer
        }

        let contexts: [(String, Peer, Peer?, Bool)] = [
            ("dm.in", alice, alice, true),
            ("dm.out", alice, me, false),
            ("saved", me, me, false),
            ("group.in", group, bob, true),
            ("group.out", group, me, false),
            ("group.anonymous", group, nil, true),
            ("super.in", supergroup, bob, true),
            ("super.out", supergroup, me, false),
            ("channel", broadcast, broadcast, true),
            ("channel.me", broadcast, me, false),
            ("monoforum.in", monoforum, alice, true),
            ("bot.in", bot, bot, true),
            ("service.in", service, service, true)
        ]

        func referenced(_ peerId: PeerId, id: Int32, text: String, media: [Media]) -> Message {
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_699_999_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: alice, text: text, attributes: [], media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }

        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let videoImage = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 2), representations: [], videoRepresentations: [TelegramMediaImage.VideoRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 2), startTimestamp: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let game = TelegramMediaGame(gameId: 1, accessHash: 1, name: "Lumberjack", title: "Lumberjack", description: "Chop", image: nil, file: nil)
        let todoItems = [
            TelegramMediaTodo.Item(text: "Buy milk", entities: [], id: 1),
            TelegramMediaTodo.Item(text: "Call 🧑‍🚀 Mom", entities: [MessageTextEntity(range: 5 ..< 10, type: .Bold)], id: 2),
            TelegramMediaTodo.Item(text: "Plan trip", entities: [MessageTextEntity(range: 0 ..< 4, type: .Italic)], id: 3)
        ]
        let todo = TelegramMediaTodo(flags: [], text: "Groceries", textEntities: [], items: todoItems, completions: [])
        let pollOption = TelegramMediaPollOption(text: "Pizza", entities: [], opaqueIdentifier: Data([1]), media: nil, date: nil, addedBy: nil)
        let stars = CurrencyAmount(amount: StarsAmount(value: 500, nanos: 0), currency: .stars)
        let ton = CurrencyAmount(amount: StarsAmount(value: 3, nanos: 250_000_000), currency: .ton)

        func variants(chat: PeerId) -> [Variant] {
            let pinned = referenced(chat, id: 500, text: "Meet at the park entrance at noon tomorrow", media: [])
            let gameMessage = referenced(chat, id: 501, text: "", media: [game])
            let todoMessage = referenced(chat, id: 502, text: "", media: [todo])
            var result: [Variant] = [
                Variant(name: "unknown", action: .unknown),
                Variant(name: "groupCreated", action: .groupCreated(title: "Weekend Plans")),
                Variant(name: "phoneNumberRequest", action: .phoneNumberRequest),
                Variant(name: "channelMigratedFromGroup", action: .channelMigratedFromGroup(title: "Old", groupId: group.id)),
                Variant(name: "groupMigratedToChannel", action: .groupMigratedToChannel(channelId: supergroup.id)),
                Variant(name: "historyCleared", action: .historyCleared),
                Variant(name: "historyScreenshot", action: .historyScreenshot),
                Variant(name: "photoUpdated.image", action: .photoUpdated(image: image)),
                Variant(name: "photoUpdated.video", action: .photoUpdated(image: videoImage)),
                Variant(name: "photoUpdated.removed", action: .photoUpdated(image: nil)),
                Variant(name: "titleUpdated", action: .titleUpdated(title: "New Title")),
                Variant(name: "pinned.reply", action: .pinnedMessageUpdated, reply: pinned),
                Variant(name: "pinned.missing", action: .pinnedMessageUpdated),
                Variant(name: "joinedByLink.alice", action: .joinedByLink(inviter: alice.id)),
                Variant(name: "joinedByLink.bob", action: .joinedByLink(inviter: bob.id)),
                Variant(name: "historyCleared", action: .historyCleared),
                Variant(name: "gameScore.reply.1", action: .gameScore(gameId: 1, score: 1), reply: gameMessage),
                Variant(name: "gameScore.reply.42", action: .gameScore(gameId: 1, score: 42), reply: gameMessage),
                Variant(name: "gameScore.missing", action: .gameScore(gameId: 1, score: 7)),
                Variant(name: "paymentSent.usd", action: .paymentSent(currency: "USD", totalAmount: 1999, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: false)),
                Variant(name: "paymentSent.eur", action: .paymentSent(currency: "EUR", totalAmount: 500, invoiceSlug: nil, isRecurringInit: false, isRecurringUsed: false)),
                Variant(name: "customText", action: .customText(text: "Custom service text", entities: [], additionalAttributes: nil)),
                Variant(name: "botDomainAccessGranted", action: .botDomainAccessGranted(domain: "example.com")),
                Variant(name: "botAppAccessGranted.name", action: .botAppAccessGranted(appName: "Mini App", type: nil)),
                Variant(name: "botAppAccessGranted.nil", action: .botAppAccessGranted(appName: nil, type: .attachMenu)),
                Variant(name: "botSentSecureValues", action: .botSentSecureValues(types: [.personalDetails, .passport])),
                Variant(name: "peerJoined", action: .peerJoined),
                Variant(name: "geo.toMe", action: .geoProximityReached(from: alice.id, to: accountPeerId, distance: 50)),
                Variant(name: "geo.fromMe", action: .geoProximityReached(from: accountPeerId, to: alice.id, distance: 1500)),
                Variant(name: "geo.others", action: .geoProximityReached(from: alice.id, to: bob.id, distance: 12000)),
                Variant(name: "groupCall.started", action: .groupPhoneCall(callId: 1, accessHash: 1, scheduleDate: nil, duration: nil)),
                Variant(name: "groupCall.scheduled", action: .groupPhoneCall(callId: 1, accessHash: 1, scheduleDate: 1_700_100_000, duration: nil)),
                Variant(name: "groupCall.finished", action: .groupPhoneCall(callId: 1, accessHash: 1, scheduleDate: nil, duration: 3700)),
                Variant(name: "inviteToCall.two", action: .inviteToGroupPhoneCall(callId: 1, accessHash: 1, peerIds: [alice.id, bob.id])),
                Variant(name: "inviteToCall.me", action: .inviteToGroupPhoneCall(callId: 1, accessHash: 1, peerIds: [accountPeerId])),
                Variant(name: "inviteToCall.unknown", action: .inviteToGroupPhoneCall(callId: 1, accessHash: 1, peerIds: [unknownId, carol.id])),
                Variant(name: "theme.emoticon", action: .setChatTheme(chatTheme: .emoticon("🎄"))),
                Variant(name: "theme.disabled", action: .setChatTheme(chatTheme: .emoticon(""))),
                Variant(name: "theme.giftModel", action: .setChatTheme(chatTheme: .gift(uniqueGift(model: true), []))),
                Variant(name: "theme.giftPlain", action: .setChatTheme(chatTheme: .gift(uniqueGift(model: false), []))),
                Variant(name: "joinedByRequest", action: .joinedByRequest),
                Variant(name: "webViewData", action: .webViewData("Order #42")),
                Variant(name: "giftPremium.usd", action: .giftPremium(currency: "USD", amount: 1499, days: 90, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil)),
                Variant(name: "giftPremium.xtr", action: .giftPremium(currency: "XTR", amount: 500, days: 30, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil)),
                Variant(name: "topicCreated.plain", action: .topicCreated(title: "Release planning", iconColor: 0, iconFileId: nil)),
                Variant(name: "topicCreated.icon", action: .topicCreated(title: "Release planning", iconColor: 0, iconFileId: 5)),
                Variant(name: "topicEdited.title", action: .topicEdited(components: [.title("Renamed")])),
                Variant(name: "topicEdited.icon", action: .topicEdited(components: [.iconFileId(5)])),
                Variant(name: "topicEdited.iconRemoved", action: .topicEdited(components: [.iconFileId(nil)])),
                Variant(name: "topicEdited.closed", action: .topicEdited(components: [.isClosed(true)])),
                Variant(name: "topicEdited.reopened", action: .topicEdited(components: [.isClosed(false)])),
                Variant(name: "topicEdited.hidden", action: .topicEdited(components: [.isHidden(true)])),
                Variant(name: "topicEdited.unhidden", action: .topicEdited(components: [.isHidden(false)])),
                Variant(name: "topicEdited.mixed", action: .topicEdited(components: [.title("A very long topic title that certainly needs trimming"), .iconFileId(5)])),
                Variant(name: "topicEdited.empty", action: .topicEdited(components: [])),
                Variant(name: "suggestedProfilePhoto", action: .suggestedProfilePhoto(image: image)),
                Variant(name: "attachMenuBotAllowed", action: .attachMenuBotAllowed),
                Variant(name: "requestedPeer.one", action: .requestedPeer(buttonId: 1, peerIds: [alice.id])),
                Variant(name: "requestedPeer.many", action: .requestedPeer(buttonId: 1, peerIds: [alice.id, unknownId, carol.id])),
                Variant(name: "requestedPeer.unknown", action: .requestedPeer(buttonId: 1, peerIds: [unknownId])),
                Variant(name: "wallpaper", action: .setChatWallpaper(wallpaper: .color(0xff0000), forBoth: false)),
                Variant(name: "wallpaper.same", action: .setSameChatWallpaper(wallpaper: .color(0x00ff00))),
                Variant(name: "giftCode", action: .giftCode(slug: "abc", fromGiveaway: false, isUnclaimed: false, boostPeerId: nil, months: 3, currency: nil, amount: nil, cryptoCurrency: nil, cryptoAmount: nil, text: nil, entities: nil)),
                Variant(name: "giveawayLaunched", action: .giveawayLaunched(stars: nil)),
                Variant(name: "joinedChannel", action: .joinedChannel),
                Variant(name: "boosts.1", action: .boostsApplied(boosts: 1)),
                Variant(name: "boosts.4", action: .boostsApplied(boosts: 4)),
                Variant(name: "paymentRefunded", action: .paymentRefunded(peerId: alice.id, currency: "XTR", totalAmount: 250, payload: nil, transactionId: "t")),
                Variant(name: "giftStars", action: .giftStars(currency: "USD", amount: 999, count: 500, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil)),
                Variant(name: "prizeStars", action: .prizeStars(amount: 1000, isUnclaimed: false, boostPeerId: nil, transactionId: nil, giveawayMessageId: nil)),
                Variant(name: "starGift.plain", action: starGift(genericGift(price: 100))),
                Variant(name: "starGift.upgradeIncluded", action: starGift(genericGift(price: 100, upgradeStars: 25), upgradeStars: 25)),
                Variant(name: "starGift.upgradeSeparate", action: starGift(genericGift(price: 100, upgradeStars: 25), upgradeStars: 25, upgradeSeparate: true)),
                Variant(name: "starGift.prepaid", action: starGift(genericGift(price: 100), upgradeStars: 40, isPrepaidUpgrade: true)),
                Variant(name: "starGift.auction", action: starGift(genericGift(price: 300), auction: true)),
                Variant(name: "starGift.channel", action: starGift(genericGift(price: 100), peerId: broadcast.id, senderId: alice.id)),
                Variant(name: "uniqueGift.text", action: uniqueGiftAction(text: "A gift for you")),
                Variant(name: "uniqueGift.crafted", action: uniqueGiftAction(isCrafted: true)),
                Variant(name: "uniqueGift.transferred", action: uniqueGiftAction(isTransferred: true)),
                Variant(name: "uniqueGift.upgrade", action: uniqueGiftAction(isUpgrade: true)),
                Variant(name: "uniqueGift.upgradePrepaid", action: uniqueGiftAction(isUpgrade: true, isPrepaidUpgrade: true)),
                Variant(name: "uniqueGift.upgradeSender", action: uniqueGiftAction(isUpgrade: true, senderId: carol.id)),
                Variant(name: "uniqueGift.plain", action: uniqueGiftAction()),
                Variant(name: "paidMessagesRefunded", action: .paidMessagesRefunded(count: 3, stars: 30)),
                Variant(name: "paidMessagesPriceEdited", action: .paidMessagesPriceEdited(stars: 10, broadcastMessagesAllowed: false)),
                Variant(name: "conferenceCall", action: .conferenceCall(TelegramMediaActionType.ConferenceCall(callId: 1, duration: nil, flags: [], otherParticipants: []))),
                Variant(name: "todo.done.one", action: .todoCompletions(completed: [1], incompleted: []), reply: todoMessage),
                Variant(name: "todo.done.two", action: .todoCompletions(completed: [2, 3], incompleted: []), reply: todoMessage),
                Variant(name: "todo.undone", action: .todoCompletions(completed: [], incompleted: [2]), reply: todoMessage),
                Variant(name: "todo.none", action: .todoCompletions(completed: [], incompleted: []), reply: todoMessage),
                Variant(name: "todo.missing", action: .todoCompletions(completed: [1], incompleted: [])),
                Variant(name: "todoAppend.one", action: .todoAppendTasks([todoItems[1]]), reply: todoMessage),
                Variant(name: "todoAppend.two", action: .todoAppendTasks([todoItems[1], todoItems[2]]), reply: todoMessage),
                Variant(name: "todoAppend.missing", action: .todoAppendTasks([todoItems[0]])),
                Variant(name: "suggestedPost.approved", action: .suggestedPostApprovalStatus(status: .approved(timestamp: nil, amount: nil))),
                Variant(name: "suggestedPost.rejected", action: .suggestedPostApprovalStatus(status: .rejected(reason: .generic, comment: nil))),
                Variant(name: "giftTon.crypto", action: .giftTon(currency: "USD", amount: 500, cryptoCurrency: "TON", cryptoAmount: 1_500_000_000, transactionId: nil)),
                Variant(name: "giftTon.fiat", action: .giftTon(currency: "USD", amount: 500, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil)),
                Variant(name: "gramTransfer", action: .gramTransfer(amount: 2_500_000_000, peerAddress: "UQAddress", transactionId: "t", comment: nil, commentEncrypted: false)),
                Variant(name: "walletRequest.pending", action: .walletTonConnectRequest(flags: 0, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: nil)),
                Variant(name: "walletRequest.pendingNamed", action: .walletTonConnectRequest(flags: 0, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: "Fragment")),
                Variant(name: "walletRequest.accepted", action: .walletTonConnectRequest(flags: 1 << 2, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: "Fragment")),
                Variant(name: "walletRequest.declined", action: .walletTonConnectRequest(flags: 1 << 3, sessionId: 1, expires: 0, topic: nil, traceId: nil, dappName: nil)),
                Variant(name: "suggestedPostSuccess.stars", action: .suggestedPostSuccess(amount: stars)),
                Variant(name: "suggestedPostSuccess.ton", action: .suggestedPostSuccess(amount: ton)),
                Variant(name: "suggestedPostRefund.user", action: .suggestedPostRefund(TelegramMediaActionType.SuggestedPostRefund(isUserInitiated: true))),
                Variant(name: "suggestedPostRefund.deleted", action: .suggestedPostRefund(TelegramMediaActionType.SuggestedPostRefund(isUserInitiated: false))),
                Variant(name: "suggestedBirthday", action: .suggestedBirthday(TelegramBirthday(day: 12, month: 5, year: nil))),
                Variant(name: "offer.unique", action: .starGiftPurchaseOffer(gift: uniqueGift(model: false), amount: stars, expireDate: 0, isAccepted: false, isDeclined: false)),
                Variant(name: "offer.generic", action: .starGiftPurchaseOffer(gift: genericGift(price: 10), amount: stars, expireDate: 0, isAccepted: false, isDeclined: false)),
                Variant(name: "offerDeclined.expired", action: .starGiftPurchaseOfferDeclined(gift: uniqueGift(model: false), amount: ton, hasExpired: true)),
                Variant(name: "offerDeclined.rejected", action: .starGiftPurchaseOfferDeclined(gift: uniqueGift(model: false), amount: stars, hasExpired: false)),
                Variant(name: "creatorChange.pending", action: .groupCreatorChange(TelegramMediaActionType.GroupCreatorChange(kind: .pending, targetPeerId: carol.id))),
                Variant(name: "creatorChange.applied", action: .groupCreatorChange(TelegramMediaActionType.GroupCreatorChange(kind: .applied, targetPeerId: unknownId))),
                Variant(name: "copyProtection.on", action: .copyProtectionToggle(previousValue: false, newValue: true)),
                Variant(name: "copyProtection.off", action: .copyProtectionToggle(previousValue: true, newValue: false)),
                Variant(name: "copyRequest.expired", action: .copyProtectionRequest(hasExpired: true, previousValue: false, newValue: true), timestamp: 2_000_000_000),
                Variant(name: "copyRequest.timedOut", action: .copyProtectionRequest(hasExpired: false, previousValue: false, newValue: true)),
                Variant(name: "copyRequest.disable", action: .copyProtectionRequest(hasExpired: false, previousValue: false, newValue: true), timestamp: 2_000_000_000),
                Variant(name: "copyRequest.enable", action: .copyProtectionRequest(hasExpired: false, previousValue: true, newValue: false), timestamp: 2_000_000_000),
                Variant(name: "botInvite.alice", action: .botInvite(inviterId: alice.id)),
                Variant(name: "botInvite.me", action: .botInvite(inviterId: accountPeerId)),
                Variant(name: "managedBotCreated", action: .managedBotCreated(botId: bot.id)),
                Variant(name: "pollOptionAppended", action: .pollOptionAppended(pollOption)),
                Variant(name: "pollOptionDeleted", action: .pollOptionDeleted(pollOption)),
                Variant(name: "community.added", action: .communityChanged(communityId: community.id)),
                Variant(name: "community.removed", action: .communityChanged(communityId: nil)),
                Variant(name: "joinedViaCommunity", action: .joinedViaCommunity(communityId: community.id)),
                Variant(name: "noPaidMessagesTokenUsed", action: .noPaidMessagesTokenUsed)
            ]
            for (name, peerIds) in [("self", [bob.id]), ("alice", [alice.id]), ("two", [alice.id, carol.id]), ("unknown", [unknownId])] {
                result.append(Variant(name: "addedMembers.\(name)", action: .addedMembers(peerIds: peerIds)))
                result.append(Variant(name: "removedMembers.\(name)", action: .removedMembers(peerIds: peerIds)))
            }
            for seconds: Int32 in [0, 5, 86_400, 604_800] {
                result.append(Variant(name: "autoremove.\(seconds)", action: .messageAutoremoveTimeoutUpdated(period: seconds, autoSettingSource: nil)))
            }
            for isVideo in [false, true] {
                let kind = isVideo ? "video" : "voice"
                result.append(Variant(name: "call.\(kind).duration", action: .phoneCall(callId: 1, discardReason: nil, duration: 125, isVideo: isVideo)))
                result.append(Variant(name: "call.\(kind).zero", action: .phoneCall(callId: 1, discardReason: nil, duration: 0, isVideo: isVideo)))
                for (reasonName, reason) in [("busy", PhoneCallDiscardReason.busy), ("disconnect", .disconnect), ("hangup", .hangup), ("missed", .missed)] {
                    result.append(Variant(name: "call.\(kind).\(reasonName)", action: .phoneCall(callId: 1, discardReason: reason, duration: nil, isVideo: isVideo)))
                }
            }
            for (winners, unclaimed) in [(0, 3), (5, 2), (5, 0)] as [(Int32, Int32)] {
                for stars in [false, true] {
                    result.append(Variant(name: "giveawayResults.\(winners).\(unclaimed).\(stars)", action: .giveawayResults(winners: winners, unclaimed: unclaimed, stars: stars)))
                }
            }
            for (name, data) in [("image", TelegramMediaExpiredContentData.image), ("file", .file), ("voice", .voiceMessage), ("video", .videoMessage)] {
                result.append(Variant(name: "expired.\(name)", action: nil, media: TelegramMediaExpiredContent(data: data)))
            }
            return result
        }

        var result: [(String, Message)] = []
        var id: Int32 = 1
        for (contextName, chat, author, incoming) in contexts {
            for variant in variants(chat: chat.id) {
                var attributes: [MessageAttribute] = []
                var associatedMessages = SimpleDictionary<MessageId, Message>()
                if let reply = variant.reply {
                    attributes.append(ReplyMessageAttribute(messageId: reply.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                    associatedMessages[reply.id] = reply
                }
                let media: [Media] = variant.media.map { [$0] } ?? variant.action.map { [TelegramMediaAction(action: $0)] } ?? []
                let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: variant.timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: attributes, media: media, peers: peers, associatedMessages: associatedMessages, associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                result.append(("\(contextName) \(variant.name)", message))
                id += 1
            }
        }
        return result
    }
}
#endif
