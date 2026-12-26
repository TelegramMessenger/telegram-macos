import Colors
import ChatCore
import Foundation
import TelegramCore
import Postbox
import CurrencyFormat
import ChatHistoryModel
import ChatModeTypes
import LoomCore; import LoomUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func giftText(_ action: TelegramMediaActionType) {
        switch action {
        case let .starGift(gift, convertStars, text, entities, nameHidden, savedToProfile, convertedToStars, upgraded, canUpgrade, upgradeStars, isRefunded, isPrepaidUpgrade, _, peerId, senderId, savedId, _, giftMessageId, upgradeSeparate, auctionAcquired, toId, number):
            let (authorPeer, authorTitle) = releasedGiftAuthor(gift.releasedBy, color: .white)
            guard let gift = gift.generic else { break }

            let toPeer = giftRecipient(useCurrentAccount: authorId != context.peerId)
            var facts: [String: Value] = [
                "own": .bool(message.id.peerId == context.peerId), "toAccount": .bool(toId == context.peerId), "recipient": .string(toPeer?._asPeer().compactDisplayTitle ?? ""),
                "refunded": .bool(isRefunded), "unpacks": .bool((upgradeStars ?? 0) > 0 && !upgraded), "incoming": .bool(isIncoming), "saved": .bool(savedToProfile),
                "converted": .bool(convertedToStars), "channel": .bool(peerId?.namespace == Namespaces.Peer.CloudChannel),
                "peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? "")
            ]
            facts["title"] = gift.title.map(Value.string)
            facts["number"] = number.map { .int(Int($0)) }
            facts["stars"] = convertStars.map { .int(Int($0)) }
            facts["to"] = toId.map { .string(message.peers[$0]?.displayTitle ?? "") }
            let card = ChatServicePresentation.record("giftCard", giftSenderFacts(senderId).merging(facts) { $1 })
            let header = LoomCoreTextBackend.Label(card?["heading"]?.asString ?? "", font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)
            let info: ChatTextSpans?
            if let text, !text.isEmpty {
                info = giftNote(text, entities: entities, textColor: grayTextColor, linkColor: theme.colors.link)
            } else {
                info = card?["info"]?.asString.map { ChatTextSpans($0, color: grayTextColor, font: .normal(theme.fontSize)) }
            }

            let reference: StarGiftReference
            if let peerId, let giftMessageId {
                reference = .message(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: giftMessageId))
            } else if let peerId, let savedId {
                reference = .peer(peerId: peerId, id: savedId)
            } else {
                reference = .message(messageId: message.id)
            }

            
            let details = Star_TransactionPurpose.GiftDetails(
                gift: .generic(gift),
                convertStars: convertStars,
                text: text,
                entities: entities,
                nameHidden: nameHidden,
                savedToProfile: savedToProfile,
                converted: convertedToStars,
                upgraded: upgraded,
                reference: reference,
                sender: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)},
                saverId: savedId,
                canUpgrade: canUpgrade,
                number: number,
                isRefunded: isRefunded,
                upgradeStars: upgradeStars
            )
            
            let ribbon: ChatServicePayloads.GiftData.Ribbon?
            if let availability = gift.availability {
                ribbon = .init(colors: GiftRibbonPalette.chatOverlay(isDark: theme.colors.isDark), text: L.star.transactionAvailabilityOf(1, Int(availability.total).prettyNumber))
            } else {
                ribbon = nil
            }
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: toPeer?.id ?? message.id.peerId, text: header, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .starGift(amount: isIncoming ? gift.price : -gift.price, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: nil, giftMessage: nil, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: (upgradeStars ?? 0) > 0 && !upgraded, spoilersRevealed: spoilersRevealed)
            
            let text = genericStarGiftServiceText(
                message, authorName: authorName, accountPeerId: context.peerId, authoredByAccount: authorId == context.peerId,
                price: gift.price, upgradeStars: upgradeStars, prepaid: isPrepaidUpgrade, upgradeSeparate: upgradeSeparate,
                auctionAcquired: auctionAcquired, senderId: senderId, peerId: peerId, style: .chat(recipient: toPeer)
            )
            let _ =  composer.append(string: text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
            composer.detectBoldColorInString(with: .medium(theme.fontSize))
            
            linkAuthorName()
        case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, refunded, isPrepaidUpgrade, _, senderId, saverId, resaleAmount, canTransferDate, canResaleDate, dropOriginalDetailsStars, assigned, fromOffer, canCraftAt, isCrafted, giftText, giftEntities, nameHidden):


            let (authorPeer, authorTitle) = releasedGiftAuthor(gift.releasedBy, color: grayTextColor)

            if case let .unique(gift) = gift {
                let isSavedAssignment = assigned && message.id.peerId == context.account.peerId
                let isSavedOnchainPurchase = isSavedAssignment && resaleAmount?.currency == .ton
                let isDirectOnchainGift = assigned && !fromOffer && !refunded && resaleAmount?.currency == .ton
                    && message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId != context.peerId
                let explicitSender = senderId.flatMap { message.peers[$0] }
                let sender = isDirectOnchainGift && !isIncoming
                    ? (explicitSender ?? context.myPeer)
                    : (explicitSender ?? message.author)
                let senderPeer = sender.flatMap(EnginePeer.init)
                var text: String = ""
                if let messagePeer = message.peers[message.id.peerId] {
                    let peerName = senderId.flatMap { message.peers[$0]?.displayTitle } ?? messagePeer.compactDisplayTitle
                    if isCrafted {
                        text = L.chatService.craftedUniqueCollectible
                    } else if let resaleAmount {
                        let giftString = "\(gift.title) #\(gift.number)"

                        if isSavedOnchainPurchase || isDirectOnchainGift {
                            let price = walletGramsUnitText(formatTonAmountText(resaleAmount.amount.value, maxDecimalPositions: nil))
                            if isSavedOnchainPurchase {
                                text = L.notification.starsGiftBoughtForYouself(price)
                            } else if isIncoming {
                                text = L.chat.serviceResale(sender?.displayTitle ?? peerName, giftString, price)
                            } else {
                                text = L.chat.serviceResaleYou(giftString, price, messagePeer.compactDisplayTitle)
                            }
                        } else if fromOffer {
                            if message.author?.id == context.account.peerId {
                                text = L.chat.serviceOfferSoldGift(giftString, peerName, resaleAmount.fullyFormatted)
                            } else {
                                text = L.chat.serviceOfferBoughtGift(giftString, peerName, resaleAmount.fullyFormatted)
                            }
                        } else if message.author?.id == context.account.peerId {
                            if message.id.peerId == context.account.peerId {
                                text = L.notification.starsGiftBoughtForYouself(resaleAmount.fullyFormatted)
                            } else {
                                text = L.chat.serviceResaleYou(giftString, resaleAmount.fullyFormatted, peerName)
                            }
                        } else {
                            text = L.chat.serviceResale(peerName, giftString, resaleAmount.fullyFormatted)
                        }
                    } else if isUpgrade {
                        text = uniqueGiftUpgradeServiceText(peerName: peerName, authoredByAccount: message.author?.id == context.account.peerId, isPrepaid: isPrepaidUpgrade, hasSender: senderId != nil)
                    } else if isSavedAssignment {
                        let number = gift.number > 9999 ? Int(gift.number).separatedNumber : "\(gift.number)"
                        text = "You started displaying **\(gift.title) #\(number)** on your Telegram profile page."
                    } else if isTransferred {
                        text = uniqueGiftTransferServiceText(peerName: peerName, authoredByAccount: message.author?.id == context.account.peerId)
                    }
                }
                
                
                appendLinkingAuthor(text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
                composer.detectBoldColorInString(with: .medium(.text))
                
                let details = Star_TransactionPurpose.GiftDetails(
                    gift: .unique(gift),
                    text: giftText,
                    entities: giftEntities,
                    nameHidden: nameHidden,
                    savedToProfile: savedToProfile,
                    upgraded: true,
                    transferStars: transferStars,
                    canExportDate: canExportDate,
                    reference: .message(messageId: message.id),
                    sender: senderPeer,
                    saverId: saverId,
                    canTransferDate: canTransferDate,
                    canResaleDate: canResaleDate,
                    dropOriginalDetailsStars: dropOriginalDetailsStars,
                    canCraftAt: canCraftAt,
                    craftChancePermille: gift.craftChancePermille
                )
                

                let toPeer = giftRecipient(useCurrentAccount: isDirectOnchainGift ? isIncoming : authorId != context.peerId)
                var info: ChatTextSpans?
                let isBurned = gift.flags.contains(.isBurned)
                let facts: [String: Value] = [
                    "burned": .bool(isBurned), "crafted": .bool(isCrafted), "direct": .bool(isDirectOnchainGift), "own": .bool(message.id.peerId == context.account.peerId),
                    "upgrade": .bool(isUpgrade), "incoming": .bool(isIncoming), "from": .string(sender?.displayTitle ?? authorName),
                    "peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? ""), "bought": .bool(isSavedOnchainPurchase),
                    "offer": .bool(fromOffer && (!isSavedAssignment || resaleAmount != nil))
                ]
                let card = ChatServicePresentation.record("uniqueGiftCard", giftSenderFacts(senderId).merging(facts) { $1 })
                let header = LoomCoreTextBackend.Label(card?["heading"]?.asString ?? "", font: .medium(theme.fontSize + 1), color: PlatformColor.white.withAlphaComponent(0.8).cgColor)

                let giftMessage: GiftData.GiftMessage?
                if let giftText, !giftText.isEmpty {
                    let messageAttr = giftNote(giftText, entities: giftEntities, textColor: .white, linkColor: .white)
                    giftMessage = .init(peer: nameHidden ? nil : senderPeer, text: messageAttr, spoilersRevealed: spoilersRevealed)
                } else {
                    giftMessage = nil
                }

                let attributes = giftMessage == nil ? GiftData.UniqueAttributes.giftAttributes(gift) : []
                let ribbon = card?["ribbon"]?.asString.map { text -> ChatServicePayloads.GiftData.Ribbon in
                    let outer = gift.attributes.compactMap { attribute -> Int32? in
                        if case let .backdrop(_, _, _, outerColor, _, _, _) = attribute { return outerColor }
                        return nil
                    }.last
                    let backdrop = outer.map { GiftRibbonPalette.collectible(outer: theme.contentFilter.apply(PlatformColor(UInt32($0)))) }
                    return .init(colors: card?["red"]?.isTruthy == true ? GiftRibbonPalette.chatRed : backdrop ?? GiftRibbonPalette.chatOverlay(isDark: false), text: text)
                }
                var uniqueAttributes: GiftData.UniqueAttributes?
                if !refunded {
                    uniqueAttributes = .init(header: LoomCoreTextBackend.Label("\(gift.title) #\(gift.number)", font: .medium(.header), color: PlatformColor.white.withAlphaComponent(0.8).cgColor), attributes: attributes)
                }
                
                
                if refunded {
                    info = ChatTextSpans(L.gift.upgradeRefunded, color: grayTextColor, font: .normal(theme.fontSize))
                }
                
                self.giftData = .init(from: isDirectOnchainGift && !isIncoming ? context.peerId : (authorId ?? message.id.peerId), to: isDirectOnchainGift ? (isIncoming ? context.peerId : message.id.peerId) : message.id.peerId, text: header, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .starGift(amount: 0, date: message.timestamp, from: senderPeer, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: uniqueAttributes, giftMessage: giftMessage, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: false)

            } else if refunded, let gift = gift.generic {
                let toPeer = giftRecipient(useCurrentAccount: authorId != context.peerId)
                let header = LoomCoreTextBackend.Label(ChatServicePresentation.text("giftSender", giftSenderFacts(senderId)) ?? "", font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)
                let info = ChatTextSpans(L.chat.serviceStarGiftRefunded, color: grayTextColor, font: .normal(theme.fontSize))

                let details = Star_TransactionPurpose.GiftDetails(
                    gift: .generic(gift),
                    savedToProfile: savedToProfile,
                    reference: .message(messageId: message.id),
                    sender: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)},
                    saverId: saverId,
                    isRefunded: true
                )

                self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: header, info: info, infoLineLimit: 4, source: .starGift(amount: 0, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: false)
            }
        case .starGiftPurchaseOfferDeclined:
            composer.append(string: serviceMessageText(message, context: context).0, color: grayTextColor, font: .normal(.text))
        case let .starGiftOnchainOffer(offer):
            let originalMessageId = StarGiftOnchainOfferCard(message: message)?.originalMessageId
            if let originalMessageId, !offer.flags.contains([.buyer, .accepted]) {
                let details = starGiftOnchainOfferDetails(offer, timestamp: context.timestamp)
                composer.append(string: details + "\n", color: grayTextColor, font: .normal(.text))
                let linkStart = composer.length
                composer.append(string: L.channel.eventLogOriginalMessage, color: grayTextColor, font: .medium(.text))
                let linkRange = NSRange(location: linkStart, length: composer.length - linkStart)
                composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: originalMessageId, string: nil), .CenterEmpty)
                }), for: linkRange, color: grayTextColor)
                break
            }
            let price = walletGramsUnitText(formatTonAmountText(offer.amount, maxDecimalPositions: nil))
            guard let gift = offer.gift.unique else {
                composer.append(string: L.chat.serviceItemOnChainGiftOffer(price), color: grayTextColor, font: .normal(.text))
                break
            }
            let giftName = "\(gift.title) #\(gift.number)"
            if originalMessageId != nil, offer.flags.contains([.buyer, .accepted]) {
                composer.append(string: L.chat.serviceItemOfferAccepted(price, giftName), color: grayTextColor, font: .normal(.text))

                let heading = LoomCoreTextBackend.Label(spans: [.init(gift.title, font: .medium(.header), color: .white),
                                                                .init("\n#\(gift.number)", font: .medium(.text), color: PlatformColor.white.withAlphaComponent(0.65).cgColor)], color: nil)
                let attributes = GiftData.UniqueAttributes(header: heading, headerAlignment: .center,
                                                           attributes: GiftData.UniqueAttributes.giftAttributes(gift, orderForPurchase: true))
                let ribbon = GiftData.Ribbon(colors: StarGift.unique(gift).backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.chatOverlay(isDark: false), text: L.chat.serviceItemBought)
                self.giftData = .init(from: message.id.peerId, to: context.peerId, text: LoomCoreTextBackend.Label("", font: .normal(.text)), info: nil,
                                      source: .boughtOnchainGift(gift), ribbon: ribbon, uniqueAttributes: attributes, giftMessage: nil,
                                      authorTitle: nil, author: nil, isPrepaidUpgrade: false)
            }
        default:
            break
        }
    }

    func giftNote(_ text: String, entities: [MessageTextEntity]?, textColor: PlatformColor, linkColor: PlatformColor) -> ChatTextSpans {
        Self.giftNote(text, entities: entities, associatedMedia: message.associatedMedia, context: context, theme: theme, textColor: textColor, linkColor: linkColor)
    }

    static func giftNote(_ text: String, entities: [MessageTextEntity]?, associatedMedia: [MediaId: Media], context: any AccountContextProtocol,
                         theme: TelegramPresentationTheme, textColor: PlatformColor, linkColor: PlatformColor) -> ChatTextSpans {
        let link: (MessageTextEntityType, String) -> Any? = { type, text in
            ChatMessageEntities.linkValue(type, text: text, message: nil, context: context, openInfo: { _, _, _, _ in }, botCommand: { _ in }, hashtag: { _ in },
                                          applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
        }
        let blocks = ChatTextSpans.Blocks(quote: .init(main: textColor), code: theme.chat.bubble(false, true).activity, pre: textColor, isDark: theme.colors.isDark)
        return ChatMessageEntities.entitySpans(text, entities: entities ?? [], message: nil, context: context, fontSize: theme.fontSize, textColor: textColor,
                                               linkColor: linkColor, codeColor: textColor, emoji: .embedded(associatedMedia), blocks: blocks, link: link)
    }

    private func releasedGiftAuthor(_ id: PeerId?, color: PlatformColor) -> (EnginePeer?, LoomCoreTextBackend.Label?) {
        let peer = id.flatMap { message.peers[$0].flatMap(EnginePeer.init) }
        guard let addressName = peer?.addressName else { return (peer, nil) }
        return (peer, LoomCoreTextBackend.Label(L.star.transactionReleasedBy(addressName), font: .normal(.short), color: color.cgColor))
    }

    private func giftRecipient(useCurrentAccount: Bool) -> EnginePeer? {
        let peer = useCurrentAccount ? context.myPeer : message.peers[message.id.peerId]
        return peer.flatMap(EnginePeer.init)
    }

    private func giftSenderFacts(_ senderId: PeerId?) -> [String: Value] {
        var facts: [String: Value] = ["byAccount": .bool(context.peerId == message.author?.id), "author": .string(authorName)]
        facts["sender"] = senderId.flatMap { message.peers[$0] }.map { .string($0.displayTitle) }
        return facts
    }
}
